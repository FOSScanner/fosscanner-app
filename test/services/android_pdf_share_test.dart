import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fosscanner/services/android_pdf_share.dart';
import 'package:share_plus/share_plus.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const paths = MethodChannel('plugins.flutter.io/path_provider');
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  final bytes = Uint8List.fromList('%PDF-1.5\nfixture\n%%EOF'.codeUnits);
  late Directory cache;
  late File published;

  setUp(() async {
    cache = await Directory.systemTemp.createTemp('pdf_share_test_');
    messenger.setMockMethodCallHandler(paths, (_) async => cache.path);
    final provider = await Directory('${cache.path}/share_plus').create();
    published = File('${provider.path}/FOSScanner_123.pdf');
  });

  tearDown(() async {
    messenger.setMockMethodCallHandler(paths, null);
    await cache.delete(recursive: true);
  });

  for (final status in ShareResultStatus.values) {
    test('only the staging copy is removed after $status', () async {
      final result = await shareAndroidPdf(
        bytes: bytes,
        fileName: 'FOSScanner_123.pdf',
        share: (file) async {
          expect(file.name, 'FOSScanner_123.pdf');
          expect(file.mimeType, 'application/pdf');
          expect(await file.readAsBytes(), bytes);
          await File(file.path).copy(published.path);
          return ShareResult('', status);
        },
      );
      expect(result.status, status);
      expect(await published.readAsBytes(), bytes);
      expect(cache.listSync().map((entry) => entry.path), [
        published.parent.path,
      ]);
    });
  }

  test(
    'a failed share removes the searchable input and preserves the error',
    () async {
      final error = StateError('share failed');
      await expectLater(
        shareAndroidPdf(
          bytes: bytes,
          fileName: 'FOSScanner_searchable_123.pdf',
          share: (file) async {
            expect(await file.readAsBytes(), bytes);
            throw error;
          },
        ),
        throwsA(same(error)),
      );
      expect(cache.listSync().map((entry) => entry.path), [
        published.parent.path,
      ]);
    },
  );

  test(
    'already removed inputs and unrelated entries survive cleanup safely',
    () async {
      late File unrelated;
      final result = await shareAndroidPdf(
        bytes: bytes,
        fileName: 'FOSScanner_123.pdf',
        share: (file) async {
          final input = File(file.path);
          unrelated = File('${input.parent.path}/other.pdf');
          await unrelated.writeAsBytes(bytes);
          await input.delete();
          return const ShareResult('', ShareResultStatus.dismissed);
        },
      );
      expect(result.status, ShareResultStatus.dismissed);
      expect(await unrelated.readAsBytes(), bytes);
    },
  );

  test('rejects a path outside the staging directory', () async {
    await expectLater(
      shareAndroidPdf(
        bytes: bytes,
        fileName: '../FOSScanner_123.pdf',
        share: (_) async => fail('Unexpected share'),
      ),
      throwsArgumentError,
    );
    expect(cache.listSync().map((entry) => entry.path), [
      published.parent.path,
    ]);
  });
}
