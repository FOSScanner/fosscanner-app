import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'transient_message.dart';

/// Android's camera plugins can report the same denial for a temporary and
/// a permanent refusal. Leave the choice to retry or open settings to the user.
class CameraSettingsButton extends StatelessWidget {
  const CameraSettingsButton({super.key});

  static const _channel = MethodChannel('com.fosscanner.app/settings');

  Future<void> _open(BuildContext context) async {
    try {
      if (await _channel.invokeMethod<bool>('openAppSettings') == true) return;
    } on PlatformException {
      // The settings activity can be unavailable on managed devices.
    } on MissingPluginException {
      // The native handler may have detached while the screen was open.
    }
    if (context.mounted) {
      showTransientMessage(context, 'Open FOSScanner in your device settings.');
    }
  }

  @override
  Widget build(BuildContext context) {
    if (kIsWeb || defaultTargetPlatform != TargetPlatform.android) {
      return const SizedBox.shrink();
    }
    return TextButton(
      onPressed: () => _open(context),
      child: const Text('Open settings'),
    );
  }
}
