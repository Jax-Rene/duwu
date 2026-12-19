import 'package:flutter/services.dart';

class NativeShareService {
  static const _channel = MethodChannel('com.duwu.app/share');

  Future<String> saveImageToGallery(Uint8List bytes, String fileName) async {
    final location = await _channel.invokeMethod<String>(
      'saveImageToGallery',
      {
        'bytes': bytes,
        'fileName': fileName,
      },
    );
    return location ?? '相册/Duwu/$fileName';
  }

  Future<void> shareImage(
    Uint8List bytes, {
    required String fileName,
    String title = '分享渡物长图',
  }) async {
    await _channel.invokeMethod<bool>(
      'shareImage',
      {
        'bytes': bytes,
        'fileName': fileName,
        'title': title,
      },
    );
  }
}
