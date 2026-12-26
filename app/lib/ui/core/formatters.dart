String formatMoney(double value, {int? decimals, bool privacy = false}) {
  if (privacy) return '¥ ••••';
  final safe = value.isFinite ? value : 0.0;
  final places = (decimals ?? 2).clamp(0, 20);
  final fixed = safe.abs().toStringAsFixed(places);
  final parts = fixed.split('.');
  final intPart = parts[0];
  final buf = StringBuffer();
  for (var i = 0; i < intPart.length; i++) {
    final rev = intPart.length - i;
    buf.write(intPart[i]);
    if (rev > 1 && rev % 3 == 1) buf.write(',');
  }
  final showDec = parts.length > 1 && (decimals != null || parts[1] != '00');
  final decPart = showDec ? '.${parts[1]}' : '';
  final neg = safe < 0 && (double.tryParse(fixed) ?? 0) != 0;
  return '${neg ? '-' : ''}¥$buf$decPart';
}

/// Formats a positive finite price for form prefill without dropping cents.
String formatPriceInput(double value) {
  if (!value.isFinite || value <= 0) return '';
  final fixed = value.toStringAsFixed(2);
  if (fixed == '0.00') return '';
  return fixed.endsWith('.00') ? fixed.substring(0, fixed.length - 3) : fixed;
}

String formatTodayIso([DateTime? now]) {
  final d = now ?? DateTime.now();
  final y = d.year.toString().padLeft(4, '0');
  final m = d.month.toString().padLeft(2, '0');
  final day = d.day.toString().padLeft(2, '0');
  return '$y-$m-$day';
}

const kCategories = ['全部', '数码', '摄影', '家居', '穿戴', '生活', '出行'];
const kItemCategories = ['数码', '摄影', '家居', '穿戴', '生活', '出行'];

const kSampleAssets = [
  ('asset:assets/samples/laptop_360.jpg', '电脑'),
  ('asset:assets/samples/camera_360.jpg', '相机'),
  ('asset:assets/samples/coffee_360.jpg', '家电'),
  ('asset:assets/samples/watch_360.jpg', '手表'),
  ('asset:assets/samples/earbuds_360.jpg', '耳机'),
  ('asset:assets/samples/chair_360.jpg', '家居'),
  ('asset:assets/samples/keyboard_360.jpg', '外设'),
  ('asset:assets/samples/luggage_360.jpg', '箱包'),
];
