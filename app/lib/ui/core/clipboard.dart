import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../data/services/native_bridge.dart';

bool _isAndroidPlatform() =>
    !kIsWeb && defaultTargetPlatform == TargetPlatform.android;

double _overlayAvoidanceBottomMargin(BuildContext context) {
  final height = MediaQuery.maybeSizeOf(context)?.height ?? 800.0;
  return (height * 0.22).clamp(24.0, 168.0);
}

/// Writes text to the system clipboard and returns whether the platform write
/// succeeded.
///
/// When [sensitive] is true on Android, writes exclusively through the native
/// `com.duwu.app/native` bridge so `ClipDescription.EXTRA_IS_SENSITIVE` is set
/// prior to writing, and never silently falls back to unprotected `Clipboard`.
/// Non-Android platforms continue using Flutter's `Clipboard.setData`.
///
/// Never reads the clipboard, and never surfaces copied content, secrets, or
/// raw platform exceptions.
Future<bool> copyTextToClipboard({
  String? text,
  String Function()? buildText,
  bool sensitive = false,
}) async {
  assert(
    (text != null) != (buildText != null),
    'Provide exactly one of text or buildText.',
  );
  try {
    final payload = text ?? buildText!();
    if (sensitive && _isAndroidPlatform()) {
      await NativeBridgeService.instance.setClipboardText(
        payload,
        sensitive: true,
      );
    } else {
      await Clipboard.setData(ClipboardData(text: payload));
    }
    return true;
  } catch (_) {
    return false;
  }
}

/// Writes text to the system clipboard and shows a Chinese SnackBar only after
/// the platform write settles while [context] is still mounted.
///
/// Uses [copyTextToClipboard] for platform-protected writes without falling
/// back to unprotected `Clipboard` on Android when [sensitive] is true.
Future<bool> copyTextWithFeedback(
  BuildContext context, {
  String? text,
  String Function()? buildText,
  required String successMessage,
  String failureMessage = '未能复制到剪贴板，请重试',
  Duration? successDuration,
  Duration? failureDuration,
  bool sensitive = false,
  bool avoidBottomSystemOverlay = false,
}) async {
  final success = await copyTextToClipboard(
    text: text,
    buildText: buildText,
    sensitive: sensitive,
  );
  if (!context.mounted) return success;
  final duration = success ? successDuration : failureDuration;
  final bottomMargin = avoidBottomSystemOverlay
      ? _overlayAvoidanceBottomMargin(context)
      : null;
  ScaffoldMessenger.maybeOf(context)
    ?..hideCurrentSnackBar()
    ..showSnackBar(
      SnackBar(
        content: Text(success ? successMessage : failureMessage),
        duration: duration ?? const Duration(seconds: 4),
        behavior: avoidBottomSystemOverlay ? SnackBarBehavior.floating : null,
        margin: bottomMargin != null
            ? EdgeInsets.fromLTRB(16, 0, 16, bottomMargin)
            : null,
      ),
    );
  return success;
}
