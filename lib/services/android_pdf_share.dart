import 'dart:io';
import 'dart:typed_data';

import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';

/// Android share_plus copies a path-backed file into its own FileProvider
/// cache before launching the chooser. Only the input belongs to this job.
Future<ShareResult> shareAndroidPdf({
  required Uint8List bytes,
  required String fileName,
  required Future<ShareResult> Function(XFile file) share,
}) async {
  if (!RegExp(r'^FOSScanner(?:_searchable)?_\d+\.pdf$').hasMatch(fileName)) {
    throw ArgumentError('Invalid PDF attachment name');
  }
  final cache = await getTemporaryDirectory();
  final staging = await cache.createTemp('fosscanner-share-');
  final file = File('${staging.path}/$fileName');
  try {
    await file.writeAsBytes(bytes);
    return await share(XFile(file.path, mimeType: 'application/pdf'));
  } finally {
    // Keep the result of the share even if Android has evicted the file or
    // cleanup fails. Never recursively remove a cache directory.
    try {
      await file.delete();
    } on FileSystemException {
      // Best effort.
    }
    try {
      await staging.delete();
    } on FileSystemException {
      // An unexpected entry must be left alone.
    }
  }
}
