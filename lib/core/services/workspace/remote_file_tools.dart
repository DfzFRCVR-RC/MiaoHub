import 'dart:async';
import 'dart:convert';
import 'dart:io';

import '../../models/workspace.dart';
import '../../../features/workspace/widgets/files/file_browser.dart';
import '../../../features/workspace/widgets/files/file_browser_ops.dart';
import 'ssh_workspace_runtime.dart';

/// SSH 工作区的远端文件工具：所有文件操作都通过 SSH 命令在远端主机执行，
/// 而不是操作本机文件系统。路径按远端 POSIX 路径处理（相对 defaultCwd）。
class RemoteFileTools {
  RemoteFileTools(this.config, this.runtime);

  final SshWorkspaceRuntime runtime;
  final SshWorkspaceConfig config;

  String _resolve(String path) {
    if (path.isEmpty || path == '.' ) return config.defaultCwd.isEmpty ? '.' : config.defaultCwd;
    if (path.startsWith('/')) return path;
    final base = config.defaultCwd.isEmpty ? '' : '${config.defaultCwd}/';
    return '$base$path';
  }

  String _q(String s) => runtime.q(s);

  /// 读取文件（带行号、offset/limit 与 32KB 上限），返回与本地 readFile 相近的文本。
  Future<({String text, String? nextOffset, bool denied})> readFile(
    String path, {
    int? offset,
    int? limit,
  }) async {
    if (!config.allowFileRead) return (text: '', nextOffset: null, denied: true);
    final remote = _resolve(path);
    final r = await runtime.exec(
      'if [ -f ${_q(remote)} ]; then base64 -w0 ${_q(remote)}; else echo __MISSING__; fi',
    );
    if (r.out.trim() == '__MISSING__' || r.code != 0) {
      return (text: 'file not found: $path', nextOffset: null, denied: false);
    }
    var bytes = base64.decode(r.out.trim());
    var text = utf8.decode(bytes, allowMalformed: true);
    final lines = const LineSplitter().convert(text);
    final start = (offset != null && offset > 0) ? offset - 1 : 0;
    final max = limit ?? 2000;
    final end = (start + max < lines.length) ? start + max : lines.length;
    final picked = lines.sublist(start.clamp(0, lines.length), end.clamp(0, lines.length));
    final numbered = picked
        .asMap()
        .entries
        .map((e) => '${(start + e.key + 1).toString().padLeft(6)}|${e.value}')
        .join('\n');
    final next = end < lines.length ? (end + 1).toString() : null;
    return (text: numbered, nextOffset: next, denied: false);
  }

  /// 写入文件（远端），返回写入字节数。
  Future<({int bytes, bool denied})> writeFile(String path, String content) async {
    if (!config.allowFileWrite) return (bytes: 0, denied: true);
    final remote = _resolve(path);
    final parent = remote.contains('/') ? remote.substring(0, remote.lastIndexOf('/')) : '.';
    final b64 = base64.encode(utf8.encode(content));
    final r = await runtime.exec(
      'mkdir -p ${_q(parent)} && printf %s ${_q(b64)} | base64 -d > ${_q(remote)} && wc -c < ${_q(remote)}',
    );
    final bytes = int.tryParse(r.out.trim().split(RegExp(r'\s+')).first) ?? 0;
    return (bytes: bytes, denied: false);
  }

  /// 列出目录。使用 POSIX sh + find，兼容 GNU / busybox / BSD（不依赖 GNU 的 `find -printf`）。
  Future<({List<({String name, String path, bool isDir, int size})> entries, bool denied, String? error})>
      listDir(String path) async {
    if (!config.allowFileRead) {
      return (entries: <({String name, String path, bool isDir, int size})>[], denied: true, error: null);
    }
    final remote = _resolve(path);
    final dirQ = _q(remote);
    // 纯 POSIX：ls -1A 列名字，逐个用 test -d / wc -c 取类型和大小。
    // 不依赖 GNU 专有的 find -printf / -maxdepth，GNU、busybox、BSD、macOS 都能用。
    final script =
        'cd $dirQ 2>/dev/null || { echo __MISSING__; exit 0; }\n'
        'ls -1A 2>/dev/null | head -400 | while IFS= read -r n; do\n'
        '  if [ -d "\$n" ]; then t=d; s=0; else t=f; s=\$(wc -c < "\$n" 2>/dev/null || echo 0); fi\n'
        '  printf "%s\\t%s\\t%s\\n" "\$n" "\$t" "\$s"\n'
        'done';
    final r = await runtime.exec('sh -c ${_q(script)}');
    if (r.out.trim() == '__MISSING__') {
      return (
        entries: <({String name, String path, bool isDir, int size})>[],
        denied: false,
        error: '目录不存在: $remote',
      );
    }
    final entries = <({String name, String path, bool isDir, int size})>[];
    for (final line in const LineSplitter().convert(r.out)) {
      final parts = line.split('\t');
      if (parts.length < 3) continue;
      entries.add((
        name: parts[0],
        path: '$remote/${parts[0]}',
        isDir: parts[1] == 'd',
        size: int.tryParse(parts[2].trim()) ?? 0,
      ));
    }
    if (entries.isEmpty && r.code != 0) {
      return (
        entries: entries,
        denied: false,
        error: r.err.trim().isEmpty ? '远端列目录失败 (exit ${r.code})' : r.err.trim(),
      );
    }
    return (entries: entries, denied: false, error: null);
  }

  /// 在远端查找匹配文件（glob 简化版：find -name）。
  Future<({List<String> paths, bool denied})> glob(String pattern, {String? root}) async {
    if (!config.allowFileRead) return (paths: <String>[], denied: true);
    final rootDir = root ?? (config.defaultCwd.isEmpty ? '.' : config.defaultCwd);
    final base = _resolve(rootDir);
    final r = await runtime.exec(
      "find ${_q(base)} -type f -name ${_q(pattern)} 2>/dev/null | head -300",
    );
    return (
      paths: const LineSplitter().convert(r.out).where((s) => s.isNotEmpty).toList(),
      denied: false,
    );
  }

  /// 远端 grep。
  Future<({List<({String path, int line, String text})> matches, bool denied})>
      grep(String pattern, {String? root}) async {
    if (!config.allowFileRead) return (matches: <({String path, int line, String text})>[], denied: true);
    final rootDir = root ?? (config.defaultCwd.isEmpty ? '.' : config.defaultCwd);
    final base = _resolve(rootDir);
    final r = await runtime.exec(
      "grep -R -n -- ${_q(pattern)} ${_q(base)} 2>/dev/null | head -300",
    );
    final matches = <({String path, int line, String text})>[];
    for (final line in const LineSplitter().convert(r.out)) {
      final first = line.indexOf(':');
      if (first < 0) continue;
      final second = line.indexOf(':', first + 1);
      if (second < 0) continue;
      matches.add((
        path: line.substring(0, first),
        line: int.tryParse(line.substring(first + 1, second)) ?? 0,
        text: line.substring(second + 1),
      ));
    }
    return (matches: matches, denied: false);
  }

  /// 远端判断文件是否存在。
  Future<bool> exists(String path) async {
    final remote = _resolve(path);
    final r = await runtime.exec('test -e ${_q(remote)} && echo yes || echo no');
    return r.out.trim() == 'yes';
  }

  /// 远端删除文件（用于 edit 前校验等）。
  Future<bool> remove(String path) async {
    if (!config.allowFileWrite) return false;
    final remote = _resolve(path);
    final r = await runtime.exec('rm -f ${_q(remote)} && echo ok');
    return r.out.trim() == 'ok';
  }
}

/// 为 SSH 工作区构造文件浏览列表 runner。
/// 远端路径用 POSIX 语义；hostPath 直接是远端绝对路径。
DirectoryListRunner sshDirectoryListRunner(SshWorkspaceRuntime runtime) {
  final tools = RemoteFileTools(runtime.config, runtime);
  return (
    Directory dir, {
    required String rootPath,
    required bool showHidden,
    required FileBrowserSortField sort,
    required bool ascending,
    required bool foldersFirst,
    required bool directoriesOnly,
    String? excludePath,
  }) async {
    final r = await tools.listDir(dir.path);
    if (r.denied) throw StateError('远端读取权限已关闭');
    if (r.error != null) throw StateError(r.error!);
    var entries = r.entries.map((e) => FileBrowserEntry(
      name: e.name,
      hostPath: e.path,
      isDirectory: e.isDir,
      size: e.size,
      modified: DateTime.fromMillisecondsSinceEpoch(0),
    )).where((e) => showHidden || !e.name.startsWith('.'));
    if (directoriesOnly) entries = entries.where((e) => e.isDirectory);
    if (excludePath != null) entries = entries.where((e) => e.hostPath != excludePath);
    final list = entries.toList();
    list.sort((a, b) {
      if (foldersFirst && a.isDirectory != b.isDirectory) {
        return a.isDirectory ? -1 : 1;
      }
      int c;
      switch (sort) {
        case FileBrowserSortField.name:
          c = a.name.toLowerCase().compareTo(b.name.toLowerCase());
        case FileBrowserSortField.modified:
          c = a.modified.compareTo(b.modified);
        case FileBrowserSortField.size:
          c = a.size.compareTo(b.size);
      }
      return ascending ? c : -c;
    });
    return list;
  };
}
