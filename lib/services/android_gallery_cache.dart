import 'dart:io';

import 'package:flutter/services.dart';
import 'package:path_provider/path_provider.dart';

/// Only handles paths returned for this selection by image_picker_android.
/// A UUID directory or a scaled filename alone cannot establish ownership.
class AndroidGalleryCache {
  AndroidGalleryCache(this.root);

  final Directory root;
  static final _pickerDirectory = RegExp(
    r'^[0-9a-f]{8}-[0-9a-f]{4}-4[0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$',
  );

  static Future<AndroidGalleryCache?> open() async {
    try {
      return AndroidGalleryCache(await getApplicationCacheDirectory());
    } on PlatformException {
      return null;
    } on MissingPluginException {
      return null;
    } on MissingPlatformDirectoryException {
      return null;
    }
  }

  Future<void> remove(String path) async {
    final prefix = '${root.path}/';
    if (!root.isAbsolute || !path.startsWith(prefix)) return;
    final parts = path.substring(prefix.length).split('/');
    final name = parts.last;
    if (name.isEmpty || name == '.' || name == '..' || name.contains('\\')) {
      return;
    }
    final scaled =
        parts.length == 1 && name.startsWith('scaled_') && name.length > 7;
    final nested = parts.length == 2 && _pickerDirectory.hasMatch(parts.first);
    if (!scaled && !nested) return;

    try {
      if (await FileSystemEntity.type(root.path, followLinks: false) !=
          FileSystemEntityType.directory) {
        return;
      }
      final file = File(path);
      if (nested &&
          await FileSystemEntity.type(file.parent.path, followLinks: false) !=
              FileSystemEntityType.directory) {
        return;
      }
      if (await FileSystemEntity.type(path, followLinks: false) !=
          FileSystemEntityType.file) {
        return;
      }
      await file.delete();
      if (nested) await file.parent.delete();
    } on FileSystemException {
      // The OS may have evicted the file or the folder may contain other data.
    }
  }
}
