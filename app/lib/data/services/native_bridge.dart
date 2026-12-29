import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import 'file_export.dart';
import 'media_integrity.dart';

const String kDefaultShareImageErrorMessage = '无法读取分享的图片，请先保存到相册后再从应用内选图';

/// Guards user-facing share errors so raw exceptions, URIs, or file paths never leak.
String sanitizeShareErrorMessage(String raw) {
  final trimmed = raw.trim();
  if (trimmed.isEmpty || trimmed.contains('\n') || trimmed.length > 160) {
    return kDefaultShareImageErrorMessage;
  }
  final lower = trimmed.toLowerCase();
  const forbiddenTokens = <String>[
    'exception',
    'error:',
    'stacktrace',
    'java.',
    'kotlin.',
    'android.',
    'content://',
    'file://',
    '/data/',
    '/storage/',
  ];
  for (final token in forbiddenTokens) {
    if (lower.contains(token)) {
      return kDefaultShareImageErrorMessage;
    }
  }
  return trimmed;
}

/// Prevents duplicate initial-share delivery and stops stale initial shares
/// from overwriting a newer live deep link or share event.
class IncomingShareGate {
  bool _initialConsumed = false;
  bool _receivedLiveShare = false;

  void markLiveShare() {
    _receivedLiveShare = true;
  }

  bool tryConsumeInitialShare() {
    if (_initialConsumed || _receivedLiveShare) return false;
    _initialConsumed = true;
    return true;
  }
}

class IncomingSharePayload {
  const IncomingSharePayload({
    required this.type, // 'text' | 'image' | 'image_error' | 'quick_add' | ...
    this.text = '',
    this.path = '',
  });

  final String type;
  final String text;
  final String path;

  factory IncomingSharePayload.fromMap(Map<dynamic, dynamic> map) {
    return IncomingSharePayload(
      type: map['type'] as String? ?? '',
      text: map['text'] as String? ?? '',
      path: map['path'] as String? ?? '',
    );
  }
}

class WebPageSnapshot {
  const WebPageSnapshot({
    this.finalUrl = '',
    this.title = '',
    this.pageText = '',
    this.imageUrls = const [],
    this.blocked = false,
  });

  final String finalUrl;
  final String title;
  final String pageText;
  final List<String> imageUrls;
  final bool blocked;

  bool get hasAnySignal =>
      blocked ||
      title.isNotEmpty ||
      pageText.isNotEmpty ||
      imageUrls.isNotEmpty;

  Map<String, dynamic> toJson() => {
    if (finalUrl.isNotEmpty) 'finalUrl': finalUrl,
    if (title.isNotEmpty) 'title': title,
    if (pageText.isNotEmpty) 'pageText': pageText,
    if (imageUrls.isNotEmpty) 'imageUrls': imageUrls,
    if (blocked) 'blocked': true,
  };

  factory WebPageSnapshot.fromMap(Map<dynamic, dynamic> map) {
    final rawImgs = map['imageUrls'] as List<dynamic>? ?? const [];
    return WebPageSnapshot(
      finalUrl: map['finalUrl'] as String? ?? '',
      title: map['title'] as String? ?? '',
      pageText: map['pageText'] as String? ?? '',
      imageUrls: rawImgs
          .whereType<String>()
          .map((s) => s.trim())
          .where((s) => s.isNotEmpty)
          .toList(),
      blocked: map['blocked'] as bool? ?? false,
    );
  }
}

class NativeWidgetState {
  const NativeWidgetState({
    this.thumbsDir = '',
    this.theme = 'auto',
    this.privacy = false,
    this.canPin = false,
    this.privacyAuthoritative = false,
    this.available = false,
  });

  final String thumbsDir;
  final String theme;
  final bool privacy;
  final bool canPin;

  /// True only when Android returned an explicit boolean `privacy` value.
  final bool privacyAuthoritative;

  /// True when the native widget bridge returned a valid state map.
  final bool available;

  /// Authoritative privacy value from Android, or `null` when unavailable.
  bool? get knownPrivacy => privacyAuthoritative ? privacy : null;

  factory NativeWidgetState.fromMap(Map<dynamic, dynamic> map) {
    final rawPrivacy = map['privacy'];
    final hasPrivacy = rawPrivacy is bool;
    return NativeWidgetState(
      thumbsDir: map['thumbsDir'] as String? ?? '',
      theme: map['theme'] as String? ?? 'auto',
      privacy: hasPrivacy ? rawPrivacy : false,
      canPin: map['canPin'] as bool? ?? false,
      privacyAuthoritative: hasPrivacy,
      available: true,
    );
  }
}

class ScheduledReminder {
  const ScheduledReminder({
    required this.id,
    required this.title,
    required this.body,
    required this.triggerAtMs,
  });

  final int id;
  final String title;
  final String body;
  final int triggerAtMs;

  Map<String, dynamic> toMap() => {
    'id': id,
    'title': title,
    'body': body,
    'triggerAtMs': triggerAtMs,
  };
}

class NativeBridgeService {
  NativeBridgeService._();

  static final NativeBridgeService instance = NativeBridgeService._();
  static const channelName = 'com.duwu.app/native';
  static const _channel = MethodChannel(channelName);

  final _shareController = StreamController<IncomingSharePayload>.broadcast();
  final _widgetPrivacyController = StreamController<bool>.broadcast();

  Stream<IncomingSharePayload> get onShareReceived => _shareController.stream;
  Stream<bool> get onWidgetPrivacyChanged => _widgetPrivacyController.stream;

  bool get _isAndroid =>
      !kIsWeb && defaultTargetPlatform == TargetPlatform.android;

  /// Whether the current platform supports Android home widget synchronization.
  bool get supportsHomeWidgets => _isAndroid;

  /// Whether the current platform supports Android local notifications.
  bool get supportsLocalNotifications => _isAndroid;

  void init() {
    _channel.setMethodCallHandler(_handleIncomingCall);
  }

  Future<dynamic> _handleIncomingCall(MethodCall call) async {
    if (call.method == 'onShareReceived' && call.arguments is Map) {
      final payload = IncomingSharePayload.fromMap(call.arguments as Map);
      if (payload.type.isNotEmpty) {
        _shareController.add(payload);
      }
    } else if (call.method == 'onWidgetStateChanged' &&
        call.arguments is Map) {
      final rawPrivacy = (call.arguments as Map)['privacy'];
      if (rawPrivacy is bool) {
        _widgetPrivacyController.add(rawPrivacy);
      }
    }
  }

  Future<IncomingSharePayload?> consumeInitialShare() async {
    if (!Platform.isAndroid) return null;
    try {
      final res = await _channel.invokeMethod<dynamic>('getInitialShare');
      if (res is Map) {
        final payload = IncomingSharePayload.fromMap(res);
        if (payload.type.isNotEmpty) return payload;
      }
    } catch (_) {}
    return null;
  }

  Future<bool> requestNotificationPermission() async {
    if (!_isAndroid) return false;
    try {
      final granted = await _channel.invokeMethod<bool>(
        'requestNotificationPermission',
      );
      return granted == true;
    } catch (_) {
      return false;
    }
  }

  Future<void> syncReminders(List<ScheduledReminder> reminders) async {
    if (!Platform.isAndroid) return;
    try {
      await _channel.invokeMethod<void>('syncReminders', {
        'reminders': reminders.map((e) => e.toMap()).toList(),
      });
    } catch (_) {}
  }

  Future<bool> showTestNotification({
    String title = '渡物 · 轻提醒已就绪',
    String body = '保修到期、心愿冷静期满与耗材保养将按时提醒你。',
  }) {
    return showLocalNotification(id: 900001, title: title, body: body);
  }

  Future<bool> showLocalNotification({
    required int id,
    required String title,
    required String body,
  }) async {
    if (!_isAndroid) return false;
    try {
      final delivered = await _channel.invokeMethod<bool>(
        'showNotificationNow',
        {
          'id': id,
          'title': title,
          'body': body,
        },
      );
      return delivered == true;
    } catch (_) {
      return false;
    }
  }

  Future<NativeWidgetState> getWidgetState() async {
    if (!_isAndroid) return const NativeWidgetState();
    try {
      final res = await _channel.invokeMethod<dynamic>('getWidgetState');
      if (res is Map) {
        return NativeWidgetState.fromMap(res);
      }
    } catch (_) {}
    return const NativeWidgetState();
  }

  Future<bool> syncHomeWidgets({
    required String payloadJson,
    required String theme,
    required bool privacy,
    bool syncPrivacy = false,
  }) async {
    if (!_isAndroid) return false;
    try {
      final res = await _channel.invokeMethod<dynamic>('syncHomeWidgets', {
        'payloadJson': payloadJson,
        'theme': theme,
        'privacy': privacy,
        'syncPrivacy': syncPrivacy,
      });
      return res == true;
    } catch (_) {
      return false;
    }
  }

  Future<bool> requestPinWidget(String kind) async {
    if (!Platform.isAndroid) return false;
    try {
      final ok = await _channel.invokeMethod<bool>('requestPinWidget', {
        'kind': kind,
      });
      return ok ?? false;
    } catch (_) {
      return false;
    }
  }

  Future<void> updateHomeWidget({
    required String totalValueText,
    required String dailyCostText,
    required String subtitleText,
    required String wishSummaryText,
  }) async {
    if (!Platform.isAndroid) return;
    try {
      await _channel.invokeMethod<void>('updateHomeWidget');
    } catch (_) {}
  }

  Future<WebPageSnapshot?> fetchWebPageSnapshot(
    String url, {
    int timeoutMs = 8500,
  }) async {
    if (!Platform.isAndroid) return null;
    if (!url.startsWith('http://') && !url.startsWith('https://')) return null;
    try {
      final res = await _channel
          .invokeMethod<dynamic>('fetchWebPageSnapshot', {
            'url': url,
            'timeoutMs': timeoutMs,
          })
          .timeout(Duration(milliseconds: timeoutMs + 2000));
      if (res is Map) {
        final snap = WebPageSnapshot.fromMap(res);
        if (snap.hasAnySignal) return snap;
      }
    } catch (_) {}
    return null;
  }

  Future<String> saveFileToDownloads({
    required Uint8List bytes,
    required String fileName,
    required String mimeType,
  }) async {
    if (!_isAndroid) {
      throw UnsupportedError('仅支持 Android 端导出下载');
    }
    return saveNativeFile(_channel, 'saveFileToDownloads', {
      'bytes': bytes,
      'fileName': fileName,
      'mimeType': mimeType,
    });
  }

  /// Writes [text] to the Android system clipboard via the native bridge.
  ///
  /// When [sensitive] is true, Android sets `ClipDescription.EXTRA_IS_SENSITIVE`
  /// before writing so system clipboard overlays hide the plaintext preview.
  /// Never reads the clipboard or falls back to an unprotected channel.
  Future<void> setClipboardText(String text, {bool sensitive = true}) async {
    if (kIsWeb || defaultTargetPlatform != TargetPlatform.android) {
      throw UnsupportedError('仅支持 Android 端受保护剪贴板写入');
    }
    final written = await _channel.invokeMethod<bool>('setClipboardText', {
      'text': text,
      'sensitive': sensitive,
    });
    if (written != true) throw StateError('剪贴板写入未确认');
  }

  /// Normalizes an app-private image to a temporary JPEG on Android.
  Future<String?> normalizeImageForUpload(
    String path, {
    int maxEdge = kUploadImageMaxEdge,
    int maxBytes = kMaxServerUploadImageBytes,
  }) async {
    if (!Platform.isAndroid || path.trim().isEmpty) return null;
    try {
      final out = await _channel
          .invokeMethod<String>('normalizeImageForUpload', {
            'path': path.trim(),
            'maxEdge': maxEdge,
            'maxBytes': maxBytes,
          })
          .timeout(const Duration(seconds: 30));
      final normalized = out?.trim() ?? '';
      return normalized.isEmpty ? null : normalized;
    } on MissingPluginException {
      return null;
    } on TimeoutException {
      throw const UploadImageException('图片格式转换超时，请缩小图片后重试');
    } on PlatformException catch (e) {
      final msg = e.message?.trim() ?? '';
      throw UploadImageException(
        msg.isNotEmpty ? msg : '图片格式转换失败，请另存为 JPEG、PNG 或 WebP 后重试',
      );
    }
  }
}
