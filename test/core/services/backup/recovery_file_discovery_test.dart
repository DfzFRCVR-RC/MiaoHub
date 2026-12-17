import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:MiaoHub/core/services/backup/local_copy_catalog.dart';
import 'package:MiaoHub/core/services/backup/recovery_file_discovery.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory root;
  setUp(() async {
    root = await Directory.systemTemp.createTemp('recovery-discovery-');
  });
  tearDown(() => root.delete(recursive: true));

  test('trash traversal never follows links outside the data root', () async {
    final outside = await Directory.systemTemp.createTemp('outside-recovery-');
    addTearDown(() => outside.delete(recursive: true));
    final secret = await File(
      '${outside.path}/miaohub.db',
    ).writeAsString('outside');
    final trash = await Directory('${root.path}/.Trash').create();
    await Link('${trash.path}/linked').create(outside.path);
    await Link('${trash.path}/miaohub.db').create(secret.path);
    expect(await RecoveryFileDiscovery.databases(root), isEmpty);
    expect(await secret.readAsString(), 'outside');
  }, skip: Platform.isWindows ? 'Symlink creation requires privileges' : false);

  test(
    'a bounded incomplete search blocks empty initialization evidence checks',
    () async {
      final path = '${root.path}/.Trash/${List.filled(12, 'nested').join('/')}';
      await Directory(path).create(recursive: true);
      await File('$path/miaohub.db').writeAsString('retained');
      final catalog = LocalCopyCatalog(appDataDirectory: root);
      await catalog.list();
      expect(catalog.hadReadErrors, isTrue);
      expect(await RecoveryFileDiscovery.hasPriorData(root), isTrue);
      expect(await File('$path/miaohub.db').readAsString(), 'retained');
    },
  );
}
