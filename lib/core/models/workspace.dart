import 'package:flutter/foundation.dart';

enum WorkspaceKind { managed, linked, ssh }

extension WorkspaceKindX on WorkspaceKind {
  bool get isRemote => this == WorkspaceKind.linked || this == WorkspaceKind.ssh;
  bool get isSsh => this == WorkspaceKind.ssh;
}

/// SSH 工作区连接配置。认证支持密码或私钥二选一；allowHosts 为允许连接地址白名单
/// （空表示不限制）；权限位控制该工作区暴露给 AI 的能力。
class SshWorkspaceConfig {
  final String host;
  final int port;
  final String username;
  final String? password;
  final String? privateKey;
  final String? passphrase;
  final String? publicKey;
  final List<String> allowHosts;
  final String defaultCwd;
  final bool allowShell;
  final bool allowFileRead;
  final bool allowFileWrite;
  final bool allowNetwork;

  const SshWorkspaceConfig({
    this.host = '',
    this.port = 22,
    this.username = '',
    this.password,
    this.privateKey,
    this.passphrase,
    this.publicKey,
    this.allowHosts = const <String>[],
    this.defaultCwd = '',
    this.allowShell = true,
    this.allowFileRead = true,
    this.allowFileWrite = true,
    this.allowNetwork = true,
  });

  SshWorkspaceConfig copyWith({
    String? host,
    int? port,
    String? username,
    Object? password = _sentinel,
    Object? privateKey = _sentinel,
    Object? passphrase = _sentinel,
    Object? publicKey = _sentinel,
    List<String>? allowHosts,
    String? defaultCwd,
    bool? allowShell,
    bool? allowFileRead,
    bool? allowFileWrite,
    bool? allowNetwork,
  }) => SshWorkspaceConfig(
    host: host ?? this.host,
    port: port ?? this.port,
    username: username ?? this.username,
    password: identical(password, _sentinel)
        ? this.password
        : password as String?,
    privateKey: identical(privateKey, _sentinel)
        ? this.privateKey
        : privateKey as String?,
    passphrase: identical(passphrase, _sentinel)
        ? this.passphrase
        : passphrase as String?,
    publicKey: identical(publicKey, _sentinel)
        ? this.publicKey
        : publicKey as String?,
    allowHosts: allowHosts ?? this.allowHosts,
    defaultCwd: defaultCwd ?? this.defaultCwd,
    allowShell: allowShell ?? this.allowShell,
    allowFileRead: allowFileRead ?? this.allowFileRead,
    allowFileWrite: allowFileWrite ?? this.allowFileWrite,
    allowNetwork: allowNetwork ?? this.allowNetwork,
  );

  static const Object _sentinel = Object();

  bool get hasPassword => password != null && password!.isNotEmpty;
  bool get hasPrivateKey => privateKey != null && privateKey!.isNotEmpty;

  /// 地址白名单校验：允许 CIDR 片段（前缀匹配）或精确主机；空列表不限制。
  bool allowsHost(String candidate) {
    if (allowHosts.isEmpty) return true;
    final c = candidate.toLowerCase().trim();
    for (final rule in allowHosts) {
      final r = rule.toLowerCase().trim();
      if (r.isEmpty) continue;
      if (r == c || c == r || (r.endsWith('*') && c.startsWith(r.substring(0, r.length - 1)))) {
        return true;
      }
    }
    return false;
  }

  Map<String, dynamic> toJson() => <String, dynamic>{
    'host': host,
    'port': port,
    'username': username,
    if (password != null) 'password': password,
    if (privateKey != null) 'privateKey': privateKey,
    if (passphrase != null) 'passphrase': passphrase,
    if (publicKey != null) 'publicKey': publicKey,
    'allowHosts': allowHosts,
    'defaultCwd': defaultCwd,
    'allowShell': allowShell,
    'allowFileRead': allowFileRead,
    'allowFileWrite': allowFileWrite,
    'allowNetwork': allowNetwork,
  };

  factory SshWorkspaceConfig.fromJson(Map<String, dynamic> json) =>
      SshWorkspaceConfig(
        host: (json['host'] as String?) ?? '',
        port: (json['port'] as int?) ?? 22,
        username: (json['username'] as String?) ?? '',
        password: json['password'] as String?,
        privateKey: json['privateKey'] as String?,
        passphrase: json['passphrase'] as String?,
        publicKey: json['publicKey'] as String?,
        allowHosts:
            (json['allowHosts'] as List?)?.cast<String>().toList() ??
            const <String>[],
        defaultCwd: (json['defaultCwd'] as String?) ?? '',
        allowShell: json['allowShell'] as bool? ?? true,
        allowFileRead: json['allowFileRead'] as bool? ?? true,
        allowFileWrite: json['allowFileWrite'] as bool? ?? true,
        allowNetwork: json['allowNetwork'] as bool? ?? true,
      );
}


class Workspace {
  final String id;
  final String name;
  final WorkspaceKind kind;
  final String? hostPath;
  final SshWorkspaceConfig? sshConfig;
  final bool shellNeedsApproval;
  final String defaultCwd;
  final Set<String> disabledTools;
  final DateTime createdAt;
  final DateTime updatedAt;
  final DateTime? lastUsedAt;

  const Workspace({
    required this.id,
    required this.name,
    required this.kind,
    this.hostPath,
    this.sshConfig,
    this.shellNeedsApproval = false,
    this.defaultCwd = '',
    this.disabledTools = const {},
    required this.createdAt,
    required this.updatedAt,
    this.lastUsedAt,
  });

  bool isToolEnabled(String name) => !disabledTools.contains(name);

  Workspace copyWith({
    String? id,
    String? name,
    WorkspaceKind? kind,
    String? hostPath,
    SshWorkspaceConfig? sshConfig,
    bool? shellNeedsApproval,
    String? defaultCwd,
    Set<String>? disabledTools,
    DateTime? createdAt,
    DateTime? updatedAt,
    DateTime? lastUsedAt,
    bool clearHostPath = false,
    bool clearLastUsedAt = false,
  }) {
    return Workspace(
      id: id ?? this.id,
      name: name ?? this.name,
      kind: kind ?? this.kind,
      hostPath: clearHostPath ? null : (hostPath ?? this.hostPath),
      sshConfig: sshConfig ?? this.sshConfig,
      shellNeedsApproval: shellNeedsApproval ?? this.shellNeedsApproval,
      defaultCwd: defaultCwd ?? this.defaultCwd,
      disabledTools: disabledTools == null
          ? this.disabledTools
          : Set.unmodifiable(disabledTools),
      createdAt: createdAt ?? this.createdAt,
      updatedAt: updatedAt ?? this.updatedAt,
      lastUsedAt: clearLastUsedAt ? null : (lastUsedAt ?? this.lastUsedAt),
    );
  }

  Map<String, dynamic> toJson() => {
    'id': id,
    'name': name,
    'kind': kind.name,
    'hostPath': hostPath,
    if (sshConfig != null) 'sshConfig': sshConfig!.toJson(),
    'shellNeedsApproval': shellNeedsApproval,
    'defaultCwd': defaultCwd,
    'disabledTools': disabledTools.toList()..sort(),
    'createdAt': createdAt.toIso8601String(),
    'updatedAt': updatedAt.toIso8601String(),
    'lastUsedAt': lastUsedAt?.toIso8601String(),
  };

  factory Workspace.fromJson(Map<String, dynamic> json) {
    return Workspace(
      id: json['id'] as String,
      name: (json['name'] as String?) ?? '',
      kind: workspaceKindFromString(json['kind'] as String?),
      hostPath: json['hostPath'] as String?,
      sshConfig: json['sshConfig'] == null
          ? null
          : SshWorkspaceConfig.fromJson(
              Map<String, dynamic>.from(json['sshConfig'] as Map),
            ),
      shellNeedsApproval: json['shellNeedsApproval'] as bool? ?? false,
      defaultCwd: (json['defaultCwd'] as String?) ?? '',
      disabledTools: Set.unmodifiable(
        (json['disabledTools'] as List? ?? const []).cast<String>(),
      ),
      createdAt: DateTime.parse(json['createdAt'] as String),
      updatedAt: DateTime.parse(json['updatedAt'] as String),
      lastUsedAt: json['lastUsedAt'] == null
          ? null
          : DateTime.parse(json['lastUsedAt'] as String),
    );
  }

  static WorkspaceKind workspaceKindFromString(String? value) {
    switch (value) {
      case 'linked':
        return WorkspaceKind.linked;
      case 'ssh':
        return WorkspaceKind.ssh;
      case 'managed':
      default:
        return WorkspaceKind.managed;
    }
  }

  @override
  bool operator ==(Object other) {
    return identical(this, other) ||
        other is Workspace &&
            other.id == id &&
            other.name == name &&
            other.kind == kind &&
            other.hostPath == hostPath &&
            other.sshConfig == sshConfig &&
            other.shellNeedsApproval == shellNeedsApproval &&
            other.defaultCwd == defaultCwd &&
            setEquals(other.disabledTools, disabledTools) &&
            other.createdAt == createdAt &&
            other.updatedAt == updatedAt &&
            other.lastUsedAt == lastUsedAt;
  }

  @override
  int get hashCode => Object.hash(
    id,
    name,
    kind,
    hostPath,
    sshConfig,
    shellNeedsApproval,
    defaultCwd,
    Object.hashAllUnordered(disabledTools),
    createdAt,
    updatedAt,
    lastUsedAt,
  );
}
