import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'package:MiaoHub/core/models/workspace.dart';
import 'package:MiaoHub/features/settings/widgets/custom_theme_widgets.dart';
import 'package:MiaoHub/features/workspace/workspace_layout.dart';
import 'package:MiaoHub/icons/lucide_adapter.dart';
import 'package:MiaoHub/shared/widgets/form_sheet.dart';
import 'package:MiaoHub/shared/widgets/ios_form_text_field.dart';
import 'package:MiaoHub/shared/widgets/ios_settings_rows.dart';
import 'package:MiaoHub/shared/widgets/section_card.dart';

/// SSH 工作区配置页（mobile sheet / desktop dialog）。
/// 返回用户在表单里编辑好的 [SshWorkspaceConfig]。
Future<SshWorkspaceConfig?> showSshWorkspaceConfig(
  BuildContext context, {
  SshWorkspaceConfig? initial,
}) async {
  final cfg = initial ?? const SshWorkspaceConfig();
  final useDesktop = useDesktopWorkspaceLayout(context);
  if (useDesktop) {
    return showAppDialog<SshWorkspaceConfig>(
      context,
      maxWidth: 560,
      child: _SshWorkspaceConfigForm(initial: cfg, dialog: true),
    );
  }
  return showFormSheet<SshWorkspaceConfig>(
    context,
    builder: (_) => _SshWorkspaceConfigForm(initial: cfg),
  );
}

class _SshWorkspaceConfigForm extends StatefulWidget {
  const _SshWorkspaceConfigForm({required this.initial, this.dialog = false});
  final SshWorkspaceConfig initial;
  final bool dialog;

  @override
  State<_SshWorkspaceConfigForm> createState() =>
      _SshWorkspaceConfigFormState();
}

class _SshWorkspaceConfigFormState extends State<_SshWorkspaceConfigForm> {
  late final TextEditingController _host;
  late final TextEditingController _port;
  late final TextEditingController _user;
  late final TextEditingController _password;
  late final TextEditingController _privateKey;
  late final TextEditingController _passphrase;
  late final TextEditingController _publicKey;
  late final TextEditingController _allowHosts;
  late final TextEditingController _cwd;
  bool _authByKey = false;
  late bool _allowShell;
  late bool _allowFileRead;
  late bool _allowFileWrite;
  late bool _allowNetwork;

  @override
  void initState() {
    super.initState();
    final c = widget.initial;
    _host = TextEditingController(text: c.host);
    _port = TextEditingController(text: c.port.toString());
    _user = TextEditingController(text: c.username);
    _password = TextEditingController(text: c.password ?? '');
    _privateKey = TextEditingController(text: c.privateKey ?? '');
    _passphrase = TextEditingController(text: c.passphrase ?? '');
    _publicKey = TextEditingController(text: c.publicKey ?? '');
    _allowHosts = TextEditingController(text: c.allowHosts.join('\n'));
    _cwd = TextEditingController(text: c.defaultCwd);
    _authByKey = c.hasPrivateKey && !c.hasPassword;
    _allowShell = c.allowShell;
    _allowFileRead = c.allowFileRead;
    _allowFileWrite = c.allowFileWrite;
    _allowNetwork = c.allowNetwork;
  }

  @override
  void dispose() {
    for (final c in [
      _host,
      _port,
      _user,
      _password,
      _privateKey,
      _passphrase,
      _publicKey,
      _allowHosts,
      _cwd,
    ]) {
      c.dispose();
    }
    super.dispose();
  }

  SshWorkspaceConfig _buildConfig() {
    final port = int.tryParse(_port.text.trim()) ?? 22;
    return SshWorkspaceConfig(
      host: _host.text.trim(),
      port: port,
      username: _user.text.trim(),
      password: _authByKey ? null : _password.text,
      privateKey: _authByKey ? _privateKey.text : null,
      passphrase: _authByKey ? _passphrase.text : null,
      publicKey: _authByKey ? _publicKey.text : null,
      allowHosts: _allowHosts.text
          .split(RegExp(r'[\n,;]'))
          .map((s) => s.trim())
          .where((s) => s.isNotEmpty)
          .toList(),
      defaultCwd: _cwd.text.trim(),
      allowShell: _allowShell,
      allowFileRead: _allowFileRead,
      allowFileWrite: _allowFileWrite,
      allowNetwork: _allowNetwork,
    );
  }

  bool get _canSubmit =>
      _host.text.trim().isNotEmpty && _user.text.trim().isNotEmpty;

  Widget get _content => Column(
    mainAxisSize: MainAxisSize.min,
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      SectionCard(
        children: [
          IosFormTextField(
            label: '主机地址',
            controller: _host,
            hintText: '例：192.168.1.10 或 example.com',
            inlineLabel: false,
            keyboardType: TextInputType.url,
          ),
          const IosRowDivider(),
          IosFormTextField(
            label: '端口',
            controller: _port,
            hintText: '22',
            inlineLabel: false,
            keyboardType: TextInputType.number,
            inputFormatters: [FilteringTextInputFormatter.digitsOnly],
          ),
          const IosRowDivider(),
          IosFormTextField(
            label: '用户名',
            controller: _user,
            hintText: 'root',
            inlineLabel: false,
          ),
          const IosRowDivider(),
          IosFormTextField(
            label: '默认工作目录',
            controller: _cwd,
            hintText: '/root',
            inlineLabel: false,
          ),
        ],
      ),
      const SizedBox(height: 14),
      IosSectionHeader(text: '认证方式'),
      SectionCard(
        children: [
          IosNavRow(
            icon: _authByKey ? Lucide.KeyRound : Lucide.Lock,
            label: _authByKey ? '私钥认证（当前）' : '密码认证（当前）',
            subtitle: '点击切换',
            labelWeight: FontWeight.w500,
            trailing: Icon(Lucide.Repeat, size: 18),
            onTap: () => setState(() => _authByKey = !_authByKey),
          ),
        ],
      ),
      const SizedBox(height: 12),
      if (_authByKey)
        SectionCard(
          children: [
            IosFormTextField(
              label: '私钥',
              controller: _privateKey,
              hintText: '-----BEGIN OPENSSH PRIVATE KEY-----',
              inlineLabel: false,
              maxLines: 6,
              minLines: 4,
            ),
            const IosRowDivider(),
            IosFormTextField(
              label: '密钥密码（可选）',
              controller: _passphrase,
              inlineLabel: false,
              obscureText: true,
            ),
            const IosRowDivider(),
            IosFormTextField(
              label: '公钥（可选）',
              controller: _publicKey,
              hintText: 'ssh-ed25519 AAAA...',
              inlineLabel: false,
              maxLines: 3,
              minLines: 2,
            ),
          ],
        )
      else
        SectionCard(
          children: [
            IosFormTextField(
              label: '密码',
              controller: _password,
              hintText: 'SSH 登录密码',
              inlineLabel: false,
              obscureText: true,
            ),
          ],
        ),
      const SizedBox(height: 14),
      IosSectionHeader(text: '允许连接的地址（白名单）'),
      SectionCard(
        children: [
          IosFormTextField(
            label: '地址列表',
            controller: _allowHosts,
            hintText: '每行一个，支持 * 通配，如 192.168.1.*；留空不限制',
            inlineLabel: false,
            maxLines: 5,
            minLines: 3,
          ),
        ],
      ),
      const SizedBox(height: 14),
      IosSectionHeader(text: '权限（细化控制）'),
      SectionCard(
        children: [
          FormSheetSwitchRow(
            label: '允许执行命令',
            value: _allowShell,
            onChanged: (v) => setState(() => _allowShell = v),
          ),
          const IosRowDivider(),
          FormSheetSwitchRow(
            label: '允许读取文件',
            value: _allowFileRead,
            onChanged: (v) => setState(() => _allowFileRead = v),
          ),
          const IosRowDivider(),
          FormSheetSwitchRow(
            label: '允许写入文件',
            value: _allowFileWrite,
            onChanged: (v) => setState(() => _allowFileWrite = v),
          ),
          const IosRowDivider(),
          FormSheetSwitchRow(
            label: '允许网络访问',
            value: _allowNetwork,
            onChanged: (v) => setState(() => _allowNetwork = v),
          ),
        ],
      ),
    ],
  );

  void _submit() {
    if (!_canSubmit) return;
    Navigator.of(context).pop(_buildConfig());
  }

  @override
  Widget build(BuildContext context) {
    final actions = FormSheetActions(
      cancelLabel: '取消',
      confirmLabel: '保存',
      onCancel: () => Navigator.of(context).pop(),
      onConfirm: _canSubmit ? _submit : null,
    );
    if (widget.dialog) {
      return Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          AppDialogHeader(title: 'SSH 工作区配置'),
          Flexible(
            child: SingleChildScrollView(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
              child: _content,
            ),
          ),
          Padding(padding: const EdgeInsets.all(16), child: actions),
        ],
      );
    }
    return FormSheet(title: 'SSH 工作区配置', actions: actions, children: [_content]);
  }
}
