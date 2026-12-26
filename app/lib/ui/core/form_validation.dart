import 'dart:io';

import '../../data/services/server_bind_policy.dart';

final DateTime kPurchaseDateMin = DateTime(1995, 1, 1);

/// Strips time-of-day components to produce a local calendar date.
DateTime dateOnly(DateTime value) =>
    DateTime(value.year, value.month, value.day);

/// Result of parsing a non-negative monetary input.
class PriceValidationResult {
  const PriceValidationResult({this.value, this.error});
  final double? value;
  final String? error;
  bool get isValid => error == null && value != null;
}

/// Validates a non-negative finite price; blank and zero mean free.
PriceValidationResult parseItemPriceInput(String raw) {
  final trimmed = raw.trim();
  if (trimmed.isEmpty) return const PriceValidationResult(value: 0);
  if (trimmed.startsWith('-')) {
    return const PriceValidationResult(error: '价格不能为负数');
  }
  final parsed = double.tryParse(trimmed);
  if (parsed == null || !parsed.isFinite || parsed.isNaN || parsed < 0) {
    return const PriceValidationResult(error: '请输入有效的非负金额（留空或 0 表示免费）');
  }
  return PriceValidationResult(value: parsed == 0 ? 0.0 : parsed);
}

/// Result of validating a manual YYYY-MM-DD purchase date string.
class DateValidationResult {
  const DateValidationResult({this.value, this.error});
  final String? value;
  final String? error;
  bool get isValid => error == null && value != null;
}

final _isoDateRe = RegExp(r'^(\d{4})-(\d{2})-(\d{2})$');

/// Strictly validates a manual YYYY-MM-DD date within [kPurchaseDateMin, today].
DateValidationResult parsePurchaseDateInput(String raw, {DateTime? now}) {
  final trimmed = raw.trim();
  final m = _isoDateRe.firstMatch(trimmed);
  if (m == null) {
    return const DateValidationResult(error: '请输入有效日期（YYYY-MM-DD）');
  }
  final y = int.parse(m.group(1)!),
      mo = int.parse(m.group(2)!),
      d = int.parse(m.group(3)!);
  final dt = DateTime(y, mo, d);
  if (dt.year != y || dt.month != mo || dt.day != d) {
    return const DateValidationResult(error: '请输入有效日期（YYYY-MM-DD）');
  }
  if (dt.isAfter(dateOnly(now ?? DateTime.now()))) {
    return const DateValidationResult(error: '购入日期不能晚于今天');
  }
  if (dt.isBefore(kPurchaseDateMin)) {
    return const DateValidationResult(error: '购入日期不能早于 1995-01-01');
  }
  return DateValidationResult(value: trimmed);
}

/// Converts persistence or sync errors into concise Chinese without raw paths.
String formatItemSaveError(
  Object error, {
  String fallback = '保存失败，草稿已保留，请检查存储空间或网络后重试',
}) {
  if (error is FileSystemException) {
    final msg = error.message.trim();
    final hasChinese = RegExp(r'[\u4e00-\u9fff]').hasMatch(msg);
    final looksRaw =
        (error.path != null && error.path!.isNotEmpty) ||
        error.osError != null ||
        msg.contains('/') ||
        msg.contains(r'\') ||
        msg.contains('Exception') ||
        msg.contains('OS Error');
    return (hasChinese && !looksRaw) ? msg : '未能保存到本机，请检查设备剩余空间后重试';
  }
  final formatted = formatUserFriendlyError(error, fallback: fallback).trim();
  return formatted.isEmpty ? fallback : formatted;
}

/// Detect missing configuration without displaying server errors or URLs.
bool isMissingAiKeyError(Object error) {
  if (error is ApiHttpException) {
    return error.statusCode == 412 ||
        error.responseBody.contains('GEMINI_API_KEY');
  }
  return error.toString().contains('GEMINI_API_KEY');
}
