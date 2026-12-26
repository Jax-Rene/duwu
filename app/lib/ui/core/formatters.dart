/// Rounds a non-negative finite double to [places] decimal digits using
/// ROUND_HALF_UP on its shortest decimal representation, returning the scaled
/// integer digit string (or '0').
String _roundShortestDecimalHalfUp(double absValue, int places) {
  if (absValue == 0) return '0';
  final raw = absValue.toString();
  var expIdx = raw.indexOf('e');
  if (expIdx < 0) expIdx = raw.indexOf('E');
  final mantissa = expIdx >= 0 ? raw.substring(0, expIdx) : raw;
  var exp = expIdx >= 0 ? int.parse(raw.substring(expIdx + 1)) : 0;

  final dotIdx = mantissa.indexOf('.');
  final String rawDigits;
  if (dotIdx >= 0) {
    exp -= mantissa.length - dotIdx - 1;
    rawDigits = mantissa.substring(0, dotIdx) + mantissa.substring(dotIdx + 1);
  } else {
    rawDigits = mantissa;
  }

  var start = 0;
  while (start < rawDigits.length && rawDigits.codeUnitAt(start) == 0x30) {
    start++;
  }
  if (start == rawDigits.length) return '0';
  final digits = start == 0 ? rawDigits : rawDigits.substring(start);

  final shift = exp + places;
  if (shift >= 0) return '$digits${'0' * shift}';

  final keep = digits.length + shift;
  if (keep < 0) return '0';
  final prefix = digits.substring(0, keep);
  if (digits.codeUnitAt(keep) < 0x35) {
    return prefix.isEmpty ? '0' : prefix;
  }
  return _incrementDigits(prefix);
}

String _incrementDigits(String digits) {
  final units = digits.codeUnits.toList();
  for (var i = units.length - 1; i >= 0; i--) {
    if (units[i] < 0x39) {
      units[i]++;
      return String.fromCharCodes(units);
    }
    units[i] = 0x30;
  }
  return '1${String.fromCharCodes(units)}';
}

String formatMoney(double value, {int? decimals, bool privacy = false}) {
  if (privacy) return '¥ ••••';
  final safe = value.isFinite ? value : 0.0;
  final places = (decimals ?? 2).clamp(0, 20);
  final scaled = _roundShortestDecimalHalfUp(safe.abs(), places);
  final String intPart;
  final String fracPart;
  if (places == 0) {
    intPart = scaled;
    fracPart = '';
  } else {
    final padded = scaled.padLeft(places + 1, '0');
    final splitAt = padded.length - places;
    intPart = padded.substring(0, splitAt);
    fracPart = padded.substring(splitAt);
  }
  final buf = StringBuffer();
  for (var i = 0; i < intPart.length; i++) {
    final rev = intPart.length - i;
    buf.write(intPart[i]);
    if (rev > 1 && rev % 3 == 1) buf.write(',');
  }
  final showDec = places > 0 && (decimals != null || fracPart != '00');
  final decPart = showDec ? '.$fracPart' : '';
  final neg = safe < 0 && scaled != '0';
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
