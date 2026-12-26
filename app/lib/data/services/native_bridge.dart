import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';

class IncomingSharePayload {
  const IncomingSharePayload({
    required this.type, // 'text' | 'image' | 'quick_add'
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
  });

  final String thumbsDir;
  final String theme;
  final bool privacy;
  final bool canPin;

  factory NativeWidgetState.fromMap(Map<dynamic, dynamic> map) {
    return NativeWidgetState(
      thumbsDir: map['thumbsDir'] as String? ?? '',
      theme: map['theme'] as String? ?? 'auto',
      privacy: map['privacy'] as bool? ?? false,
      canPin: map['canPin'] as bool? ?? false,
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
  static const _channel = MethodChannel('com.duwu.app/native');

  final _shareController = StreamController<IncomingSharePayload>.broadcast();
  bool _initialized = false;

  Stream<IncomingSharePayload> get onShareReceived => _shareController.stream;

  void init() {
    if (_initialized) return;
    _initialized = true;
    _channel.setMethodCallHandler((call) async {
      if (call.method == 'onShareReceived' && call.arguments is Map) {
        final payload = IncomingSharePayload.fromMap(call.arguments as Map);
        if (payload.type.isNotEmpty) {
          _shareController.add(payload);
        }
      }
    });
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
    if (!Platform.isAndroid) return true;
    try {
      final granted =
          await _channel.invokeMethod<bool>('requestNotificationPermission');
      return granted ?? true;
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

  Future<void> showTestNotification({
    String title = '渡物 · 轻提醒已就绪',
    String body = '保修到期、心愿冷静期满与耗材保养将按时提醒你。',
  }) async {
    if (!Platform.isAndroid) return;
    try {
      await _channel.invokeMethod<void>('showNotificationNow', {
        'id': 900001,
        'title': title,
        'body': body,
      });
    } catch (_) {}
  }

  Future<NativeWidgetState> getWidgetState() async {
    if (!Platform.isAndroid) return const NativeWidgetState();
    try {
      final res = await _channel.invokeMethod<dynamic>('getWidgetState');
      if (res is Map) {
        return NativeWidgetState.fromMap(res);
      }
    } catch (_) {}
    return const NativeWidgetState();
  }

  Future<void> syncHomeWidgets({
    required String payloadJson,
    required String theme,
    required bool privacy,
    bool syncPrivacy = false,
  }) async {
    if (!Platform.isAndroid) return;
    try {
      await _channel.invokeMethod<void>('syncHomeWidgets', {
        'payloadJson': payloadJson,
        'theme': theme,
        'privacy': privacy,
        'syncPrivacy': syncPrivacy,
      });
    } catch (_) {}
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
    if (!Platform.isAndroid) {
      throw UnsupportedError('仅支持 Android 端导出下载');
    }
    final loc = await _channel.invokeMethod<String>('saveFileToDownloads', {
      'bytes': bytes,
      'fileName': fileName,
      'mimeType': mimeType,
    });
    return loc ?? '下载/$fileName';
  }
}
