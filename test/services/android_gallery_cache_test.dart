import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:fosscanner/services/android_gallery_cache.dart';

void main() {
  const uuid = '3ced438e-f09e-4e8a-aec6-1f24eee347e1';
  late Directory sandbox;
  late Directory root;
  late AndroidGalleryCache cache;

  setUp(() async {
    sandbox = await Directory.systemTemp.createTemp('picker_test_');
    root = await Directory('${sandbox.path}/cache').create();
    cache = AndroidGalleryCache(root);
  });

  tearDown(() => sandbox.delete(recursive: true));

  test('removes only the selected native picker copies', () async {
    final folder = await Directory('${root.path}/$uuid').create();
    final picked = await File('${folder.path}/image.jpg').writeAsString('copy');
    final scaled = await File(
      '${root.path}/scaled_photo.png',
    ).writeAsString('copy');
    final other = await File(
      '${root.path}/scaled_other.png',
    ).writeAsString('other');
    await cache.remove(picked.path);
    await cache.remove(scaled.path);
    await cache.remove(scaled.path);
    expect(await folder.exists(), isFalse);
    expect(await scaled.exists(), isFalse);
    expect(await other.readAsString(), 'other');
  });

  test(
    'preserves originals, other cache files and unexpected siblings',
    () async {
      final folder = await Directory('${root.path}/$uuid').create();
      final copy = await File('${folder.path}/copy.jpg').writeAsString('copy');
      final original = await File(
        '${sandbox.path}/scaled_original.jpg',
      ).writeAsString('original');
      final sibling = await File(
        '${folder.path}/other.jpg',
      ).writeAsString('other');
      final draft = await Directory('${root.path}/draft').create();
      final page = await File('${draft.path}/page.jpg').writeAsString('draft');
      final similar = await Directory('${root.path}-other').create();
      final unrelated = await File(
        '${similar.path}/scaled_photo.jpg',
      ).writeAsString('other');
      for (final path in [
        original.path,
        page.path,
        unrelated.path,
        '${root.path}/../scaled_original.jpg',
        '${folder.path}/../scaled_original.jpg',
        '${root.path}/scaled_',
        'scaled_original.jpg',
      ]) {
        await cache.remove(path);
      }
      await cache.remove(copy.path);
      expect(await copy.exists(), isFalse);
      expect(await sibling.readAsString(), 'other');
      expect(await original.readAsString(), 'original');
      expect(await page.readAsString(), 'draft');
      expect(await unrelated.readAsString(), 'other');
    },
  );

  test('never follows a linked folder or removes a linked file', () async {
    final original = await File(
      '${sandbox.path}/photo.jpg',
    ).writeAsString('original');
    final folder = await Link('${root.path}/$uuid').create(sandbox.path);
    final file = await Link(
      '${root.path}/scaled_photo.jpg',
    ).create(original.path);
    await cache.remove('${folder.path}/photo.jpg');
    await cache.remove(file.path);
    expect(await original.readAsString(), 'original');
    expect(await file.exists(), isTrue);
    expect(await folder.exists(), isTrue);
  });
}
