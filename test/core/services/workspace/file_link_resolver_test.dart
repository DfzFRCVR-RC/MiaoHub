import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:MiaoHub/core/models/workspace_directory_access.dart';
import 'package:MiaoHub/core/providers/external_mounts_provider.dart';
import '../sandbox/sandbox_channel_harness.dart';
import 'dart:io';

import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
// ignore: depend_on_referenced_packages
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';

import 'package:MiaoHub/core/database/app_database.dart';
import 'package:MiaoHub/core/database/extension_entity_store.dart';
import 'package:MiaoHub/core/models/workspace.dart';
import 'package:MiaoHub/core/models/workspace_binding.dart';
import 'package:MiaoHub/core/providers/workspace_provider.dart';
import 'package:MiaoHub/core/services/workspace/file_link_resolver.dart';
import 'package:MiaoHub/core/services/workspace/workspace_paths.dart';
import 'package:MiaoHub/core/services/workspace/workspace_runtime.dart';
import 'package:MiaoHub/core/services/workspace/workspace_tools_service.dart';

class _FakePathProviderPlatform extends PathProviderPlatform {
  _FakePathProviderPlatform(this.path);

  final String path;

  @override
  Future<String?> getApplicationDocumentsPath() async => path;

  @override
  Future<String?> getApplicationSupportPath() async => path;

  @override
  Future<String?> getApplicationCachePath() async => p.join(path, 'cache');

  @override
  Future<String?> getTemporaryPath() async => p.join(path, 'tmp');
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('MiaoHubLink.tryParse', () {
    test('parses workspace, chat, skill, and terminal kinds', () {
      final workspace = MiaoHubLink.tryParse(
        'miaohub://workspace/docs/readme.md',
      );
      expect(workspace?.kind, MiaoHubLinkKind.workspaceFile);
      expect(workspace?.relativePath, 'docs/readme.md');

      final attachment = MiaoHubLink.tryParse(
        'miaohub://chat/attachments/photo.png',
      );
      expect(attachment?.kind, MiaoHubLinkKind.chatAttachment);
      expect(attachment?.relativePath, 'photo.png');

      final output = MiaoHubLink.tryParse('miaohub://chat/outputs/result.json');
      expect(output?.kind, MiaoHubLinkKind.chatOutput);
      expect(output?.relativePath, 'result.json');

      final skill = MiaoHubLink.tryParse('miaohub://skills/weather/SKILL.md');
      expect(skill?.kind, MiaoHubLinkKind.skillFile);
      expect(skill?.relativePath, 'weather/SKILL.md');

      final terminal = MiaoHubLink.tryParse('miaohub://terminal?cmd=ls%20-la');
      expect(terminal?.kind, MiaoHubLinkKind.terminal);
      expect(terminal?.terminalCommand, 'ls -la');
      expect(terminal?.relativePath, '');
    });

    test('malformed terminal query escapes are ignored', () {
      for (final cmd in ['100%', '%GG', '%FF']) {
        expect(MiaoHubLink.tryParse('MIAOHUB://terminal?cmd=$cmd'), isNull);
      }
      expect(
        MiaoHubLink.tryParse('miaohub://terminal?cmd=100%25')?.terminalCommand,
        '100%',
      );
    });

    test('directory references retain complete guest paths for copying', () {
      const cases = {
        'miaohub://workspace/reports': '/workspace/reports',
        'miaohub://chat/attachments/incoming': '/chat/attachments/incoming',
        'miaohub://chat/outputs/reports': '/chat/outputs/reports',
        'miaohub://session/notes': '/chat/notes',
        'miaohub://skills/skill-id': '/skills/skill-id',
        'miaohub://tmp/build': '/tmp/build',
        'miaohub://mounts/mount-id/reports': '/mounts/Renamed/reports',
      };
      for (final entry in cases.entries) {
        expect(
          MiaoHubLink.tryParse(
            entry.key,
          )!.guestPath(mountRoot: '/mounts/Renamed'),
          entry.value,
        );
      }
    });

    test('accepts underscores in workspace paths', () {
      final link = MiaoHubLink.tryParse(
        'miaohub://workspace/shenyu/daily_sign.py',
      );
      expect(link?.kind, MiaoHubLinkKind.workspaceFile);
      expect(link?.relativePath, 'shenyu/daily_sign.py');
    });

    test('percent-decodes path segments', () {
      final link = MiaoHubLink.tryParse('miaohub://workspace/hello%20world.txt');
      expect(link?.kind, MiaoHubLinkKind.workspaceFile);
      expect(link?.relativePath, 'hello world.txt');
    });

    test('accepts raw UTF-8 and encoded Chinese workspace names', () {
      final raw = MiaoHubLink.tryParse('miaohub://workspace/员工表.csv');
      expect(raw?.kind, MiaoHubLinkKind.workspaceFile);
      expect(raw?.relativePath, '员工表.csv');

      final encoded = MiaoHubLink.tryParse(
        'miaohub://workspace/${Uri.encodeComponent('员工表.csv')}',
      );
      expect(encoded?.kind, MiaoHubLinkKind.workspaceFile);
      expect(encoded?.relativePath, '员工表.csv');
    });

    test('decodes encoded directory segments', () {
      final link = MiaoHubLink.tryParse(
        'miaohub://workspace/sub%20dir/a%20b.txt',
      );
      expect(link?.kind, MiaoHubLinkKind.workspaceFile);
      expect(link?.relativePath, 'sub dir/a b.txt');
    });

    test('parses miaohub://chat/<id>/Chinese filename as chat output', () {
      const conversationId = 'conv-中文';
      final link = MiaoHubLink.tryParse('miaohub://chat/$conversationId/输出.png');
      expect(link?.kind, MiaoHubLinkKind.chatOutput);
      expect(link?.conversationId, conversationId);
      expect(link?.relativePath, '输出.png');
    });

    test('rejects .. segments and encoded traversal', () {
      expect(MiaoHubLink.tryParse('miaohub://workspace/../secret'), isNull);
      expect(
        MiaoHubLink.tryParse('miaohub://workspace/foo/../../etc/passwd'),
        isNull,
      );
      expect(MiaoHubLink.tryParse('miaohub://workspace/%2e%2e/secret'), isNull);
      expect(MiaoHubLink.tryParse('miaohub://workspace/%2e%2e%2fsecret'), isNull);
      expect(MiaoHubLink.tryParse('miaohub://chat/attachments/../x'), isNull);
      expect(MiaoHubLink.tryParse('miaohub://skills/foo/../bar'), isNull);
    });

    test('rejects absolute-host and drive paths', () {
      expect(MiaoHubLink.tryParse('miaohub://workspace//etc/passwd'), isNull);
      expect(
        MiaoHubLink.tryParse('miaohub://workspace/C:/Windows/win.ini'),
        isNull,
      );
      expect(MiaoHubLink.tryParse('miaohub:///workspace/foo'), isNull);
    });

    test('rejects unknown hosts and incomplete chat/skill paths', () {
      expect(MiaoHubLink.tryParse('miaohub://other/foo'), isNull);
      expect(
        MiaoHubLink.tryParse('miaohub://chat/attachments')?.relativePath,
        isEmpty,
      );
      expect(
        MiaoHubLink.tryParse('miaohub://skills/only-id')?.relativePath,
        'only-id',
      );
      expect(MiaoHubLink.tryParse('https://example.com'), isNull);
      expect(MiaoHubLink.tryParse(''), isNull);
    });
  });

  group('FileLinkResolver.resolveToHostFile', () {
    late Directory tempDir;
    late Directory workspaceRoot;
    late Directory appData;
    late AppDatabase database;
    late WorkspaceProvider workspaces;
    late FileLinkResolver resolver;
    late Workspace workspace;
    late PathProviderPlatform previousPathProvider;

    setUp(() async {
      tempDir = await Directory.systemTemp.createTemp('miaohub_file_link_');
      workspaceRoot = Directory(p.join(tempDir.path, 'ws'));
      appData = Directory(p.join(tempDir.path, 'app'));
      await workspaceRoot.create(recursive: true);
      await appData.create(recursive: true);

      previousPathProvider = PathProviderPlatform.instance;
      PathProviderPlatform.instance = _FakePathProviderPlatform(appData.path);

      database = AppDatabase(NativeDatabase.memory());
      await database.customSelect('SELECT 1;').getSingle();
      workspaces = WorkspaceProvider(store: ExtensionEntityStore(database));
      await workspaces.loaded;
      workspace = await workspaces.create(
        name: 'tmp',
        kind: WorkspaceKind.linked,
        hostPath: workspaceRoot.path,
      );
      resolver = FileLinkResolver(workspaces: workspaces);
    });

    tearDown(() async {
      PathProviderPlatform.instance = previousPathProvider;
      await database.close();
      if (await tempDir.exists()) {
        await tempDir.delete(recursive: true);
      }
    });

    WorkspaceBinding binding() => WorkspaceBinding(workspaceId: workspace.id);

    test('resolves a workspace file under the host root', () async {
      final file = File(p.join(workspaceRoot.path, 'foo.txt'));
      await file.writeAsString('hello');

      final link = MiaoHubLink.tryParse('miaohub://workspace/foo.txt');
      expect(link, isNotNull);
      final resolved = await resolver.resolveToHostFile(
        link!,
        conversationId: 'conv-1',
        binding: binding(),
      );
      expect(resolved?.path, file.path);
    });

    test('returns null when workspace is unbound', () async {
      final file = File(p.join(workspaceRoot.path, 'foo.txt'));
      await file.writeAsString('hello');
      final link = MiaoHubLink.tryParse('miaohub://workspace/foo.txt')!;
      final resolved = await resolver.resolveToHostFile(
        link,
        conversationId: 'conv-1',
        binding: const WorkspaceBinding(),
      );
      expect(resolved, isNull);
    });

    test(
      'rejects constructed escape paths even if parse was bypassed',
      () async {
        final secret = File(p.join(tempDir.path, 'secret.txt'));
        await secret.writeAsString('nope');
        final link = MiaoHubLink(
          kind: MiaoHubLinkKind.workspaceFile,
          relativePath: '../secret.txt',
        );
        final resolved = await resolver.resolveToHostFile(
          link,
          conversationId: 'conv-1',
          binding: binding(),
        );
        expect(resolved, isNull);
      },
    );

    test('returns null for a missing workspace file', () async {
      final link = MiaoHubLink.tryParse('miaohub://workspace/missing.txt')!;
      final resolved = await resolver.resolveToHostFile(
        link,
        conversationId: 'conv-1',
        binding: binding(),
      );
      expect(resolved, isNull);
    });

    test(
      'resolves chat attachments and outputs under the session root',
      () async {
        const conversationId = 'conv-42';
        final attach = File(
          p.join(
            appData.path,
            'sessions',
            conversationId,
            'attachments',
            'a.txt',
          ),
        );
        final output = File(
          p.join(appData.path, 'sessions', conversationId, 'outputs', 'b.txt'),
        );
        await attach.parent.create(recursive: true);
        await output.parent.create(recursive: true);
        await attach.writeAsString('attach');
        await output.writeAsString('out');

        final attachResolved = await resolver.resolveToHostFile(
          MiaoHubLink.tryParse('miaohub://chat/attachments/a.txt')!,
          conversationId: conversationId,
          binding: const WorkspaceBinding(),
        );
        final outputResolved = await resolver.resolveToHostFile(
          MiaoHubLink.tryParse('miaohub://chat/outputs/b.txt')!,
          conversationId: conversationId,
          binding: const WorkspaceBinding(),
        );
        expect(attachResolved?.path, attach.path);
        expect(outputResolved?.path, output.path);
      },
    );

    test('resolves skill files and rejects skill escapes', () async {
      final skillFile = File(
        p.join(appData.path, 'skills', 'weather', 'SKILL.md'),
      );
      await skillFile.parent.create(recursive: true);
      await skillFile.writeAsString('# skill');

      final resolved = await resolver.resolveToHostFile(
        MiaoHubLink.tryParse('miaohub://skills/weather/SKILL.md')!,
        conversationId: 'conv-1',
        binding: const WorkspaceBinding(),
      );
      expect(resolved?.path, skillFile.path);

      final escaped = await resolver.resolveToHostFile(
        const MiaoHubLink(
          kind: MiaoHubLinkKind.skillFile,
          relativePath: 'weather/../secret.md',
        ),
        conversationId: 'conv-1',
        binding: const WorkspaceBinding(),
      );
      expect(escaped, isNull);
    });

    test(
      'linkFor Chinese filename round-trips to an existing temp file',
      () async {
        final file = File(p.join(workspaceRoot.path, '员工表.csv'));
        await file.writeAsString('name,role\n');
        final paths = WorkspacePaths.sandboxed(
          workspaceHostRoot: workspaceRoot.path,
          sessionHostDir: p.join(appData.path, 'sessions', 'conv-1'),
          skillsHostDir: p.join(appData.path, 'skills'),
        );
        final href = WorkspaceToolsService.linkFor(
          ResolvedPath(
            hostPath: file.path,
            modelPath: '/workspace/员工表.csv',
            zone: WorkspaceZone.workspace,
          ),
          paths: paths,
        );
        expect(href, isNotNull);
        expect(href, contains(Uri.encodeComponent('员工表.csv')));
        expect(href, isNot(contains('员工表')));

        final parsed = MiaoHubLink.tryParse(href!);
        expect(parsed?.kind, MiaoHubLinkKind.workspaceFile);
        expect(parsed?.relativePath, '员工表.csv');
        final resolved = await resolver.resolveToHostFile(
          parsed!,
          conversationId: 'conv-1',
          binding: binding(),
        );
        expect(resolved?.path, file.path);
      },
    );

    test('resolves encoded chat output with Chinese name', () async {
      const conversationId = 'conv-42';
      final output = File(
        p.join(appData.path, 'sessions', conversationId, 'outputs', '输出.png'),
      );
      await output.parent.create(recursive: true);
      await output.writeAsString('png');
      final parsed = MiaoHubLink.tryParse(
        'miaohub://chat/$conversationId/${Uri.encodeComponent('输出.png')}',
      );
      expect(parsed, isNotNull);
      final resolved = await resolver.resolveToHostFile(
        parsed!,
        conversationId: 'other-conv',
        binding: const WorkspaceBinding(),
      );
      expect(resolved?.path, output.path);
    });

    test(
      'directory roots resolve to folders, and missing files have an explicit reason',
      () async {
        final rootLink = MiaoHubLink.tryParse('miaohub://workspace/')!;
        final directory = await resolver.resolveToHostEntry(
          rootLink,
          conversationId: 'conv-1',
          binding: binding(),
        );
        expect(directory, isA<Directory>());
        expect(directory?.path, workspaceRoot.path);
        expect(
          await resolver.resolveToHostFile(
            rootLink,
            conversationId: 'conv-1',
            binding: binding(),
          ),
          isNull,
        );
        await expectLater(
          resolver.resolveToHostEntry(
            MiaoHubLink.tryParse('miaohub://workspace/gone.txt')!,
            conversationId: 'conv-1',
            binding: binding(),
          ),
          throwsA(
            isA<FileLinkException>().having(
              (e) => e.reason,
              'reason',
              FileLinkFailure.missing,
            ),
          ),
        );
      },
    );

    test(
      'rejects file and directory symlinks escaping a linked root',
      () async {
        final outside = File(p.join(tempDir.path, 'secret.txt'))
          ..writeAsStringSync('private');
        Link(p.join(workspaceRoot.path, 'escape.txt')).createSync(outside.path);
        Link(p.join(workspaceRoot.path, 'escape-dir')).createSync(tempDir.path);
        for (final path in [
          'escape.txt',
          'escape-dir',
          'escape-dir/secret.txt',
        ]) {
          expect(
            await resolver.resolveToHostEntry(
              MiaoHubLink.tryParse('miaohub://workspace/$path')!,
              conversationId: 'conv-1',
              binding: binding(),
            ),
            isNull,
          );
        }
      },
      skip: Platform.isWindows ? 'requires symlink privileges' : false,
    );

    test(
      'external references survive rename but reject revoked or removed grants',
      () async {
        debugDefaultTargetPlatformOverride = TargetPlatform.android;
        final harness = SandboxChannelHarness();
        final root = Directory(p.join(tempDir.path, 'external'))..createSync();
        final file = File(p.join(root.path, '报告.txt'))..writeAsStringSync('ok');
        var revoked = false;
        harness.handler = (call) {
          if (call.method == 'resolveDirectory') {
            if (revoked) {
              throw PlatformException(code: 'external_folder_unavailable');
            }
            return {'path': root.path, 'token': 'grant'};
          }
          return null;
        };
        harness.install();
        final mounts = ExternalMountsProvider(
          store: ExtensionEntityStore(database),
          channel: harness.channel,
        );
        try {
          await mounts.loaded;
          await mounts.add(
            WorkspaceDirectory(
              path: root.path,
              access: const WorkspaceDirectoryAccess(
                platform: 'android',
                token: 'grant',
              ),
            ),
            name: 'Data',
            readOnly: true,
          );
          final paths = WorkspacePaths.sandboxed(
            workspaceHostRoot: workspaceRoot.path,
            sessionHostDir: appData.path,
            skillsHostDir: appData.path,
            externalMounts: mounts.activeMounts,
          );
          final link = WorkspaceToolsService.linkFor(
            await paths.resolveReal('/mounts/Data/报告.txt', cwd: '/workspace'),
            paths: paths,
          )!;
          final parsed = MiaoHubLink.tryParse(link)!;
          expect(parsed.mountId, mounts.entries.single.id);
          final mountResolver = FileLinkResolver(
            workspaces: workspaces,
            externalMounts: mounts,
          );
          await mounts.update(parsed.mountId!, name: 'Renamed', readOnly: true);
          expect(
            (await mountResolver.resolveToHostFile(
              parsed,
              conversationId: 'conv-1',
              binding: binding(),
            ))?.path,
            file.path,
          );
          final rootLink = MiaoHubLink.tryParse(
            'miaohub://mounts/${parsed.mountId}',
          )!;
          expect(
            await mountResolver.resolveToHostEntry(
              rootLink,
              conversationId: 'conv-1',
              binding: binding(),
            ),
            isA<Directory>(),
          );
          revoked = true;
          await expectLater(
            mountResolver.resolveToHostEntry(
              parsed,
              conversationId: 'conv-1',
              binding: binding(),
            ),
            throwsA(
              isA<FileLinkException>().having(
                (e) => e.reason,
                'reason',
                FileLinkFailure.mountUnavailable,
              ),
            ),
          );
          revoked = false;
          await mounts.remove(parsed.mountId!);
          await mounts.add(
            WorkspaceDirectory(
              path: root.path,
              access: const WorkspaceDirectoryAccess(
                platform: 'android',
                token: 'grant',
              ),
            ),
            name: 'Data',
            readOnly: true,
          );
          expect(
            await mountResolver.resolveToHostFile(
              parsed,
              conversationId: 'conv-1',
              binding: binding(),
            ),
            isNull,
          );
        } finally {
          mounts.dispose();
          harness.dispose();
          debugDefaultTargetPlatformOverride = null;
        }
      },
    );

    test('terminal links do not resolve to a file', () async {
      final resolved = await resolver.resolveToHostFile(
        MiaoHubLink.tryParse('miaohub://terminal?cmd=pwd')!,
        conversationId: 'conv-1',
        binding: binding(),
      );
      expect(resolved, isNull);
    });
  });
}
