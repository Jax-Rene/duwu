import 'package:flutter/services.dart';

/// The system file picker was dismissed before any output was requested.
class ExportCancelled implements Exception {
  const ExportCancelled();
}

/// A successful save requires an explicit destination from the native writer.
/// Keep cancellation separate from both write errors and completed exports.
Future<String> saveNativeFile(
  MethodChannel channel,
  String method,
  Map<String, Object> arguments,
) async {
  try {
    final result = await channel.invokeMethod<String>(method, arguments);
    if (result == null || result.trim().isEmpty) {
      throw const FormatException('无法确认文件是否保存成功');
    }
    return result;
  } on PlatformException catch (error) {
    if (error.code == 'SAVE_CANCELLED') throw const ExportCancelled();
    rethrow;
  }
}
