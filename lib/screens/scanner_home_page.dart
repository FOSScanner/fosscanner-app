import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart'
    show TargetPlatform, debugPrint, defaultTargetPlatform, kDebugMode, kIsWeb;
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart' show BoxHitTestResult, RenderMetaData;
import 'package:flutter/scheduler.dart' show Ticker;
import 'package:flutter/semantics.dart'
    show CustomSemanticsAction, OrdinalSortKey, SemanticsService;
import 'package:flutter/services.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:image_picker/image_picker.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:share_plus/share_plus.dart';
import 'package:url_launcher/url_launcher.dart';

import '../services/android_gallery_cache.dart';
import '../models/scanned_page.dart';
import '../services/android_pdf_share.dart';
import '../services/document_memory.dart';
import '../services/draft_store.dart';
import '../services/image_metadata.dart';
import '../services/image_pdf_service.dart' as image_pdf;
import '../services/ocr_service.dart' as ocr_service;
import '../services/platform_capabilities.dart';
import '../widgets/transient_message.dart';
import '../widgets/camera_settings_button.dart';
import 'barcode_scan_screen.dart';
import 'corner_adjust_screen.dart';
import 'page_preview_screen.dart';

// Quantize resize requests to at most five cache keys per image. Keep the
// existing phone size and cap an RGBA thumbnail at 4 MiB (1024 × 1024).
int _thumbnailDecodeEdge(BuildContext context, BoxConstraints constraints) {
  final physicalEdge =
      constraints.biggest.longestSide * MediaQuery.devicePixelRatioOf(context);
  return ((physicalEdge / 128).ceil() * 128).clamp(512, 1024);
}

const _sourceCodeUrl = 'https://github.com/FOSScanner/fosscanner-app';
const _appLogoAsset = 'assets/icon/icon.svg';

class _DocumentCapacityException implements Exception {
  const _DocumentCapacityException();
}

enum _PhotoIntakeResult { added, skipped, capacityReached, stopped }

enum _ImageRejection {
  unreadable('unreadable', 'Could not read this photo.'),
  fileTooLarge(
    'file too large',
    'This image file is too large to process safely. Choose a file under '
        '${maxEncodedImageBytes ~/ (1024 * 1024)} MB.',
  ),
  dimensions(
    'unsupported size',
    'This image is too small or has unsupported dimensions. '
        'Choose another image, or resize a large image and try again.',
  ),
  memory(
    'memory limit',
    'This image needs too much temporary memory to process safely. '
        'Remove pages or choose a smaller image.',
  );

  const _ImageRejection(this.reason, this.message);
  final String reason;
  final String message;
}

class _ImportReport {
  final _counts = <_ImageRejection, int>{};

  void record(_ImageRejection rejection) {
    _counts.update(rejection, (count) => count + 1, ifAbsent: () => 1);
  }

  String? get summary {
    if (_counts.isEmpty) return null;
    final total = _counts.values.reduce((a, b) => a + b);
    final reasons = _counts.entries.map(
      (entry) => '${entry.value} ${entry.key.reason}',
    );
    final images = total == 1 ? 'image' : 'images';
    return "$total $images couldn't be added: ${reasons.join(', ')}.";
  }
}

enum _CameraRecovery { retry, gallery }

/// Which exporter owns the running PDF generation, and therefore how a
/// cancellation has to reach it: the native renderer needs a channel message,
/// the Dart image-only exporter only polls the flag this screen already sets.
enum _PdfExporter { searchable, imageOnly }

typedef SourceImageSizeReader = Future<Size> Function(Uint8List imageBytes);

class ScannerHomePage extends StatefulWidget {
  const ScannerHomePage({
    super.key,
    this.initialPages = const [],
    this.sharePlus,
    this.searchablePdfEnabled,
    this.draftStore = const NoOpDraftStore(),
    this.cornerAdjustOperations = const DefaultCornerAdjustOperations(),
    this.sourceImageSizeReader = readEncodedImageSize,
  });

  final List<ScannedPage> initialPages;
  final SharePlus? sharePlus;
  final bool? searchablePdfEnabled;
  final DraftStore draftStore;
  final CornerAdjustOperations cornerAdjustOperations;
  final SourceImageSizeReader sourceImageSizeReader;

  @override
  State<ScannerHomePage> createState() => _ScannerHomePageState();
}

class _PageDrag {
  _PageDrag(this.pointer, this.index, this.page, this.position);

  final int pointer;
  final int index;
  final ScannedPage page;
  final ScrollPosition position;
  Offset? offset;
  int? dropIndex;
  Duration lastTick = Duration.zero;
}

class _ScannerHomePageState extends State<ScannerHomePage>
    with SingleTickerProviderStateMixin {
  final _gridKey = GlobalKey();
  final _hoveredPage = ValueNotifier<int?>(null);
  late final Ticker _dragTicker;
  final _pressedPointers = <int, int>{};
  _PageDrag? _drag;

  late final List<ScannedPage> _pages;
  late final SharePlus _sharePlus;
  final ImagePicker _picker = ImagePicker();
  final ImageProcessingQueue _imageProcessingQueue = ImageProcessingQueue();
  late final Future<void> _initialDraftRestore;
  Future<void> _draftWriteTail = Future<void>.value();
  List<ScannedPage>? _pendingDraftSnapshot;
  List<ScannedPage>? _activeDraftSnapshot;
  ScannedPage? _undoPage;
  bool _isDraftSaveScheduled = false;
  bool _draftSaveFailed = false;
  String? _deferredMessage;
  var _draftRevision = 0;
  var _documentGeneration = 0;
  var _undoGeneration = 0;
  final GlobalKey _shareButtonKey = GlobalKey();
  bool _useOcr = false;
  bool _isGeneratingPdf = false;
  bool _isSharingPdf = false;
  bool _isCancellingPdf = false;
  double? _pdfProgress;
  _PdfExporter? _pdfExporter;
  bool _isPickingImages = false;
  bool _reviewPending = false;
  bool _isRestoringDraft = false;
  bool _draftRestoreFailed = false;
  bool _isClearingDraft = false;
  bool _isOpeningImageRoute = false;
  late bool _cameraSupported;

  @override
  void initState() {
    super.initState();
    _dragTicker = createTicker(_scrollDuringDrag);
    _pages = [...widget.initialPages];
    _sharePlus = widget.sharePlus ?? SharePlus.instance;
    _cameraSupported = _picker.supportsImageSource(ImageSource.camera);
    _isRestoringDraft = _pages.isEmpty;
    _initialDraftRestore = _isRestoringDraft
        ? _restoreDraft()
        : Future<void>.value();
    _draftWriteTail = _initialDraftRestore;
    // Android can destroy MainActivity while the system picker/camera is in
    // front. image_picker stores that pending result for the restarted app,
    // but it is lost permanently unless retrieveLostData is called at startup.
    if (defaultTargetPlatform == TargetPlatform.android) {
      unawaited(_recoverLostImages());
    }
  }

  Future<void> _restoreDraft() async {
    final revision = _draftRevision;
    try {
      final restored = await widget.draftStore.load();
      if (!mounted || revision != _draftRevision || _pages.isNotEmpty) return;
      if (restored.length > maxDocumentPages ||
          retainedPageImageBytes(restored) > maxRetainedDocumentBytes) {
        throw const _DocumentCapacityException();
      }
      setState(() {
        _pages.addAll(restored);
        _draftRestoreFailed = false;
      });
      await _notifyInterruptedReview();
    } catch (_) {
      if (mounted) setState(() => _draftRestoreFailed = true);
    } finally {
      if (mounted) setState(() => _isRestoringDraft = false);
    }
  }

  Future<void> _notifyInterruptedReview() async {
    final journal = widget.draftStore;
    if (journal is! DraftReviewJournal) return;
    try {
      if (!await journal.hasPendingReview() || !mounted) return;
      await showDialog<void>(
        context: context,
        builder: (context) => AlertDialog(
          title: const Text('Review interrupted'),
          scrollable: true,
          content: const Text(
            'Some images may not have been added. Check your draft and '
            'select or capture any missing images again.',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: const Text('OK'),
            ),
          ],
        ),
      );
      if (mounted) await journal.setReviewPending(false);
    } catch (_) {
      // A marker failure must never prevent restoration of the saved pages.
    }
  }

  Future<void> _beginReview() async {
    final journal = widget.draftStore;
    if (_reviewPending || journal is! DraftReviewJournal) return;
    try {
      await _draftWriteTail;
      if (!mounted || _isClearingDraft) return;
      await journal.setReviewPending(true);
      _reviewPending = true;
    } catch (_) {
      // Continue reviewing even if the cache cannot retain the marker.
    }
  }

  void _finishReview() {
    final journal = widget.draftStore;
    if (!_reviewPending || !mounted || journal is! DraftReviewJournal) return;
    _reviewPending = false;
    // Keep the marker until the final accepted page is durably saved.
    _draftWriteTail = _draftWriteTail.then((_) async {
      if (_draftSaveFailed) return;
      try {
        await journal.setReviewPending(false);
      } catch (_) {
        // A stale marker is safer than silently losing a review.
      }
    });
  }

  Future<void> _retryDraftRestore() async {
    if (_isRestoringDraft || _isClearingDraft || !_draftRestoreFailed) return;
    setState(() => _isRestoringDraft = true);
    await _restoreDraft();
    if (mounted &&
        !_draftRestoreFailed &&
        defaultTargetPlatform == TargetPlatform.android) {
      unawaited(_recoverLostImages());
    }
  }

  Future<void> _discardFailedDraft() async {
    if (_isRestoringDraft || _isClearingDraft || !_draftRestoreFailed) return;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Discard saved draft?'),
        scrollable: true,
        content: const Text(
          'This permanently deletes the cached draft and its backup, including '
          'any pages that might still be recoverable. Exported PDFs are not removed.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Discard draft'),
          ),
        ],
      ),
    );
    if (confirmed != true ||
        !mounted ||
        _isRestoringDraft ||
        _isClearingDraft ||
        !_draftRestoreFailed) {
      return;
    }
    await _clearCurrentDraft();
    if (mounted &&
        !_draftRestoreFailed &&
        defaultTargetPlatform == TargetPlatform.android) {
      unawaited(_recoverLostImages());
    }
  }

  Widget _buildDraftRestoreFailure() => Scaffold(
    appBar: AppBar(title: const Text('FOSScanner')),
    body: SafeArea(
      top: false,
      child: Center(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Semantics(
                liveRegion: true,
                child: Text(
                  'Could not restore the saved draft',
                  style: Theme.of(context).textTheme.headlineSmall,
                  textAlign: TextAlign.center,
                ),
              ),
              const SizedBox(height: 16),
              const Text(
                'Your cached draft may still be recoverable. Adding images is '
                'paused to avoid replacing it. Check storage access and retry, '
                'or explicitly discard the draft to start again. '
                'Drafts are temporary app-cache data, not saved PDFs.',
                textAlign: TextAlign.center,
              ),
              const SizedBox(height: 24),
              if (_isRestoringDraft || _isClearingDraft)
                const CircularProgressIndicator(
                  semanticsLabel: 'Opening draft',
                ),
              FilledButton(
                onPressed: _isRestoringDraft || _isClearingDraft
                    ? null
                    : _retryDraftRestore,
                child: const Text('Retry restoration'),
              ),
              TextButton(
                onPressed: _isRestoringDraft || _isClearingDraft
                    ? null
                    : _discardFailedDraft,
                child: const Text('Discard saved draft'),
              ),
            ],
          ),
        ),
      ),
    ),
  );

  void _queueDraftSave() {
    if (_isClearingDraft || _isRestoringDraft || _draftRestoreFailed) return;
    _pendingDraftSnapshot = List<ScannedPage>.of(_pages);
    _draftRevision++;
    if (_isDraftSaveScheduled) return;
    _isDraftSaveScheduled = true;
    _draftWriteTail = _draftWriteTail.then((_) async {
      try {
        // Retain only the active write and the newest pending revision when
        // edits arrive faster than storage can commit a complete document.
        while (_pendingDraftSnapshot != null) {
          final snapshot = _pendingDraftSnapshot!;
          _pendingDraftSnapshot = null;
          _activeDraftSnapshot = snapshot;
          try {
            await widget.draftStore.save(snapshot);
            if (mounted) setState(() => _draftSaveFailed = false);
          } catch (_) {
            if (mounted) setState(() => _draftSaveFailed = true);
          } finally {
            _activeDraftSnapshot = null;
            if (mounted) setState(() {});
          }
        }
      } finally {
        _isDraftSaveScheduled = false;
        if (mounted) setState(() {});
      }
    });
  }

  Future<bool> _queueDraftClear() {
    _draftRevision++;
    final clearOperation = _draftWriteTail.then((_) async {
      try {
        await widget.draftStore.clear();
        return true;
      } catch (_) {
        if (mounted) _showMessage('Could not clear the saved draft.');
        return false;
      }
    });
    _draftWriteTail = clearOperation.then<void>((_) {});
    return clearOperation;
  }

  int _retainedImageBytesFor(Iterable<ScannedPage> pages) =>
      retainedPageImageBytes([
        ...pages,
        ...?_activeDraftSnapshot,
        ...?_pendingDraftSnapshot,
        ?_undoPage,
      ]);

  int get _retainedImageBytes => _retainedImageBytesFor(_pages);

  bool get _isDocumentInteractionLocked =>
      _draftRestoreFailed ||
      _isClearingDraft ||
      _isGeneratingPdf ||
      _isPickingImages ||
      _isOpeningImageRoute;

  bool get _canExport =>
      _pages.isNotEmpty && !_isRestoringDraft && !_isDocumentInteractionLocked;

  bool get _canStartImagePick =>
      !_draftRestoreFailed &&
      !_isRestoringDraft &&
      !_isClearingDraft &&
      !_isGeneratingPdf &&
      !_isOpeningImageRoute &&
      canRetainDocument(
        currentBytes: _retainedImageBytes,
        currentPages: _pages.length,
        incomingBytes: 1,
      );

  static const _documentMemoryLimitMessage =
      'There is not enough document memory for this image. '
      'Export a copy, then remove pages or choose a smaller image.';

  String get _documentLimitMessage => _pages.length >= maxDocumentPages
      ? 'This document has reached the $maxDocumentPages-page limit. '
            'Export it to keep a copy, then remove pages or clear the draft '
            'before adding more.'
      : _documentMemoryLimitMessage;

  String? get _imageIntakeStatus {
    if (_isRestoringDraft) {
      return 'Restoring your draft. Wait for restoration to finish before adding images.';
    }
    if (_isClearingDraft) {
      return 'Clearing your draft. Wait for clearing to finish before adding images.';
    }
    if (_isGeneratingPdf) {
      return 'Export is in progress. Finish or cancel the export before adding images.';
    }
    if (_isPickingImages || _isOpeningImageRoute) {
      return 'Image selection or page review is in progress. Finish or cancel it '
          'before adding more images.';
    }
    if (!_canStartImagePick) {
      if (_pages.length >= maxDocumentPages) return _documentLimitMessage;
      return '$_documentMemoryLimitMessage '
          'Memory held by Undo or a pending draft save is released when they finish.';
    }
    if (!_cameraSupported) {
      return 'Camera capture is unavailable on this device. '
          'Use Import from gallery to add images.';
    }
    return null;
  }

  void _showDocumentLimit([_ImportReport? report]) =>
      _showMessageWithSummary(_documentLimitMessage, report);

  void _showMessageWithSummary(String message, _ImportReport? report) {
    if (!mounted) return;
    final summary = report?.summary;
    _showMessage(summary == null ? message : '$message $summary');
  }

  void _showUnsupportedImageDimensions() =>
      _showMessage(_ImageRejection.dimensions.message);

  bool _tryAddPage(
    ScannedPage page, {
    required int documentGeneration,
    _ImportReport? report,
  }) {
    if (_isClearingDraft ||
        _isGeneratingPdf ||
        !mounted ||
        documentGeneration != _documentGeneration) {
      return false;
    }
    if (!canRetainDocument(
      currentBytes: _retainedImageBytesFor([..._pages, page]),
      currentPages: _pages.length,
      incomingBytes: 0,
    )) {
      _showDocumentLimit(report);
      return false;
    }
    setState(() => _pages.add(page));
    _queueDraftSave();
    return true;
  }

  void _showMessage(String message) {
    // Only the newest informational message survives until Undo expires or is
    // used. New deletions, export, and explicit clearing deliberately discard it.
    if (_undoPage != null) {
      _deferredMessage = message;
    } else {
      showTransientMessage(context, message);
    }
  }

  Future<void> _openSourceCode() async {
    try {
      final launched = await launchUrl(
        Uri.parse(_sourceCodeUrl),
        mode: LaunchMode.externalApplication,
      );
      if (!launched) _showMessage('Could not open the source code link.');
    } catch (_) {
      _showMessage('Could not open the source code link.');
    }
  }

  Future<void> _showAppInfo() async {
    final packageInfo = await PackageInfo.fromPlatform();
    if (!mounted) return;
    final theme = Theme.of(context);
    final mutedStyle = theme.textTheme.bodySmall?.copyWith(
      color: theme.colorScheme.onSurfaceVariant,
    );

    await showDialog<void>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Row(
          children: [
            SvgPicture.asset(_appLogoAsset, width: 40, height: 40),
            const SizedBox(width: 12),
            const Expanded(child: Text('FOSScanner')),
          ],
        ),
        content: SingleChildScrollView(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                'Version ${packageInfo.version} (build ${packageInfo.buildNumber})',
                style: mutedStyle,
              ),
              const SizedBox(height: 16),
              const Text(
                'A privacy-first, free and open-source document scanner. '
                'Scan documents with your camera, auto-crop and dewarp them, '
                'and export a PDF — all on-device. No accounts, no cloud, '
                'no tracking.',
              ),
              const SizedBox(height: 20),
              const Divider(height: 1),
              const SizedBox(height: 12),
              TextButton.icon(
                onPressed: _openSourceCode,
                icon: const Icon(Icons.code),
                label: const Text('View source code'),
              ),
              const SizedBox(height: 4),
              TextButton.icon(
                onPressed: () => showLicensePage(
                  context: dialogContext,
                  applicationName: 'FOSScanner',
                  applicationVersion:
                      '${packageInfo.version} (build ${packageInfo.buildNumber})',
                  applicationIcon: SvgPicture.asset(
                    _appLogoAsset,
                    width: 48,
                    height: 48,
                  ),
                ),
                icon: const Icon(Icons.description_outlined),
                label: const Text('View licenses'),
              ),
              const SizedBox(height: 4),
              Text('Licensed under the GNU GPL v3.0', style: mutedStyle),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(),
            child: const Text('Close'),
          ),
        ],
      ),
    );
  }

  Future<void> _recoverLostImages() async {
    final documentGeneration = _documentGeneration;
    // Block a second picker request until startup recovery has completed; two
    // simultaneous results could otherwise push overlapping adjustment routes.
    _isPickingImages = true;
    try {
      // Restore the existing pages before admitting a recovered image so its
      // processing budget and next saved snapshot include the whole document.
      await _initialDraftRestore;
      if (!mounted || _draftRestoreFailed) return;
      final response = await _picker.retrieveLostData();
      if (!mounted || response.isEmpty) return;
      if (response.exception != null) {
        _showMessage('Could not recover the interrupted image selection.');
        return;
      }

      final files =
          response.files ?? [if (response.file != null) response.file!];
      final report = files.length > 1 ? _ImportReport() : null;
      for (var index = 0; index < files.length; index++) {
        if (!mounted) {
          for (final remaining in files.skip(index)) {
            await _deleteFileQuietly(remaining.path);
          }
          return;
        }
        // Android image_picker recovery paths are app-owned cache copies.
        final result = await _addCapturedPhoto(
          files[index],
          source: PageReviewSource.recovered,
          isBatchImport: files.length > 1,
          batchPosition: index + 1,
          batchCount: files.length,
          report: report,
          cleanup: _deleteFileQuietly,
          documentGeneration: documentGeneration,
        );
        if (result == _PhotoIntakeResult.capacityReached ||
            result == _PhotoIntakeResult.stopped) {
          // Recovered files are app-owned copies, so the rest of a stopped or
          // full batch is deleted rather than left in the cache.
          for (final remaining in files.skip(index + 1)) {
            await _deleteFileQuietly(remaining.path);
          }
          if (result == _PhotoIntakeResult.stopped) _showImportStopped(report);
          return;
        }
      }
      _showImportSummary(report, documentGeneration);
    } catch (_) {
      _showMessage('Could not recover the interrupted image selection.');
    } finally {
      _finishReview();
      if (mounted) setState(() => _isPickingImages = false);
    }
  }

  // Best-effort cleanup: the picker temp file is no longer needed once its
  // bytes are in app-managed memory (and, on native, queued for draft save).
  Future<void> _deleteFileQuietly(String path) async {
    try {
      await File(path).delete();
    } catch (_) {
      // Nothing actionable if cleanup fails; the OS will reclaim temp
      // storage eventually regardless.
    }
  }

  bool _isDefinitiveCameraUnavailable(Object error) =>
      error is PlatformException &&
      const {'camera-unavailable', 'no_available_camera'}.contains(error.code);

  Future<_CameraRecovery?> _showCameraFailure(Object error) {
    final code = error is PlatformException ? error.code : null;
    final unavailable = _isDefinitiveCameraUnavailable(error);
    final needsSettings =
        code == 'camera_access_denied' || code == 'camera_access_restricted';
    final message = switch (code) {
      'camera_access_denied' =>
        'Camera access was denied. Allow camera access for FOSScanner in '
            'your device settings before trying again. You can also import images.',
      'camera_access_restricted' =>
        'Camera access is restricted on this device. Check device restrictions '
            'with your device administrator. You can still import images.',
      _ when unavailable =>
        'No camera is available on this device. Import images instead.',
      _ => 'Could not open the camera. Try again or import images instead.',
    };
    return showDialog<_CameraRecovery>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Camera unavailable'),
        scrollable: true,
        content: Text(message),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Close'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(context, _CameraRecovery.gallery),
            child: const Text('Import images'),
          ),
          if (code == 'camera_access_denied') const CameraSettingsButton(),
          if (!needsSettings && !unavailable)
            TextButton(
              onPressed: () => Navigator.pop(context, _CameraRecovery.retry),
              child: const Text('Retry'),
            ),
        ],
      ),
    );
  }

  Future<void> _captureImage() async {
    if (_isRestoringDraft || _isDocumentInteractionLocked) {
      return;
    }
    if (!_canStartImagePick) {
      _showDocumentLimit();
      return;
    }
    final documentGeneration = _documentGeneration;
    _CameraRecovery? recovery;
    setState(() => _isPickingImages = true);
    try {
      await _imageProcessingQueue.idle;
      if (!mounted || documentGeneration != _documentGeneration) return;
      final XFile? photo = await _picker.pickImage(
        source: ImageSource.camera,
        maxWidth: maxPickerEdge,
        maxHeight: maxPickerEdge,
      );
      if (photo == null) return;
      // Camera capture writes a fresh file that's genuinely ours to delete.
      await _addCapturedPhoto(
        photo,
        source: PageReviewSource.camera,
        cleanup: _deleteFileQuietly,
        documentGeneration: documentGeneration,
      );
    } catch (error) {
      if (!mounted) return;
      if (_isDefinitiveCameraUnavailable(error)) {
        setState(() => _cameraSupported = false);
      }
      recovery = await _showCameraFailure(error);
    } finally {
      _finishReview();
      if (mounted) setState(() => _isPickingImages = false);
    }
    if (!mounted || documentGeneration != _documentGeneration) return;
    switch (recovery) {
      case _CameraRecovery.retry:
        await _captureImage();
      case _CameraRecovery.gallery:
        await _importFromGallery();
      case null:
        break;
    }
  }

  Future<void> _importFromGallery() async {
    if (_isRestoringDraft || _isDocumentInteractionLocked) {
      return;
    }
    if (!_canStartImagePick) {
      _showDocumentLimit();
      return;
    }
    final documentGeneration = _documentGeneration;
    setState(() => _isPickingImages = true);
    try {
      await _imageProcessingQueue.idle;
      if (!mounted || documentGeneration != _documentGeneration) return;
      final List<XFile> photos = await _picker.pickMultiImage(
        maxWidth: maxPickerEdge,
        maxHeight: maxPickerEdge,
        limit: maxDocumentPages - _pages.length,
      );
      final cache =
          !kIsWeb &&
              defaultTargetPlatform == TargetPlatform.android &&
              photos.any((photo) => photo.path.startsWith('/'))
          ? await AndroidGalleryCache.open()
          : null;
      var next = 0;
      try {
        final report = photos.length > 1 ? _ImportReport() : null;
        while (next < photos.length) {
          if (!mounted ||
              _isClearingDraft ||
              documentGeneration != _documentGeneration) {
            return;
          }
          if (!_canStartImagePick) {
            _showDocumentLimit(report);
            return;
          }
          final photo = photos[next++];
          final result = await _addCapturedPhoto(
            photo,
            source: PageReviewSource.gallery,
            isBatchImport: photos.length > 1,
            batchPosition: next,
            batchCount: photos.length,
            report: report,
            cleanup: cache?.remove,
            documentGeneration: documentGeneration,
          );
          if (result == _PhotoIntakeResult.stopped) {
            _showImportStopped(report);
            return;
          }
          if (result == _PhotoIntakeResult.capacityReached) return;
        }
        _showImportSummary(report, documentGeneration);
      } finally {
        if (cache != null) {
          for (final remaining in photos.skip(next)) {
            await cache.remove(remaining.path);
          }
        }
      }
    } catch (_) {
      _showMessage('Could not open the photo gallery.');
    } finally {
      _finishReview();
      if (mounted) setState(() => _isPickingImages = false);
    }
  }

  void _showImportSummary(_ImportReport? report, int documentGeneration) {
    if (!mounted || documentGeneration != _documentGeneration) return;
    if (report?.summary case final summary?) _showMessage(summary);
  }

  void _showImportStopped(_ImportReport? report) {
    _showMessageWithSummary(
      'Import stopped. Pages already added were kept; the remaining images '
      'were not added.',
      report,
    );
  }

  CornerAdjustScreen _buildEditor(
    Uint8List originalBytes, {
    ScannedPage? page,
    PageReviewSource? source,
    bool isBatchImport = false,
    int? batchPosition,
    int? batchCount,
    VoidCallback? onStopImport,
  }) {
    return CornerAdjustScreen(
      originalBytes: originalBytes,
      source: source,
      isBatchImport: isBatchImport,
      batchPosition: batchPosition,
      batchCount: batchCount,
      onStopImport: onStopImport,
      initialCorners: page?.corners,
      startWithAdjustments: page != null,
      initialFilter: page?.filter ?? PageFilter.original,
      initialRotationQuarterTurns: page?.rotationQuarterTurns ?? 0,
      initialBrightness: page?.brightness ?? 0,
      initialContrast: page?.contrast ?? 1,
      operations: widget.cornerAdjustOperations,
      processingQueue: _imageProcessingQueue,
    );
  }

  /// Shared by camera capture and gallery import: read the file's bytes,
  /// optionally delete the source file, then (native only) run the photo
  /// through the detect/adjust flow before adding it as a page.
  Future<_PhotoIntakeResult> _addCapturedPhoto(
    XFile photo, {
    required PageReviewSource source,
    bool isBatchImport = false,
    int? batchPosition,
    int? batchCount,
    _ImportReport? report,
    required Future<void> Function(String path)? cleanup,
    required int documentGeneration,
  }) async {
    _PhotoIntakeResult reject(_ImageRejection rejection) {
      if (mounted && documentGeneration == _documentGeneration) {
        if (report == null) {
          _showMessage(rejection.message);
        } else {
          report.record(rejection);
        }
      }
      return _PhotoIntakeResult.skipped;
    }

    if (_isClearingDraft || documentGeneration != _documentGeneration) {
      if (cleanup != null) await cleanup(photo.path);
      return _PhotoIntakeResult.skipped;
    }

    late final Uint8List bytes;
    try {
      try {
        final declaredLength = await photo.length();
        if (declaredLength > maxEncodedImageBytes) {
          throw EncodedImageTooLargeError(maxEncodedImageBytes);
        }
        final readLimit = availableEncodedImageBytes(
          currentBytes: _retainedImageBytes,
        );
        if (readLimit == 0 || declaredLength > readLimit) {
          throw const _DocumentCapacityException();
        }
        // Enforce the residual document limit while streaming too: the source
        // can change after length(), and some XFile implementations cannot
        // provide a stable filesystem length.
        try {
          bytes = await readBoundedBytes(
            photo.openRead(0, declaredLength),
            maxBytes: readLimit,
          );
        } on EncodedImageTooLargeError {
          if (readLimit < maxEncodedImageBytes) {
            throw const _DocumentCapacityException();
          }
          rethrow;
        }
      } finally {
        if (cleanup != null) await cleanup(photo.path);
      }
    } on _DocumentCapacityException {
      _showDocumentLimit(report);
      return _PhotoIntakeResult.capacityReached;
    } on EncodedImageTooLargeError {
      return reject(_ImageRejection.fileTooLarge);
    } catch (_) {
      return reject(_ImageRejection.unreadable);
    }

    if (_isClearingDraft || documentGeneration != _documentGeneration) {
      return _PhotoIntakeResult.skipped;
    }
    if (!canRetainDocument(
      currentBytes: _retainedImageBytes,
      currentPages: _pages.length,
      incomingBytes: bytes.length,
    )) {
      _showDocumentLimit(report);
      return _PhotoIntakeResult.capacityReached;
    }

    late final Size imageSize;
    try {
      imageSize = await readEncodedImageSize(bytes);
      validateSourceImageSize(imageSize);
    } on UnsupportedError {
      return reject(_ImageRejection.dimensions);
    } catch (_) {
      return reject(_ImageRejection.unreadable);
    }
    if (!mounted ||
        _isClearingDraft ||
        documentGeneration != _documentGeneration) {
      return _PhotoIntakeResult.skipped;
    }

    if (!canProcessSourceImage(
      currentRetainedBytes: _retainedImageBytes,
      encodedBytes: bytes.length,
      size: imageSize,
    )) {
      return reject(_ImageRejection.memory);
    }

    await _beginReview();
    if (!mounted ||
        documentGeneration != _documentGeneration ||
        _isClearingDraft) {
      return _PhotoIntakeResult.skipped;
    }
    var stopRequested = false;
    final result = await Navigator.of(context).push<ScannedPage>(
      MaterialPageRoute(
        builder: (_) => _buildEditor(
          bytes,
          source: source,
          isBatchImport: isBatchImport,
          batchPosition: batchPosition,
          batchCount: batchCount,
          onStopImport: () => stopRequested = true,
        ),
      ),
    );
    if (stopRequested) return _PhotoIntakeResult.stopped;
    if (result == null ||
        !mounted ||
        _isClearingDraft ||
        documentGeneration != _documentGeneration) {
      return _PhotoIntakeResult.skipped;
    }
    return _tryAddPage(
          result,
          documentGeneration: documentGeneration,
          report: report,
        )
        ? _PhotoIntakeResult.added
        : _PhotoIntakeResult.capacityReached;
  }

  Future<void> _openBarcodeScanner() async {
    if (_isRestoringDraft || _isDocumentInteractionLocked) {
      return;
    }
    setState(() => _isOpeningImageRoute = true);
    try {
      await _imageProcessingQueue.idle;
      if (!mounted) return;
      await Navigator.of(context).push<void>(
        MaterialPageRoute(builder: (_) => const BarcodeScanScreen()),
      );
    } finally {
      if (mounted) setState(() => _isOpeningImageRoute = false);
    }
  }

  Future<void> _openPage(int index) async {
    if (_isDocumentInteractionLocked || index < 0 || index >= _pages.length) {
      return;
    }

    // Acquire this home page's editor lock before opening the preview.
    // This blocks stale, rapid card taps from starting overlapping routes.
    setState(() => _isOpeningImageRoute = true);
    try {
      final page = _pages[index];
      final documentGeneration = _documentGeneration;
      bool requestIsCurrent() =>
          mounted &&
          !_isClearingDraft &&
          documentGeneration == _documentGeneration &&
          index < _pages.length &&
          identical(_pages[index], page);

      final editRequested = await Navigator.of(context).push<bool>(
        MaterialPageRoute(
          builder: (_) => PagePreviewScreen(
            imageBytes: page.processedBytes,
            pageNumber: index + 1,
          ),
        ),
      );
      if (editRequested != true || !requestIsCurrent()) return;
      await _imageProcessingQueue.idle;
      if (!requestIsCurrent()) return;

      late final Size imageSize;
      try {
        imageSize = await widget.sourceImageSizeReader(page.originalBytes);
        validateSourceImageSize(imageSize);
      } on UnsupportedError {
        if (!requestIsCurrent()) return;
        _showUnsupportedImageDimensions();
        return;
      } catch (_) {
        if (requestIsCurrent()) _showMessage('Could not read this photo.');
        return;
      }
      if (!requestIsCurrent()) return;
      if (!canProcessSourceImage(
        currentRetainedBytes: _retainedImageBytes,
        // The source is already part of the retained document total.
        encodedBytes: 0,
        size: imageSize,
      )) {
        _showMessage(
          "This page can't be edited while the document is this large. "
          'Remove some pages and try again.',
        );
        return;
      }

      if (!mounted) return;
      final result = await Navigator.of(context).push<ScannedPage>(
        MaterialPageRoute(
          builder: (_) => _buildEditor(page.originalBytes, page: page),
        ),
      );
      if (result != null && requestIsCurrent()) {
        final replacementPages = List<ScannedPage>.of(_pages)..removeAt(index);
        final retainedWithoutPage = _retainedImageBytesFor(replacementPages);
        replacementPages.insert(index, result);
        // An active draft write may still own the old processed image. Only
        // subtract storage that actually loses its last tracked owner.
        final currentBytes = _retainedImageBytes;
        if (!canReplaceDocumentPage(
          currentBytes: currentBytes,
          currentPages: _pages.length,
          replacedBytes: currentBytes - retainedWithoutPage,
          replacementBytes:
              _retainedImageBytesFor(replacementPages) - retainedWithoutPage,
        )) {
          _showMessage(_documentMemoryLimitMessage);
          return;
        }
        setState(() => _pages[index] = result);
        _queueDraftSave();
      }
    } finally {
      if (mounted) {
        setState(() => _isOpeningImageRoute = false);
      } else {
        _isOpeningImageRoute = false;
      }
    }
  }

  void _removePage(int index) {
    if (_isDocumentInteractionLocked || index < 0 || index >= _pages.length) {
      return;
    }
    _deferredMessage = null;
    _undoPage = _pages[index];
    final undoGeneration = ++_undoGeneration;
    final messenger = ScaffoldMessenger.of(context);
    messenger.clearSnackBars();
    setState(() => _pages.removeAt(index));
    _queueDraftSave();
    final controller = messenger.showSnackBar(
      SnackBar(
        content: const Text('Page deleted.'),
        // Flutter otherwise makes action snackbars persistent by default.
        // Explicitly opt into expiry even though Undo provides an action.
        persist: false,
        duration: const Duration(seconds: 4),
        action: SnackBarAction(
          label: 'Undo',
          onPressed: () {
            if (!mounted ||
                _isDocumentInteractionLocked ||
                undoGeneration != _undoGeneration) {
              return;
            }
            final removed = _undoPage;
            if (removed == null) return;
            if (!canRetainDocument(
              currentBytes: _retainedImageBytes,
              currentPages: _pages.length,
              incomingBytes: 0,
            )) {
              _showDocumentLimit();
              return;
            }
            final restoredIndex = index > _pages.length ? _pages.length : index;
            setState(() {
              _pages.insert(restoredIndex, removed);
              _undoPage = null;
            });
            _queueDraftSave();
          },
        ),
      ),
    );
    unawaited(
      controller.closed.then((_) {
        if (!mounted || undoGeneration != _undoGeneration) return;
        setState(() => _undoPage = null);
        final message = _deferredMessage;
        _deferredMessage = null;
        if (message != null) _showMessage(message);
      }),
    );
  }

  @override
  void dispose() {
    _dragTicker.dispose();
    _hoveredPage.dispose();
    super.dispose();
  }

  int? _pageAt(Offset global) {
    final grid = _gridKey.currentContext?.findRenderObject();
    if (grid is! RenderBox || !grid.attached) return null;
    final result = BoxHitTestResult();
    grid.hitTest(result, position: grid.globalToLocal(global));
    for (final entry in result.path) {
      final target = entry.target;
      if (target is RenderMetaData && target.metaData is int) {
        return target.metaData as int;
      }
    }
    return null;
  }

  void _startPageDrag(int index, ScannedPage page, ScrollPosition position) {
    final pointer = _pressedPointers[index];
    if (_drag != null || pointer == null) return;
    _drag = _PageDrag(pointer, index, page, position);
  }

  void _scrollDuringDrag(Duration elapsed) {
    final drag = _drag!;
    final delta = elapsed - drag.lastTick;
    if (delta == Duration.zero) return;
    drag.lastTick = elapsed;
    final grid = _gridKey.currentContext?.findRenderObject();
    if (grid is! RenderBox || !grid.attached || _isDocumentInteractionLocked) {
      _dragTicker.stop();
      return;
    }
    final local = grid.globalToLocal(drag.offset!);
    final edge = (grid.size.height / 2).clamp(0.0, 64.0);
    final distance = local.dy < edge
        ? local.dy - edge
        : (local.dy - grid.size.height + edge).clamp(0.0, edge);
    final position = drag.position;
    final pixels =
        (position.pixels + distance * 10 * delta.inMicroseconds / 1000000)
            .clamp(position.minScrollExtent, position.maxScrollExtent);
    if (!(Offset.zero & grid.size).contains(local) ||
        pixels == position.pixels) {
      _dragTicker.stop();
      return;
    }
    position.jumpTo(pixels);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && identical(_drag, drag)) {
        _hoveredPage.value = _pageAt(drag.offset!);
      }
    });
  }

  void _finishPageDrag(int index) {
    final drag = _drag;
    if (!mounted || drag == null || drag.index != index) return;
    _dragTicker.stop();
    _drag = null;
    _hoveredPage.value = null;
    final target = drag.dropIndex;
    if (target != null &&
        index < _pages.length &&
        identical(_pages[index], drag.page)) {
      _reorderPage(index, target);
    }
  }

  Widget _trackPageDrag(Widget grid) => Listener(
    onPointerDown: (event) {
      final index = _pageAt(event.position);
      if (index != null) _pressedPointers[index] = event.pointer;
    },
    onPointerMove: (event) {
      final drag = _drag;
      if (drag == null || event.pointer != drag.pointer) return;
      drag.offset = event.position;
      _hoveredPage.value = _pageAt(event.position);
      if (!_dragTicker.isActive) {
        drag.lastTick = Duration.zero;
        _dragTicker.start();
      }
    },
    onPointerUp: (event) {
      _pressedPointers.removeWhere((_, pointer) => pointer == event.pointer);
      final drag = _drag;
      if (drag == null || event.pointer != drag.pointer) return;
      _dragTicker.stop();
      // Scrolling can move a different page under a stationary pointer.
      // Flutter's DragTarget still remembers the last target the pointer entered.
      drag.dropIndex = _pageAt(event.position);
    },
    onPointerCancel: (event) {
      _pressedPointers.removeWhere((_, pointer) => pointer == event.pointer);
      if (event.pointer == _drag?.pointer) _dragTicker.stop();
    },
    child: grid,
  );

  void _reorderPage(int fromIndex, int toIndex) {
    if (_isDocumentInteractionLocked ||
        fromIndex < 0 ||
        fromIndex >= _pages.length ||
        toIndex < 0 ||
        toIndex >= _pages.length ||
        fromIndex == toIndex) {
      return;
    }
    setState(() {
      final page = _pages.removeAt(fromIndex);
      _pages.insert(toIndex, page);
    });
    _queueDraftSave();
    SemanticsService.sendAnnouncement(
      View.of(context),
      'Page moved to position ${toIndex + 1} of ${_pages.length}.',
      Directionality.of(context),
    );
  }

  Future<void> _clearPages() async {
    if (_isClearingDraft || _isGeneratingPdf) return;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Clear all pages?'),
        content: const Text(
          'This removes every page from the current draft. '
          'Drafts are temporary app-cache data, not saved PDFs. '
          'PDFs already shared are not removed.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(dialogContext).pop(true),
            child: const Text('Clear all'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted || _isClearingDraft || _isGeneratingPdf) {
      return;
    }
    await _clearCurrentDraft();
  }

  Future<void> _clearCurrentDraft() async {
    if (_isClearingDraft || _isGeneratingPdf) return;
    _documentGeneration++;
    setState(() => _isClearingDraft = true);

    var cleared = false;
    try {
      cleared = await _queueDraftClear();
    } catch (_) {
      if (mounted) _showMessage('Could not clear the saved draft.');
    }
    if (!mounted) return;

    if (cleared) {
      _undoPage = null;
      _undoGeneration++;
      ScaffoldMessenger.of(context).clearSnackBars();
    }
    setState(() {
      if (cleared) {
        _pages.clear();
        _draftRestoreFailed = false;
        _draftSaveFailed = false;
        _deferredMessage = null;
      }
      _isClearingDraft = false;
    });
  }

  bool get _ocrSupported =>
      widget.searchablePdfEnabled ??
      defaultTargetPlatform == TargetPlatform.android;

  void _updatePdfProgress(int completed, int total) {
    if (mounted) setState(() => _pdfProgress = completed / total);
  }

  Future<Uint8List> _createSearchablePdf(List<ScannedPage> pages) {
    return ocr_service.createSearchablePdf([
      for (final page in pages) page.processedBytes,
    ], onProgress: _updatePdfProgress);
  }

  Future<bool> _confirmImageOnlyFallback() async {
    if (!mounted) return false;
    final fallback = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Searchable export failed'),
        content: const Text(
          'OCR could not create a searchable PDF for this document. '
          'Share an image-only PDF instead?',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(dialogContext).pop(true),
            child: const Text('Share image-only PDF'),
          ),
        ],
      ),
    );
    return fallback ?? false;
  }

  Future<ShareResult> _sharePdfBytes(
    Uint8List pdfBytes, {
    required String fileName,
    required Rect? shareOrigin,
  }) {
    Future<ShareResult> share(XFile file) => _sharePlus.share(
      ShareParams(
        files: [file],
        fileNameOverrides: [fileName],
        subject: fileName,
        sharePositionOrigin: shareOrigin,
        downloadFallbackEnabled: true,
      ),
    );
    if (Platform.isAndroid) {
      return shareAndroidPdf(bytes: pdfBytes, fileName: fileName, share: share);
    }
    return share(
      XFile.fromData(pdfBytes, name: fileName, mimeType: 'application/pdf'),
    );
  }

  Future<Uint8List> _createImageOnlyPdf(List<ScannedPage> pages) {
    return image_pdf.createImageOnlyPdf(
      [for (final page in pages) page.processedBytes],
      onProgress: _updatePdfProgress,
      isCancelled: () => _isCancellingPdf,
    );
  }

  Rect? get _shareOrigin {
    final box =
        _shareButtonKey.currentContext?.findRenderObject() as RenderBox?;
    return box == null ? null : box.localToGlobal(Offset.zero) & box.size;
  }

  Future<void> _cancelPdfGeneration() async {
    if (!_isGeneratingPdf || _isCancellingPdf || _pdfProgress == null) return;
    setState(() => _isCancellingPdf = true);
    // The image-only exporter polls the flag set above between pages; only the
    // native renderer has to be told over the channel.
    if (_pdfExporter != _PdfExporter.searchable) return;
    try {
      await ocr_service.cancelSearchablePdf();
    } catch (error) {
      if (mounted && !ocr_service.isCancellation(error)) {
        _showMessage('Could not cancel PDF generation.');
      }
    }
  }

  Future<({Uint8List bytes, bool searchable})?> _createPdf(
    List<ScannedPage> pages, {
    required bool useOcr,
  }) async {
    if (useOcr) {
      try {
        return (bytes: await _createSearchablePdf(pages), searchable: true);
      } catch (error) {
        if (ocr_service.isCancellation(error)) rethrow;
        if (!mounted) return null;
        setState(() => _pdfProgress = null);
        if (!await _confirmImageOnlyFallback()) return null;
      }
    }

    if (!mounted) return null;
    setState(() {
      // A confirmed fallback starts fresh after an OCR failure.
      _isCancellingPdf = false;
      _pdfExporter = _PdfExporter.imageOnly;
      _pdfProgress = 0;
    });
    return (bytes: await _createImageOnlyPdf(pages), searchable: false);
  }

  Future<void> _generateAndSharePdf() async {
    if (!_canExport) return;
    // Drop Undo before exporting so a deleted page cannot consume untracked
    // headroom or be restored by a callback captured before the export lock.
    _undoGeneration++;
    _undoPage = null;
    _deferredMessage = null;
    ScaffoldMessenger.of(context).clearSnackBars();
    final pages = List<ScannedPage>.of(_pages, growable: false);
    final useOcr = _ocrSupported && _useOcr;
    // Capture the required iPad popover anchor before awaiting worker results.
    final shareOrigin = _shareOrigin;

    setState(() {
      _isGeneratingPdf = true;
      _isSharingPdf = false;
      _isCancellingPdf = false;
      _pdfExporter = useOcr ? _PdfExporter.searchable : _PdfExporter.imageOnly;
      _pdfProgress = 0;
    });

    try {
      // Popping an editor does not interrupt its active worker. Use the same
      // queue so PDF/OCR processing cannot overlap that native allocation.
      final pdf = await _imageProcessingQueue.run(() async {
        if (!mounted) return null;
        if (_isCancellingPdf) {
          throw const image_pdf.ImagePdfCancelledException();
        }
        return _createPdf(pages, useOcr: useOcr);
      });
      if (pdf == null || !mounted || _isCancellingPdf) return;
      setState(() {
        _pdfProgress = null;
        _isSharingPdf = true;
      });
      final prefix = pdf.searchable ? 'FOSScanner_searchable' : 'FOSScanner';
      await _sharePdfBytes(
        pdf.bytes,
        fileName: '${prefix}_${DateTime.now().millisecondsSinceEpoch}.pdf',
        shareOrigin: shareOrigin,
      );
    } catch (error) {
      if (ocr_service.isCancellation(error) ||
          error is image_pdf.ImagePdfCancelledException) {
        if (mounted) _showMessage('PDF generation cancelled.');
      } else {
        if (kDebugMode) {
          debugPrint('PDF generation failed (${error.runtimeType}).');
        }
        if (mounted) _showMessage('Could not generate or share the PDF.');
      }
    } finally {
      if (mounted) {
        setState(() {
          _isGeneratingPdf = false;
          _isSharingPdf = false;
          _isCancellingPdf = false;
          _pdfExporter = null;
          _pdfProgress = null;
        });
      }
    }
  }

  Future<void> _showExportOptions() async {
    if (!_canExport || !_ocrSupported) return;
    await showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (sheetContext) => StatefulBuilder(
        builder: (context, updateSheet) => SafeArea(
          top: false,
          child: SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(
                  'PDF export options',
                  style: Theme.of(context).textTheme.titleLarge,
                ),
                const SizedBox(height: 8),
                SwitchListTile.adaptive(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('Searchable text'),
                  subtitle: const Text(
                    'Recognize text so you can search and select it in the PDF.',
                  ),
                  value: _useOcr,
                  onChanged: (value) {
                    if (!mounted || !_canExport || !sheetContext.mounted) {
                      return;
                    }
                    setState(() => _useOcr = value);
                    updateSheet(() {});
                  },
                ),
                const SizedBox(height: 8),
                const Text(
                  'Text recognition supports Latin-script text and runs '
                  'entirely on your device. Your scans stay private.',
                ),
                const SizedBox(height: 16),
                Align(
                  alignment: AlignmentDirectional.centerEnd,
                  child: FilledButton(
                    onPressed: () => Navigator.of(sheetContext).pop(),
                    child: const Text('Done'),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  String get _exportStatus {
    if (_isClearingDraft) return 'Clearing draft...';
    if (_isCancellingPdf) return 'Cancelling PDF...';
    if (_isSharingPdf) return 'Opening share sheet...';
    if (_pdfProgress == null) return 'Preparing PDF...';
    return 'Generating PDF ${(_pdfProgress! * 100).round()}%';
  }

  Widget _buildExportBar() {
    final busy = _isGeneratingPdf || _isClearingDraft;
    return SafeArea(
      key: const Key('pdf_export_bar'),
      top: false,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 56),
          child: LayoutBuilder(
            builder: (context, constraints) {
              final stackProgress =
                  constraints.maxWidth < 300 ||
                  MediaQuery.textScalerOf(context).scale(14) > 21;
              final progress = Row(
                children: [
                  SizedBox.square(
                    dimension: 24,
                    child: CircularProgressIndicator(
                      value: _isCancellingPdf ? null : _pdfProgress,
                      strokeWidth: 2,
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Semantics(
                      liveRegion: true,
                      child: Text(_exportStatus),
                    ),
                  ),
                ],
              );
              final cancel = _isGeneratingPdf && _pdfProgress != null
                  ? TextButton(
                      onPressed: _isCancellingPdf ? null : _cancelPdfGeneration,
                      child: const Text('Cancel'),
                    )
                  : null;
              if (busy) {
                return stackProgress
                    ? Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [progress, ?cancel],
                      )
                    : Row(
                        children: [
                          Expanded(child: progress),
                          ?cancel,
                        ],
                      );
              }
              final exportButton = FilledButton.icon(
                key: _shareButtonKey,
                style: FilledButton.styleFrom(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 12,
                    vertical: 16,
                  ),
                ),
                onPressed: _canExport ? _generateAndSharePdf : null,
                icon: const Icon(Icons.picture_as_pdf),
                label: Text(
                  'Export PDF (${_pages.length} '
                  '${_pages.length == 1 ? 'page' : 'pages'})',
                  textAlign: TextAlign.center,
                ),
              );
              final options = _ocrSupported
                  ? Semantics(
                      value: _useOcr
                          ? 'Searchable text enabled'
                          : 'Image-only PDF',
                      child: IconButton.filledTonal(
                        constraints: const BoxConstraints(
                          minWidth: 48,
                          minHeight: 48,
                        ),
                        onPressed: _canExport ? _showExportOptions : null,
                        tooltip: 'PDF export options',
                        icon: const Icon(Icons.tune),
                      ),
                    )
                  : null;
              // Keep options beside export even at large text sizes. The label
              // wraps inside its available width instead of creating a new row.
              return Row(
                children: [
                  Expanded(child: exportButton),
                  if (options != null) ...[const SizedBox(width: 8), options],
                ],
              );
            },
          ),
        ),
      ),
    );
  }

  SliverGridDelegate _pageGridDelegate(BuildContext context, double width) {
    final textScale = MediaQuery.textScalerOf(context).scale(14) / 14;
    // Preserve two compact columns on small phones at ordinary text sizes,
    // while allowing a wider card for large accessibility text.
    final minCardWidth =
        (width < 400 ? 128 : 168) + 52 * (textScale - 1).clamp(0.0, 1.0);
    final columns = ((width - 8) / (minCardWidth + 8)).floor().clamp(1, 6);
    final cardWidth = (width - 16 - 8 * (columns - 1)) / columns;
    return SliverGridDelegateWithFixedCrossAxisCount(
      crossAxisCount: columns,
      crossAxisSpacing: 8,
      mainAxisSpacing: 8,
      mainAxisExtent: cardWidth * 1.3 + 28 * textScale,
    );
  }

  @override
  Widget build(BuildContext context) {
    if (_draftRestoreFailed) return _buildDraftRestoreFailure();
    final toolbarCamera = MediaQuery.sizeOf(context).height < 400;
    final capture = _isPickingImages || _isClearingDraft || !_canStartImagePick
        ? null
        : _captureImage;
    final compactActions =
        MediaQuery.sizeOf(context).width -
                MediaQuery.paddingOf(context).horizontal <
            380 ||
        MediaQuery.textScalerOf(context).scale(20) > 28;
    return Scaffold(
      appBar: AppBar(
        title: const Text('FOSScanner'),
        actions: [
          if (_cameraSupported && toolbarCamera)
            IconButton(
              icon: const Icon(Icons.camera_alt),
              tooltip: 'Capture Image',
              onPressed: capture,
            ),
          if (!compactActions &&
              supportsBarcodeCamera(
                platform: defaultTargetPlatform,
                isWeb: kIsWeb,
              ))
            IconButton(
              icon: const Icon(Icons.qr_code_scanner),
              onPressed: _isRestoringDraft || _isDocumentInteractionLocked
                  ? null
                  : _openBarcodeScanner,
              tooltip: 'Scan QR/barcode',
            ),
          Semantics(
            key: const Key('image_intake'),
            hint: _imageIntakeStatus,
            child: IconButton(
              icon: const Icon(Icons.photo_library_outlined),
              onPressed:
                  _isPickingImages || _isClearingDraft || !_canStartImagePick
                  ? null
                  : _importFromGallery,
              tooltip: 'Import from gallery',
            ),
          ),
          if (!compactActions && _pages.isNotEmpty)
            IconButton(
              icon: _isClearingDraft
                  ? const SizedBox.square(
                      dimension: 20,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : const Icon(Icons.clear_all),
              onPressed: _isClearingDraft || _isGeneratingPdf
                  ? null
                  : _clearPages,
              tooltip: 'Clear all',
            ),
          PopupMenuButton<String>(
            tooltip: 'More options',
            onSelected: (action) {
              switch (action) {
                case 'barcode':
                  _openBarcodeScanner();
                case 'clear':
                  _clearPages();
                case 'about':
                  _showAppInfo();
              }
            },
            itemBuilder: (_) => [
              if (compactActions &&
                  supportsBarcodeCamera(
                    platform: defaultTargetPlatform,
                    isWeb: kIsWeb,
                  ))
                PopupMenuItem(
                  value: 'barcode',
                  enabled: !_isRestoringDraft && !_isDocumentInteractionLocked,
                  child: const Text('Scan QR/barcode'),
                ),
              if (compactActions && _pages.isNotEmpty)
                PopupMenuItem(
                  value: 'clear',
                  enabled: !_isClearingDraft && !_isGeneratingPdf,
                  child: const Text('Clear all'),
                ),
              const PopupMenuItem(
                value: 'about',
                child: Text('About FOSScanner'),
              ),
            ],
          ),
        ],
      ),
      body: SafeArea(
        top: false,
        child: LayoutBuilder(
          builder: (context, constraints) => Column(
            children: [
              if (_draftSaveFailed)
                ConstrainedBox(
                  constraints: BoxConstraints(
                    maxHeight: constraints.maxHeight * 0.6,
                  ),
                  child: SingleChildScrollView(
                    child: MaterialBanner(
                      content: Semantics(
                        liveRegion: true,
                        child: Text(
                          'Could not save the latest draft changes. '
                          'Keep the app open and retry. Drafts are temporary '
                          'app-cache data, not saved PDFs.',
                        ),
                      ),
                      actions: [
                        TextButton(
                          onPressed: _isDraftSaveScheduled || _isClearingDraft
                              ? null
                              : _queueDraftSave,
                          child: const Text('Retry saving draft'),
                        ),
                      ],
                    ),
                  ),
                ),
              Expanded(
                child: _pages.isEmpty
                    ? Center(
                        child: SingleChildScrollView(
                          padding: const EdgeInsets.all(32.0),
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            mainAxisAlignment: MainAxisAlignment.center,
                            children: [
                              if (_isRestoringDraft)
                                const CircularProgressIndicator()
                              else
                                Icon(
                                  _cameraSupported
                                      ? Icons.camera_alt
                                      : Icons.photo_library_outlined,
                                  size: 80,
                                  color: Theme.of(
                                    context,
                                  ).colorScheme.onSurfaceVariant,
                                ),
                              const SizedBox(height: 16),
                              Text(
                                _isRestoringDraft
                                    ? 'Restoring draft...'
                                    : 'Ready to Scan',
                                style: const TextStyle(
                                  fontSize: 24,
                                  fontWeight: FontWeight.bold,
                                ),
                              ),
                              const SizedBox(height: 8),
                              Text(
                                _isRestoringDraft
                                    ? 'Your saved pages will appear here.'
                                    : _cameraSupported
                                    ? 'Tap the camera button to add your first document. FOSS & Privacy-first: everything is processed on your device.'
                                    : 'Import from your gallery to add your first document. FOSS & Privacy-first: everything is processed on your device.',
                                textAlign: TextAlign.center,
                                style: TextStyle(
                                  color: Theme.of(
                                    context,
                                  ).colorScheme.onSurfaceVariant,
                                ),
                              ),
                            ],
                          ),
                        ),
                      )
                    : _trackPageDrag(
                        GridView.builder(
                          key: _gridKey,
                          padding: EdgeInsets.fromLTRB(
                            8,
                            8,
                            8,
                            _cameraSupported && !toolbarCamera ? 96 : 8,
                          ),
                          gridDelegate: _pageGridDelegate(
                            context,
                            constraints.maxWidth,
                          ),
                          itemCount: _pages.length,
                          itemBuilder: (context, index) {
                            final page = _pages[index];
                            final card = Card(
                              clipBehavior: Clip.antiAlias,
                              child: InkWell(
                                onTap: _isDocumentInteractionLocked
                                    ? null
                                    : () => _openPage(index),
                                child: Stack(
                                  key: ValueKey('page_preview_$index'),
                                  fit: StackFit.expand,
                                  children: [
                                    Padding(
                                      padding: const EdgeInsets.all(8),
                                      child: Column(
                                        children: [
                                          Expanded(
                                            child: LayoutBuilder(
                                              builder: (context, constraints) {
                                                final edge =
                                                    _thumbnailDecodeEdge(
                                                      context,
                                                      constraints,
                                                    );
                                                return Image(
                                                  image: ResizeImage(
                                                    MemoryImage(
                                                      page.processedBytes,
                                                    ),
                                                    width: edge,
                                                    height: edge,
                                                    policy:
                                                        ResizeImagePolicy.fit,
                                                  ),
                                                  fit: BoxFit.contain,
                                                );
                                              },
                                            ),
                                          ),
                                          const SizedBox(height: 4),
                                          ExcludeSemantics(
                                            child: Text(
                                              'Page ${index + 1}',
                                              maxLines: 1,
                                              overflow: TextOverflow.ellipsis,
                                              style: Theme.of(
                                                context,
                                              ).textTheme.labelLarge,
                                            ),
                                          ),
                                        ],
                                      ),
                                    ),
                                    Positioned(
                                      top: 0,
                                      right: 0,
                                      child: IconButton.filledTonal(
                                        constraints: const BoxConstraints(
                                          minWidth: 48,
                                          minHeight: 48,
                                        ),
                                        icon: const Icon(Icons.delete_outline),
                                        tooltip: 'Delete page ${index + 1}',
                                        onPressed: _isDocumentInteractionLocked
                                            ? null
                                            : () => _removePage(index),
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            );

                            void movePage(int direction) {
                              if (index >= _pages.length ||
                                  !identical(_pages[index], page)) {
                                return;
                              }
                              _reorderPage(index, index + direction);
                            }

                            // Drag-to-reorder remains available alongside equivalent
                            // semantic actions for switch and screen-reader users.
                            final reorderActions =
                                <CustomSemanticsAction, VoidCallback>{
                                  if (!_isDocumentInteractionLocked &&
                                      index > 0)
                                    const CustomSemanticsAction(
                                      label: 'Move earlier',
                                    ): () =>
                                        movePage(-1),
                                  if (!_isDocumentInteractionLocked &&
                                      index < _pages.length - 1)
                                    const CustomSemanticsAction(
                                      label: 'Move later',
                                    ): () =>
                                        movePage(1),
                                };
                            return Semantics(
                              key: ValueKey('page_semantics_$index'),
                              label: 'Page ${index + 1} of ${_pages.length}',
                              sortKey: OrdinalSortKey(index.toDouble()),
                              container: true,
                              customSemanticsActions: reorderActions,
                              child: MetaData(
                                metaData: index,
                                child: DragTarget<int>(
                                  onWillAcceptWithDetails: (details) =>
                                      !_isDocumentInteractionLocked &&
                                      details.data != index,
                                  onAcceptWithDetails: (details) {
                                    if (_drag == null) {
                                      _reorderPage(details.data, index);
                                    }
                                  },
                                  builder:
                                      (context, candidateData, rejectedData) {
                                        return LongPressDraggable<int>(
                                          data: index,
                                          onDragStarted: () => _startPageDrag(
                                            index,
                                            page,
                                            Scrollable.of(context).position,
                                          ),
                                          onDragCompleted: () =>
                                              _finishPageDrag(index),
                                          onDraggableCanceled: (_, _) =>
                                              _finishPageDrag(index),
                                          maxSimultaneousDrags:
                                              _isDocumentInteractionLocked
                                              ? 0
                                              : 1,
                                          feedback: SizedBox(
                                            width: 140,
                                            height: 200,
                                            child: Material(
                                              color: Colors.transparent,
                                              child: Opacity(
                                                opacity: 0.85,
                                                child: card,
                                              ),
                                            ),
                                          ),
                                          childWhenDragging: Opacity(
                                            opacity: 0.3,
                                            child: card,
                                          ),
                                          child: ValueListenableBuilder<int?>(
                                            valueListenable: _hoveredPage,
                                            child: card,
                                            builder: (context, hovered, child) =>
                                                hovered == index &&
                                                    _drag?.index != index
                                                ? Container(
                                                    decoration: BoxDecoration(
                                                      border: Border.all(
                                                        color: Theme.of(
                                                          context,
                                                        ).colorScheme.primary,
                                                        width: 3,
                                                      ),
                                                      borderRadius:
                                                          BorderRadius.circular(
                                                            4,
                                                          ),
                                                    ),
                                                    child: child,
                                                  )
                                                : child!,
                                          ),
                                        );
                                      },
                                ),
                              ),
                            );
                          },
                        ),
                      ),
              ),
            ],
          ),
        ),
      ),
      floatingActionButton: _cameraSupported && !toolbarCamera
          ? FloatingActionButton(
              onPressed: capture,
              tooltip: 'Capture Image',
              child: const Icon(Icons.camera_alt),
            )
          : null,
      bottomNavigationBar: _pages.isEmpty ? null : _buildExportBar(),
    );
  }
}
