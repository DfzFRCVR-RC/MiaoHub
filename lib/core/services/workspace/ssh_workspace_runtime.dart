import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:dartssh2/dartssh2.dart';

import '../../models/workspace.dart';
import 'ssh_host_key_store.dart';
import 'workspace_runtime.dart';

/// 基于 dartssh2 的 SSH 工作区运行时：每条命令建立一次 SSH 连接并执行，
/// 无需在设备内安装任何 ssh 命令行工具。
///
/// 按 [SshWorkspaceConfig] 的权限位与地址白名单做细化控制。
class SshWorkspaceRuntime extends WorkspaceRuntime {
  SshWorkspaceRuntime(this.config);

  final SshWorkspaceConfig config;
  SSHClient? _current;

  @override
  Future<RuntimeStatus> status() async {
    final err = _validate();
    return RuntimeStatus(
      ready: err == null,
      reason: err,
      engine: 'ssh',
      sandboxed: false,
    );
  }

  @override
  bool get supportsPty => true;

  @override
  Future<PtySession> openPty({
    required List<Mount> mounts,
    required String cwd,
    required Map<String, String> env,
    required int cols,
    required int rows,
  }) async {
    final err = _validate();
    if (err != null) throw StateError(err);
    final client = await _connect();
    SSHSession? session;
    try {
      session = await client.shell(
        pty: SSHPtyConfig(
          type: env['TERM'] ?? 'xterm-256color',
          width: cols,
          height: rows,
        ),
      );
      final workDir = cwd.isNotEmpty && cwd != '/' ? cwd : config.defaultCwd;
      if (workDir.isNotEmpty) {
        session.stdin.add(Uint8List.fromList('cd ${q(workDir)}\n'.codeUnits));
      }
      return _SshPtySession(client, session);
    } catch (e) {
      session?.close();
      client.close();
      rethrow;
    }
  }

  String? _validate() {
    if (config.host.trim().isEmpty) return 'SSH 主机地址未配置';
    if (config.username.trim().isEmpty) return 'SSH 用户名未配置';
    final port = config.port;
    if (port <= 0 || port > 65535) return 'SSH 端口无效';
    if (config.allowHosts.isNotEmpty && !config.allowsHost(config.host)) {
      return 'SSH 主机 ${config.host} 不在允许地址列表内';
    }
    if (!config.allowShell) return '该 SSH 工作区已关闭命令执行权限';
    if (!config.hasPassword && !config.hasPrivateKey) {
      return 'SSH 未配置密码或私钥';
    }
    return null;
  }

  Future<SSHClient> _connect() async {
    final socket = await SSHSocket.connect(
      config.host.trim(),
      config.port,
      timeout: const Duration(seconds: 20),
    );
    final identities = <SSHIdentity>[];
    if (config.hasPrivateKey) {
      try {
        identities.addAll(
          SSHKeyPair.fromPem(config.privateKey!.trim(), config.passphrase),
        );
      } catch (_) {
        // 无效私钥时继续尝试其它认证方式
      }
    }
    final host = config.host.trim();
    final port = config.port;
    final store = SshHostKeyStore.instance;
    final client = SSHClient(
      socket,
      username: config.username.trim(),
      identities: identities.isEmpty ? null : identities,
      onPasswordRequest: config.hasPassword ? () => config.password! : null,
      onVerifyHostKeyBlob: (type, fingerprint, hostKey) async {
        return store.verify(
          host: host,
          port: port,
          type: type,
          fingerprint: String.fromCharCodes(fingerprint),
        );
      },
    );
    _current = client;
    await client.authenticated;
    return client;
  }

  @override
  Stream<CommandEvent> run(CommandRequest request) async* {
    final err = _validate();
    if (err != null) {
      yield CommandOutput(
        OutputStreamKind.stderr,
        Uint8List.fromList(err.codeUnits),
      );
      yield CommandExited(
        exitCode: -1,
        timedOut: false,
        cancelled: false,
        interrupted: false,
        duration: Duration.zero,
        terminationConfirmed: true,
      );
      return;
    }
    final started = DateTime.now();
    yield CommandStarted();
    SSHClient? client;
    SSHSession? session;
    StreamSubscription? outSub;
    StreamSubscription? errSub;
    try {
      client = await _connect();
      var command = request.command;
      final cwd = request.cwd.isNotEmpty ? request.cwd : config.defaultCwd;
      if (cwd.isNotEmpty && cwd != '/') {
        command = 'cd ${q(cwd)} && $command';
      }
      session = await client.execute(command);
      session.stdin.close();

      // 收集远程输出后按块转发（SSH 命令多为短输出，简单可靠）。
      final outCompleter = Completer<Uint8List>();
      final errCompleter = Completer<Uint8List>();
      final outBuf = BytesBuilder();
      final errBuf = BytesBuilder();
      outSub = session.stdout.listen(
        outBuf.add,
        onDone: () => outCompleter.complete(outBuf.takeBytes()),
        onError: (e) => outCompleter.complete(outBuf.takeBytes()),
      );
      errSub = session.stderr.listen(
        errBuf.add,
        onDone: () => errCompleter.complete(errBuf.takeBytes()),
        onError: (e) => errCompleter.complete(errBuf.takeBytes()),
      );
      final doneFuture = session.done;
      final results = await Future.wait<List<int>>([
        outCompleter.future,
        errCompleter.future,
        doneFuture.then((_) => <int>[]),
      ]);
      final outBytes = results[0];
      final errBytes = results[1];
      const chunk = 32768;
      for (var i = 0; i < outBytes.length; i += chunk) {
        yield CommandOutput(
          OutputStreamKind.stdout,
          Uint8List.fromList(
            outBytes.sublist(i, (i + chunk < outBytes.length) ? i + chunk : outBytes.length),
          ),
        );
      }
      for (var i = 0; i < errBytes.length; i += chunk) {
        yield CommandOutput(
          OutputStreamKind.stderr,
          Uint8List.fromList(
            errBytes.sublist(i, (i + chunk < errBytes.length) ? i + chunk : errBytes.length),
          ),
        );
      }
      await session.done;
      final code = session.exitCode ?? 0;
      yield CommandExited(
        exitCode: code,
        timedOut: false,
        cancelled: false,
        interrupted: false,
        duration: DateTime.now().difference(started),
        terminationConfirmed: true,
      );
    } catch (e) {
      yield CommandOutput(
        OutputStreamKind.stderr,
        Uint8List.fromList('SSH 执行失败: $e'.codeUnits),
      );
      yield CommandExited(
        exitCode: -1,
        timedOut: false,
        cancelled: false,
        interrupted: false,
        duration: DateTime.now().difference(started),
        terminationConfirmed: true,
      );
    } finally {
      await outSub?.cancel();
      await errSub?.cancel();
      session?.close();
      client?.close();
      if (identical(_current, client)) _current = null;
    }
  }

  @override
  Future<void> cancel(String runId) async {
    _current?.close();
    _current = null;
  }

  /// 执行一条命令并返回 (exitCode, stdout, stderr)，供远端文件工具复用。
  Future<({int code, String out, String err})> exec(String command) async {
    final out = BytesBuilder();
    final err = BytesBuilder();
    int code = -1;
    await for (final event in run(
      CommandRequest(
        runId: 'ssh-file-${DateTime.now().microsecondsSinceEpoch}',
        command: command,
        cwd: config.defaultCwd,
      ),
    )) {
      if (event is CommandOutput) {
        if (event.kind == OutputStreamKind.stdout) {
          out.add(event.bytes);
        } else {
          err.add(event.bytes);
        }
      } else if (event is CommandExited) {
        code = event.exitCode;
      }
    }
    // 按 UTF-8 解码（中文文件名 / 目录名正确），而不是逐字节 codeUnit。
    return (
      code: code,
      out: utf8.decode(out.takeBytes(), allowMalformed: true),
      err: utf8.decode(err.takeBytes(), allowMalformed: true),
    );
  }

  String q(String s) {
    if (RegExp(r'^[\w/.\-]+$').hasMatch(s)) return s;
    return "'${s.replaceAll("'", "'\\''")}'";
  }
}


/// PtySession 适配：把 dartssh2 的 SSHSession 桥接成终端视图可用的会话。
class _SshPtySession implements PtySession {
  _SshPtySession(this._client, this._session);

  final SSHClient _client;
  final SSHSession _session;

  @override
  Stream<Uint8List> get output => _session.stdout;

  @override
  Future<void> write(Uint8List data) async {
    _session.stdin.add(data);
    await _session.flush();
  }

  @override
  Future<void> resize(int cols, int rows) async {
    _session.resizeTerminal(cols, rows);
  }

  @override
  Future<int> get exitCode async {
    await _session.done;
    return _session.exitCode ?? 0;
  }

  @override
  Future<void> close() async {
    _session.close();
    _client.close();
  }
}
