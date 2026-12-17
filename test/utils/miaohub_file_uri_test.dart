import 'package:MiaoHub/utils/miaohub_file_uri.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('recognizes private iOS data paths across container changes', () {
    const id = 'A1B2C3D4-E5F6-7890-ABCD-EF1234567890';
    for (final root in [
      '/var/mobile/Containers/Data/Application/$id/Library/Application Support/miaohub-data',
      '/Users/alice/Library/Developer/CoreSimulator/Devices/$id/data/Containers/Data/Application/$id/Library/Application Support/miaohub-data',
    ]) {
      expect(
        MiaoHubFileUri.tryEncodeLegacyAbsolutePath(
          '$root/upload/file.txt',
          allowGenericFallback: false,
        ),
        'miaohub-file:///upload/file.txt',
      );
    }
    expect(
      MiaoHubFileUri.tryEncodeLegacyAbsolutePath(
        '/var/mobile/Containers/Data/Application/$id/Library/Application Support/unrelated/upload/file.txt',
        allowGenericFallback: false,
      ),
      isNull,
    );
  });

  group('MiaoHubFileUri encode/decode roundtrip', () {
    test('handles spaces, #, %, and Unicode filenames', () {
      const cases = <String>[
        'hello world.png',
        'hash#tag.png',
        'percent%20done.png',
        '写真_😀.png',
        'nested/dir/file name (1).png',
      ];

      for (final name in cases) {
        final abs = '/data/app/upload/$name';
        final uri = MiaoHubFileUri.encodeFromAbsolute(abs, root: '/data/app');
        expect(uri, isNotNull, reason: name);
        expect(MiaoHubFileUri.isMiaoHubFileUri(uri!), isTrue);

        final segments = MiaoHubFileUri.decodeToSegments(uri);
        expect(segments, isNotNull, reason: name);
        expect(segments!.first, 'upload');
        expect(segments.skip(1).join('/'), name);

        final again = MiaoHubFileUri.encodeFromAbsolute(
          MiaoHubFileUri.resolveToAbsolute(uri, root: '/data/app')!,
          root: '/data/app',
        );
        expect(again, uri);
      }
    });
  });

  group('MiaoHubFileUri.decodeToSegments rejects invalid URIs', () {
    test(
      'rejects path traversal, unknown managed root, host, query/fragment',
      () {
        const invalid = <String>[
          'miaohub-file:///../secret',
          'miaohub-file:///unknown/a.png',
          'miaohub-file://host/upload/a.png',
          'miaohub-file:///upload/a.png?x=1',
          'miaohub-file:///upload/a.png#frag',
          'miaohub-file:///upload//a.png',
          'miaohub-file:///upload/',
          'miaohub-file:///upload',
          'miaohub-file:///',
          'miaohub-file:',
          'file:///upload/a.png',
        ];

        for (final uri in invalid) {
          expect(MiaoHubFileUri.decodeToSegments(uri), isNull, reason: uri);
        }
      },
    );

    test('rejects empty path segments and dot segments', () {
      expect(
        MiaoHubFileUri.decodeToSegments('miaohub-file:///images/a//b.png'),
        isNull,
      );
      expect(
        MiaoHubFileUri.decodeToSegments('miaohub-file:///images/./a.png'),
        isNull,
      );
      expect(
        MiaoHubFileUri.decodeToSegments('miaohub-file:///images/foo/../a.png'),
        isNull,
      );
    });

    test('returns null for malformed percent encoding', () {
      for (final uri in const [
        'miaohub-file:///upload/%ZZ.pdf',
        'miaohub-file:///upload/%.pdf',
        'miaohub-file:///upload/%FF.pdf',
      ]) {
        expect(MiaoHubFileUri.decodeToSegments(uri), isNull, reason: uri);
      }
    });
  });

  group('MiaoHubFileUri.resolveToAbsolute', () {
    test('joins under POSIX root without existence checks', () {
      final abs = MiaoHubFileUri.resolveToAbsolute(
        'miaohub-file:///upload/nested/a.png',
        root: '/var/mobile/Documents',
      );
      expect(abs, '/var/mobile/Documents/upload/nested/a.png');
    });

    test('joins under Windows-style root', () {
      final abs = MiaoHubFileUri.resolveToAbsolute(
        'miaohub-file:///images/photo.png',
        root: r'C:\Users\me\AppData\Local\MiaoHub',
      );
      expect(abs, r'C:\Users\me\AppData\Local\MiaoHub\images\photo.png');
    });

    test('returns null for invalid URI', () {
      expect(
        MiaoHubFileUri.resolveToAbsolute(
          'miaohub-file:///unknown/a.png',
          root: '/tmp/root',
        ),
        isNull,
      );
    });
  });

  group('MiaoHubFileUri.tryEncodeLegacyAbsolutePath', () {
    test('encodes iOS Documents style paths even when file is missing', () {
      expect(
        MiaoHubFileUri.tryEncodeLegacyAbsolutePath(
          '/var/mobile/Containers/Data/Application/A1B2C3D4-E5F6-7890-ABCD-EF1234567890/Documents/upload/x.png',
        ),
        'miaohub-file:///upload/x.png',
      );
    });

    test('encodes Windows AppData miaohub style paths case-insensitively', () {
      for (final folder in ['miaohub', 'MiaoHub', 'MIAOHUB']) {
        expect(
          MiaoHubFileUri.tryEncodeLegacyAbsolutePath(
            'C:/Users/me/AppData/Local/$folder/images/Pic.PNG',
            allowGenericFallback: false,
          ),
          'miaohub-file:///images/Pic.PNG',
          reason: folder,
        );
      }
      expect(
        MiaoHubFileUri.tryEncodeLegacyAbsolutePath(
          'C:/Users/me/AppData/Roaming/miaohub/avatars/a.png',
          allowGenericFallback: false,
        ),
        'miaohub-file:///avatars/a.png',
      );
      expect(
        MiaoHubFileUri.tryEncodeLegacyAbsolutePath(
          r'C:\Users\old-user\AppData\Roaming\com.psyche\miaohub\upload\legacy.pdf',
          allowGenericFallback: false,
        ),
        'miaohub-file:///upload/legacy.pdf',
      );
      // Bare .../MiaoHub/images without AppData must not match.
      expect(
        MiaoHubFileUri.tryEncodeLegacyAbsolutePath(
          'C:/Users/me/Projects/MiaoHub/images/x.png',
          allowGenericFallback: false,
        ),
        isNull,
      );
      // Suffix / prefix folder names must not match.
      expect(
        MiaoHubFileUri.tryEncodeLegacyAbsolutePath(
          'C:/Users/me/AppData/Local/MiaoHubNotes/images/x.png',
          allowGenericFallback: false,
        ),
        isNull,
      );
    });

    test(
      'encodes Android package-private app_flutter and files style paths',
      () {
        expect(
          MiaoHubFileUri.tryEncodeLegacyAbsolutePath(
            '/data/user/0/miaowu.miaohub.app/app_flutter/fonts/a.ttf',
            allowGenericFallback: false,
          ),
          'miaohub-file:///fonts/a.ttf',
        );
        expect(
          MiaoHubFileUri.tryEncodeLegacyAbsolutePath(
            '/data/user/0/miaowu.miaohub.app/files/upload/doc.pdf',
            allowGenericFallback: false,
          ),
          'miaohub-file:///upload/doc.pdf',
        );
        // Non-miaohub package must not be claimed without generic fallback.
        expect(
          MiaoHubFileUri.tryEncodeLegacyAbsolutePath(
            '/data/user/0/com.example/app_flutter/fonts/a.ttf',
            allowGenericFallback: false,
          ),
          isNull,
        );
      },
    );

    test('rejects lookalike bundles, fake UUIDs, and nested archives', () {
      // Ordinary paths / substring MiaoHub.
      expect(
        MiaoHubFileUri.tryEncodeLegacyAbsolutePath(
          '/Users/alice/Documents/images/report.png',
          allowGenericFallback: false,
        ),
        isNull,
      );
      expect(
        MiaoHubFileUri.tryEncodeLegacyAbsolutePath(
          '/Users/alice/Projects/MiaoHub/images/x.png',
          allowGenericFallback: false,
        ),
        isNull,
      );
      // Similar-but-not-whitelist bundles/packages.
      expect(
        MiaoHubFileUri.tryEncodeLegacyAbsolutePath(
          '/Users/alice/Library/Containers/com.other.miaohub.notes/Data/Documents/images/x.png',
          allowGenericFallback: false,
        ),
        isNull,
      );
      expect(
        MiaoHubFileUri.tryEncodeLegacyAbsolutePath(
          '/Users/alice/Library/Application Support/com.other.miaohub.notes/images/x.png',
          allowGenericFallback: false,
        ),
        isNull,
      );
      expect(
        MiaoHubFileUri.tryEncodeLegacyAbsolutePath(
          '/data/user/0/com.other.miaohub.notes/app_flutter/images/x.png',
          allowGenericFallback: false,
        ),
        isNull,
      );
      expect(
        MiaoHubFileUri.tryEncodeLegacyAbsolutePath(
          'C:/Users/me/AppData/Local/MiaoHubNotes/images/x.png',
          allowGenericFallback: false,
        ),
        isNull,
      );
      // Fake / short UUID under real iOS root.
      expect(
        MiaoHubFileUri.tryEncodeLegacyAbsolutePath(
          '/var/mobile/Containers/Data/Application/ABC/Documents/upload/x.png',
          allowGenericFallback: false,
        ),
        isNull,
      );
      // Nested archives: prefixing a valid sandbox path must not claim it.
      for (final nested in const [
        '/tmp/archive/var/mobile/Containers/Data/Application/A1B2C3D4-E5F6-7890-ABCD-EF1234567890/Documents/images/x.png',
        '/tmp/archive/Users/alice/Library/Developer/CoreSimulator/Devices/A1B2C3D4-E5F6-7890-ABCD-EF1234567890/data/Containers/Data/Application/A1B2C3D4-E5F6-7890-ABCD-EF1234567890/Documents/images/sim.png',
        '/tmp/archive/Users/alice/Library/Application Support/miaowu.miaohub.app/images/a.png',
        '/tmp/archive/Users/alice/Library/Containers/miaowu.miaohub.app/Data/Documents/upload/x.png',
        '/tmp/archive/C:/Users/me/AppData/Local/MiaoHub/images/Pic.PNG',
        '/tmp/archive/data/user/0/miaowu.miaohub.app/app_flutter/fonts/a.ttf',
      ]) {
        expect(
          MiaoHubFileUri.tryEncodeLegacyAbsolutePath(
            nested,
            allowGenericFallback: false,
          ),
          isNull,
          reason: nested,
        );
      }
      expect(
        MiaoHubFileUri.tryEncodeLegacyAbsolutePath(
          '/tmp/playground/app_flutter/images/x.png',
          allowGenericFallback: false,
        ),
        isNull,
      );
      expect(
        MiaoHubFileUri.tryEncodeLegacyAbsolutePath(
          '//server/share/images/a.png',
          allowGenericFallback: false,
        ),
        isNull,
      );
    });

    test('encodes iOS Simulator CoreSimulator UUID Documents paths', () {
      expect(
        MiaoHubFileUri.tryEncodeLegacyAbsolutePath(
          '/Users/alice/Library/Developer/CoreSimulator/Devices/A1B2C3D4-E5F6-7890-ABCD-EF1234567890/data/Containers/Data/Application/A1B2C3D4-E5F6-7890-ABCD-EF1234567890/Documents/images/sim.png',
          allowGenericFallback: false,
        ),
        'miaohub-file:///images/sim.png',
      );
    });

    test('encodes iOS file: URI via portable slash path', () {
      expect(
        MiaoHubFileUri.tryEncodeLegacyAbsolutePath(
          'file:///var/mobile/Containers/Data/Application/A1B2C3D4-E5F6-7890-ABCD-EF1234567890/Documents/images/pic.png',
          allowGenericFallback: false,
        ),
        'miaohub-file:///images/pic.png',
      );
    });

    test('normalizes Windows managed root Images casing under AppData', () {
      expect(
        MiaoHubFileUri.tryEncodeLegacyAbsolutePath(
          r'C:\Users\me\AppData\Local\MiaoHub\Images\x.png',
          allowGenericFallback: false,
        ),
        'miaohub-file:///images/x.png',
      );
    });

    test('encodes macOS Application Support miaohub bundle paths', () {
      expect(
        MiaoHubFileUri.tryEncodeLegacyAbsolutePath(
          '/Users/alice/Library/Application Support/miaowu.miaohub.app/images/a.png',
          allowGenericFallback: false,
        ),
        'miaohub-file:///images/a.png',
      );
    });

    test('uses generic managed-subdir fallback', () {
      expect(
        MiaoHubFileUri.tryEncodeLegacyAbsolutePath(
          '/some/random/place/images/nested/file.png',
        ),
        'miaohub-file:///images/nested/file.png',
      );
    });

    test('rejects POSIX backslash filenames instead of splitting path', () {
      expect(
        MiaoHubFileUri.tryEncodeLegacyAbsolutePath(
          r'/var/mobile/Containers/Data/Application/A1B2C3D4-E5F6-7890-ABCD-EF1234567890/Documents/images/a\b.png',
        ),
        isNull,
      );
      expect(
        MiaoHubFileUri.tryEncodeLegacyAbsolutePath(
          r'/some/random/place/images/a\b.png',
        ),
        isNull,
      );
    });

    test('returns null when managed root/filename requirements fail', () {
      expect(
        MiaoHubFileUri.tryEncodeLegacyAbsolutePath(
          '/var/mobile/Documents/cache/x.png',
        ),
        isNull,
      );
      expect(
        MiaoHubFileUri.tryEncodeLegacyAbsolutePath(
          '/var/mobile/Documents/upload',
        ),
        isNull,
      );
      expect(
        MiaoHubFileUri.tryEncodeLegacyAbsolutePath(
          '/var/mobile/Documents/upload/',
        ),
        isNull,
      );
      expect(
        MiaoHubFileUri.tryEncodeLegacyAbsolutePath('/tmp/only-file.png'),
        isNull,
      );
    });
  });

  group('MiaoHubFileUri.isMiaoHubFileUri', () {
    test('is a cheap prefix check', () {
      expect(
        MiaoHubFileUri.isMiaoHubFileUri('miaohub-file:///upload/a.png'),
        isTrue,
      );
      expect(MiaoHubFileUri.isMiaoHubFileUri('miaohub-file:anything'), isTrue);
      expect(MiaoHubFileUri.isMiaoHubFileUri('file:///upload/a.png'), isFalse);
      expect(
        MiaoHubFileUri.isMiaoHubFileUri('MiaoHub-file:///upload/a.png'),
        isFalse,
      );
      expect(MiaoHubFileUri.isMiaoHubFileUri(''), isFalse);
    });
  });

  group('MiaoHubFileUri.encodeFromAbsolute', () {
    test('encodes only paths under root/<managed>/', () {
      expect(
        MiaoHubFileUri.encodeFromAbsolute(
          '/data/app/upload/a.png',
          root: '/data/app',
        ),
        'miaohub-file:///upload/a.png',
      );
      expect(
        MiaoHubFileUri.encodeFromAbsolute(
          '/data/app/images/nested/b.png',
          root: '/data/app',
        ),
        'miaohub-file:///images/nested/b.png',
      );
    });

    test('returns null for external or unmanaged paths', () {
      expect(
        MiaoHubFileUri.encodeFromAbsolute(
          '/other/place/upload/a.png',
          root: '/data/app',
        ),
        isNull,
      );
      expect(
        MiaoHubFileUri.encodeFromAbsolute(
          '/data/app/cache/a.png',
          root: '/data/app',
        ),
        isNull,
      );
      expect(
        MiaoHubFileUri.encodeFromAbsolute('/data/app/upload', root: '/data/app'),
        isNull,
      );
    });

    test('encodes Windows-style absolute paths under root', () {
      expect(
        MiaoHubFileUri.encodeFromAbsolute(
          r'C:\Users\me\AppData\Local\MiaoHub\upload\a.png',
          root: r'C:\Users\me\AppData\Local\MiaoHub',
        ),
        'miaohub-file:///upload/a.png',
      );
    });

    test('rejects backslash in filename segments', () {
      expect(
        MiaoHubFileUri.encodeFromAbsolute(
          r'/data/app/upload/a\b.png',
          root: '/data/app',
        ),
        isNull,
      );
      expect(
        MiaoHubFileUri.decodeToSegments('miaohub-file:///upload/a%5Cb.png'),
        isNull,
      );
    });
    test('percent-encodes special characters in filenames', () {
      expect(
        MiaoHubFileUri.encodeFromAbsolute(
          '/data/app/upload/report final.pdf',
          root: '/data/app',
        ),
        'miaohub-file:///upload/report%20final.pdf',
      );
      expect(
        MiaoHubFileUri.encodeFromAbsolute(
          '/data/app/upload/a#b.png',
          root: '/data/app',
        ),
        'miaohub-file:///upload/a%23b.png',
      );
    });
  });
}
