import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// SSH 主机密钥指纹存储：host:port -> OpenSSH 风格指纹字符串。
/// 首次连接弹出确认，确认后记住；后续连接指纹变化则拒绝（防中间人）。
class SshHostKeyStore {
  SshHostKeyStore._();
  static final SshHostKeyStore instance = SshHostKeyStore._();

  static const String _prefix = 'ssh_known_host_';

  SharedPreferences? _prefs;
  Future<SharedPreferences> get _p async =>
      _prefs ??= await SharedPreferences.getInstance();

  /// 首次连接确认回调：返回 true 表示用户信任并保存。
  Future<bool> Function(String host, int port, String type, String fingerprint)?
      confirmer;

  String _key(String host, int port) => '$_prefix$host:$port';

  Future<String?> known(String host, int port) async =>
      (await _p).getString(_key(host, port));

  Future<void> trust(String host, int port, String fingerprint) async =>
      (await _p).setString(_key(host, port), fingerprint);

  Future<void> forget(String host, int port) async =>
      (await _p).remove(_key(host, port));

  /// dartssh2 onVerifyHostKeyBlob 回调：校验/确认/保存。
  Future<bool> verify({
    required String host,
    required int port,
    required String type,
    required String fingerprint,
  }) async {
    final saved = await known(host, port);
    if (saved == fingerprint) return true;
    if (saved != null && saved.isNotEmpty) {
      debugPrint('SSH host key CHANGED for $host:$port (expected $saved, got $fingerprint)');
      return false; // 指纹变化，拒绝
    }
    final confirm = confirmer;
    if (confirm == null) return false; // 没有 UI 确认器，拒绝未知主机
    final ok = await confirm(host, port, type, fingerprint);
    if (ok) await trust(host, port, fingerprint);
    return ok;
  }
}

/// 注册基于全局 Navigator 的主机指纹确认器：首次连接 SSH 时弹窗让用户确认。
void registerSshHostKeyConfirmer(GlobalKey<NavigatorState> navigatorKey) {
  SshHostKeyStore.instance.confirmer = (host, port, type, fingerprint) async {
    final context = navigatorKey.currentContext;
    if (context == null) return false;
    final ok = await showDialog<bool>(
          context: context,
      barrierDismissible: false,
      builder: (ctx) => AlertDialog(
        title: const Text('确认 SSH 主机身份'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('主机 $host:$port 首次连接，指纹如下：'),
            const SizedBox(height: 12),
            SelectableText(
              '$type\n$fingerprint',
              style: const TextStyle(fontFamily: 'monospace', fontSize: 12),
            ),
            const SizedBox(height: 12),
            const Text('请核对后确认。只有你信任该主机时才继续。'),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('拒绝'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(ctx).pop(true),
            child: const Text('信任并连接'),
          ),
        ],
      ),
        );
    return ok ?? false;
  };
}
