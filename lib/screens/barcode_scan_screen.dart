import 'package:camera/camera.dart' show CameraException;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart' show Clipboard, ClipboardData;
import 'package:flutter_zxing/flutter_zxing.dart';
import 'package:url_launcher/url_launcher.dart';

import '../widgets/transient_message.dart';
import '../widgets/camera_settings_button.dart';

class BarcodeScanResult {
  const BarcodeScanResult({required this.isValid, required this.text});

  final bool isValid;
  final String? text;
}

typedef BarcodeScanViewBuilder =
    Widget Function(
      BuildContext context,
      ValueChanged<BarcodeScanResult> onScan,
    );
typedef BarcodeClipboardWriter = Future<void> Function(String text);
typedef BarcodeUriLauncher = Future<bool> Function(Uri uri);

Widget _defaultScanView(
  BuildContext context,
  ValueChanged<BarcodeScanResult> onScan, {
  required int attempt,
  required ValueChanged<Exception?> onCameraCreated,
  required VoidCallback onGalleryMiss,
}) => ReaderWidget(
  key: ValueKey(attempt),
  onControllerCreated: (_, error) => onCameraCreated(error),
  onScan: (code) =>
      onScan(BarcodeScanResult(isValid: code.isValid, text: code.text)),
  onScanFailure: (code) {
    if (code.source == CodeSource.localImageFile) onGalleryMiss();
  },
  galleryIcon: const Tooltip(
    message: 'Scan an image',
    child: Icon(Icons.photo_library),
  ),
  toggleCameraIcon: const Tooltip(
    message: 'Switch camera',
    child: Icon(Icons.switch_camera),
  ),
  flashOnIcon: const Tooltip(
    message: 'Turn off flashlight',
    child: Icon(Icons.flash_on),
  ),
  flashOffIcon: const Tooltip(
    message: 'Turn on flashlight',
    child: Icon(Icons.flash_off),
  ),
  showGallery: true,
  // cropPercent must stay 0 here: ReaderWidget's crop-indicator square only
  // lines up with the region it actually decodes when the widget is truly
  // full-screen. See khoren93/flutter_zxing#196.
  cropPercent: 0,
  // At cropPercent 0 the built-in overlay suggests tapping is required. The
  // aiming guide below is cosmetic; decoding always uses the whole frame.
  showScannerOverlay: false,
  // Common 1D formats need a more exhaustive per-frame decode attempt.
  tryHarder: true,
);

Future<void> _writeClipboard(String text) =>
    Clipboard.setData(ClipboardData(text: text));

Future<bool> _launchBarcodeUri(Uri uri) =>
    launchUrl(uri, mode: LaunchMode.externalApplication);

/// A live QR/barcode scanning mode, separate from the document-scan flow.
class BarcodeScanScreen extends StatefulWidget {
  const BarcodeScanScreen({
    super.key,
    this.scanViewBuilder,
    this.clipboardWriter = _writeClipboard,
    this.uriLauncher = _launchBarcodeUri,
  });

  final BarcodeScanViewBuilder? scanViewBuilder;
  final BarcodeClipboardWriter clipboardWriter;
  final BarcodeUriLauncher uriLauncher;

  @override
  State<BarcodeScanScreen> createState() => _BarcodeScanScreenState();
}

class _BarcodeScanScreenState extends State<BarcodeScanScreen> {
  String? _latchedResult;
  String? _cameraError;
  bool _cameraDenied = false;
  int _cameraAttempt = 0;

  void _handleCameraCreated(Exception? error, int attempt) {
    if (!mounted || attempt != _cameraAttempt || error == null) return;
    final message = switch (error) {
      CameraException(code: 'CameraAccessDenied') ||
      CameraException(
        code: 'CameraAccessDeniedWithoutPrompt',
      ) => 'Allow camera access in your device settings, then retry.',
      CameraException(code: 'CameraAccessRestricted') =>
        'Camera access is restricted on this device. Check your device settings.',
      _ => 'Could not start the camera. Check camera access and retry.',
    };
    setState(() {
      _cameraError = message;
      _cameraDenied =
          error is CameraException &&
          (error.code == 'CameraAccessDenied' ||
              error.code == 'CameraAccessDeniedWithoutPrompt');
    });
  }

  void _retryCamera() {
    setState(() {
      _cameraError = null;
      _cameraAttempt++;
    });
  }

  Widget _buildCameraError(String message) => SafeArea(
    child: Center(
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Icon(Icons.no_photography_outlined, size: 48),
            const SizedBox(height: 16),
            Text(
              'Camera unavailable',
              style: Theme.of(context).textTheme.titleLarge,
            ),
            const SizedBox(height: 8),
            Semantics(
              liveRegion: true,
              child: Text(message, textAlign: TextAlign.center),
            ),
            const SizedBox(height: 16),
            if (_cameraDenied) const CameraSettingsButton(),
            FilledButton.icon(
              onPressed: _retryCamera,
              icon: const Icon(Icons.refresh),
              label: const Text('Retry'),
            ),
          ],
        ),
      ),
    ),
  );

  Uri? get _resultUri {
    final result = _latchedResult;
    if (result == null) return null;
    final uri = Uri.tryParse(result);
    if (uri == null ||
        !(uri.scheme == 'http' || uri.scheme == 'https') ||
        !uri.hasAuthority ||
        uri.host.isEmpty) {
      return null;
    }
    return uri;
  }

  void _handleScan(BarcodeScanResult scan) {
    if (!mounted || _latchedResult != null) return;
    final text = scan.text;
    if (!scan.isValid || text == null || text.isEmpty) return;
    setState(() => _latchedResult = text);
  }

  void _dismissResult() {
    setState(() => _latchedResult = null);
  }

  Future<void> _copyResult() async {
    final result = _latchedResult;
    if (result == null) return;
    try {
      await widget.clipboardWriter(result);
      if (mounted) showTransientMessage(context, 'Copied to clipboard');
    } catch (_) {
      if (mounted) {
        showTransientMessage(context, 'Could not copy to clipboard.');
      }
    }
  }

  Future<void> _openResult() async {
    final uri = _resultUri;
    if (uri == null) return;
    try {
      final launched = await widget.uriLauncher(uri);
      if (!launched && mounted) {
        showTransientMessage(context, 'Could not open the link.');
      }
    } catch (_) {
      if (mounted) showTransientMessage(context, 'Could not open the link.');
    }
  }

  Widget _buildResultReview(String result) {
    final uri = _resultUri;
    return ColoredBox(
      color: Theme.of(context).colorScheme.surface,
      child: SafeArea(
        top: false,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Expanded(
              child: SingleChildScrollView(
                key: const Key('barcode_result_scroll_view'),
                padding: const EdgeInsets.all(16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    if (uri != null) ...[
                      Text(
                        'Destination host',
                        style: Theme.of(context).textTheme.titleSmall,
                      ),
                      SelectableText(
                        uri.host,
                        key: const Key('barcode_destination_host'),
                        textDirection: TextDirection.ltr,
                        style: Theme.of(context).textTheme.titleLarge,
                      ),
                      const SizedBox(height: 8),
                      const Text('Opening this link leaves FOSScanner.'),
                      const SizedBox(height: 24),
                      Text(
                        'Full URL',
                        style: Theme.of(context).textTheme.titleSmall,
                      ),
                      const SizedBox(height: 8),
                    ],
                    Semantics(
                      key: const Key('barcode_result_semantics'),
                      container: true,
                      liveRegion: true,
                      child: SelectableText(
                        result,
                        key: const Key('barcode_result_text'),
                        textDirection: uri == null ? null : TextDirection.ltr,
                        style: Theme.of(context).textTheme.bodyLarge,
                      ),
                    ),
                  ],
                ),
              ),
            ),
            Padding(
              padding: const EdgeInsets.all(16),
              child: OverflowBar(
                alignment: MainAxisAlignment.end,
                overflowAlignment: OverflowBarAlignment.end,
                spacing: 12,
                overflowSpacing: 8,
                children: [
                  Semantics(
                    container: true,
                    button: true,
                    label: 'Copy scanned result',
                    onTap: _copyResult,
                    child: ExcludeSemantics(
                      child: OutlinedButton.icon(
                        onPressed: _copyResult,
                        icon: const Icon(Icons.copy),
                        label: const Text('Copy'),
                      ),
                    ),
                  ),
                  if (uri != null)
                    Semantics(
                      container: true,
                      button: true,
                      label: 'Open scanned link',
                      onTap: _openResult,
                      child: ExcludeSemantics(
                        child: FilledButton.icon(
                          onPressed: _openResult,
                          icon: const Icon(Icons.open_in_new),
                          label: const Text('Open'),
                        ),
                      ),
                    ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final result = _latchedResult;
    final cameraError = _cameraError;
    final cameraAttempt = _cameraAttempt;
    return Scaffold(
      appBar: AppBar(
        title: Text(result == null ? 'Scan QR / Barcode' : 'Scanned result'),
        actions: [
          if (result != null)
            IconButton(
              onPressed: _dismissResult,
              icon: const Icon(Icons.qr_code_scanner),
              tooltip: 'Scan another',
            ),
        ],
      ),
      body: Stack(
        fit: StackFit.expand,
        children: [
          if (cameraError == null)
            Offstage(
              // Keep the camera state, but hide its controls and semantics
              // while the user inspects the latched result.
              offstage: result != null,
              child:
                  widget.scanViewBuilder?.call(context, _handleScan) ??
                  _defaultScanView(
                    context,
                    _handleScan,
                    attempt: cameraAttempt,
                    onGalleryMiss: () {
                      if (!mounted ||
                          cameraAttempt != _cameraAttempt ||
                          _latchedResult != null) {
                        return;
                      }
                      ScaffoldMessenger.of(context)
                        ..clearSnackBars()
                        ..showSnackBar(
                          const SnackBar(
                            behavior: SnackBarBehavior.floating,
                            margin: EdgeInsets.fromLTRB(16, 0, 16, 88),
                            content: Text('No code found in this image.'),
                          ),
                        );
                    },
                    onCameraCreated: (error) =>
                        _handleCameraCreated(error, cameraAttempt),
                  ),
            ),
          if (result == null && cameraError == null)
            IgnorePointer(
              child: Center(
                child: Container(
                  width: MediaQuery.sizeOf(context).shortestSide * 0.6,
                  height: MediaQuery.sizeOf(context).shortestSide * 0.6,
                  decoration: BoxDecoration(
                    border: Border.all(
                      color: Theme.of(context).colorScheme.primary,
                      width: 3,
                    ),
                    borderRadius: BorderRadius.circular(16),
                  ),
                ),
              ),
            ),
          if (result != null)
            Positioned.fill(child: _buildResultReview(result)),
          if (cameraError != null && result == null)
            Positioned.fill(child: _buildCameraError(cameraError)),
        ],
      ),
    );
  }
}
