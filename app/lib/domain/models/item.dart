/// Returns the signed calendar-day difference (`to - from`) by projecting each
/// local Y/M/D date onto UTC midnight without converting the instant to UTC.
int calendarDayDiff(DateTime from, DateTime to) {
  final fromDay = DateTime.utc(from.year, from.month, from.day);
  final toDay = DateTime.utc(to.year, to.month, to.day);
  return toDay.difference(fromDay).inDays;
}

/// Shifts [date] by [days] calendar days on the UTC calendar grid so DST
/// transitions never shift the resulting Y/M/D date.
DateTime addCalendarDays(DateTime date, int days) =>
    DateTime.utc(date.year, date.month, date.day + days);

enum ItemStatus {
  active('active'),
  idle('idle'),
  retired('retired');

  const ItemStatus(this.value);
  final String value;

  static ItemStatus fromString(String? v) {
    return ItemStatus.values.firstWhere(
      (e) => e.value == v,
      orElse: () => ItemStatus.active,
    );
  }
}

class ItemExtra {
  const ItemExtra({
    required this.id,
    required this.itemId,
    required this.name,
    required this.amount,
    required this.date,
  });

  final String id;
  final String itemId;
  final String name;
  final double amount;
  final String date; // YYYY-MM-DD

  ItemExtra copyWith({
    String? id,
    String? itemId,
    String? name,
    double? amount,
    String? date,
  }) {
    return ItemExtra(
      id: id ?? this.id,
      itemId: itemId ?? this.itemId,
      name: name ?? this.name,
      amount: amount ?? this.amount,
      date: date ?? this.date,
    );
  }

  factory ItemExtra.fromJson(Map<String, dynamic> json) {
    return ItemExtra(
      id: json['id'] as String? ?? '',
      itemId: json['itemId'] as String? ?? '',
      name: json['name'] as String? ?? '',
      amount: (json['amount'] as num?)?.toDouble() ?? 0,
      date: json['date'] as String? ?? '',
    );
  }

  Map<String, dynamic> toJson() => {
    'id': id,
    'itemId': itemId,
    'name': name,
    'amount': amount,
    'date': date,
  };
}

/// Core zero-maintenance daily-depreciation personal asset model.
class AssetItem {
  const AssetItem({
    required this.id,
    required this.name,
    required this.brand,
    required this.category,
    required this.price,
    required this.purchaseDate,
    required this.status,
    required this.room,
    required this.container,
    this.warrantyEnd = '',
    this.serialNumber = '',
    this.channel = '',
    this.note = '',
    this.imageUrl = '',
    this.receiptUrls = const [],
    this.maintenanceDays = 0,
    this.lastMaintainedDate = '',
    this.recovered = 0,
    this.retiredDate = '',
    this.retiredReason = '',
    this.hidden = false,
    this.extras = const [],
  });

  final String id;
  final String name;
  final String brand;
  final String category;
  final double price;
  final String purchaseDate; // YYYY-MM-DD
  final ItemStatus status;
  final String room;
  final String container;
  final String warrantyEnd;
  final String serialNumber;
  final String channel;
  final String note;
  final String
  imageUrl; // asset:..., /uploads/..., or absolute URL / local path
  final List<String> receiptUrls; // invoice / warranty card / SN photos
  final int maintenanceDays; // optional periodic maintenance/consumable cycle
  final String lastMaintainedDate; // YYYY-MM-DD
  final double recovered;
  final String retiredDate;
  final String retiredReason;
  final bool hidden;
  final List<ItemExtra> extras;

  double get extrasTotal => extras.fold(0.0, (sum, e) => sum + e.amount);
  double get totalInvested => price + extrasTotal;
  double get netCost => (totalInvested - recovered).clamp(0.0, double.infinity);

  int heldDays([DateTime? reference]) {
    final now = reference ?? DateTime.now();
    final start = DateTime.tryParse(purchaseDate) ?? now;
    final end = (status == ItemStatus.retired && retiredDate.isNotEmpty)
        ? (DateTime.tryParse(retiredDate) ?? now)
        : now;
    final diff = calendarDayDiff(start, end);
    return diff < 1 ? 1 : diff;
  }

  double dailyCost([DateTime? reference]) => netCost / heldDays(reference);

  /// Returns remaining warranty days, `null` if no warranty recorded,
  /// or `99999` for lifetime warranty (`2099-*`).
  int? warrantyDaysLeft([DateTime? reference]) {
    if (warrantyEnd.isEmpty) return null;
    if (warrantyEnd.startsWith('2099')) return 99999;
    final end = DateTime.tryParse(warrantyEnd);
    if (end == null) return null;
    final now = reference ?? DateTime.now();
    return calendarDayDiff(now, end);
  }

  /// Returns days remaining until next scheduled maintenance/consumable swap,
  /// or `null` if maintenance cycle is disabled (`maintenanceDays <= 0`).
  int? maintenanceDaysLeft([DateTime? reference]) {
    if (maintenanceDays <= 0 || status == ItemStatus.retired) return null;
    final baseStr = lastMaintainedDate.isNotEmpty
        ? lastMaintainedDate
        : purchaseDate;
    final base = DateTime.tryParse(baseStr);
    if (base == null) return null;
    final nextDue = addCalendarDays(base, maintenanceDays);
    final now = reference ?? DateTime.now();
    return calendarDayDiff(now, nextDue);
  }

  bool isMaintenanceDue([DateTime? reference]) {
    final left = maintenanceDaysLeft(reference);
    return left != null && left <= 7;
  }

  bool needsAttention([DateTime? reference]) {
    if (status == ItemStatus.retired) return false;
    if (status == ItemStatus.idle) return true;
    final left = warrantyDaysLeft(reference);
    if (left != null && left >= 0 && left <= 45) return true;
    return isMaintenanceDue(reference);
  }

  AssetItem copyWith({
    String? id,
    String? name,
    String? brand,
    String? category,
    double? price,
    String? purchaseDate,
    ItemStatus? status,
    String? room,
    String? container,
    String? warrantyEnd,
    String? serialNumber,
    String? channel,
    String? note,
    String? imageUrl,
    List<String>? receiptUrls,
    int? maintenanceDays,
    String? lastMaintainedDate,
    double? recovered,
    String? retiredDate,
    String? retiredReason,
    bool? hidden,
    List<ItemExtra>? extras,
  }) {
    return AssetItem(
      id: id ?? this.id,
      name: name ?? this.name,
      brand: brand ?? this.brand,
      category: category ?? this.category,
      price: price ?? this.price,
      purchaseDate: purchaseDate ?? this.purchaseDate,
      status: status ?? this.status,
      room: room ?? this.room,
      container: container ?? this.container,
      warrantyEnd: warrantyEnd ?? this.warrantyEnd,
      serialNumber: serialNumber ?? this.serialNumber,
      channel: channel ?? this.channel,
      note: note ?? this.note,
      imageUrl: imageUrl ?? this.imageUrl,
      receiptUrls: receiptUrls ?? this.receiptUrls,
      maintenanceDays: maintenanceDays ?? this.maintenanceDays,
      lastMaintainedDate: lastMaintainedDate ?? this.lastMaintainedDate,
      recovered: recovered ?? this.recovered,
      retiredDate: retiredDate ?? this.retiredDate,
      retiredReason: retiredReason ?? this.retiredReason,
      hidden: hidden ?? this.hidden,
      extras: extras ?? this.extras,
    );
  }

  factory AssetItem.fromJson(Map<String, dynamic> json) {
    final rawExtras = json['extras'] as List<dynamic>? ?? const [];
    final rawReceipts = json['receiptUrls'] as List<dynamic>? ?? const [];
    return AssetItem(
      id: json['id'] as String? ?? '',
      name: json['name'] as String? ?? '',
      brand: json['brand'] as String? ?? '',
      category: json['category'] as String? ?? '数码',
      price: (json['price'] as num?)?.toDouble() ?? 0,
      purchaseDate: json['purchaseDate'] as String? ?? '',
      status: ItemStatus.fromString(json['status'] as String?),
      room: json['room'] as String? ?? '未分类',
      container: json['container'] as String? ?? '',
      warrantyEnd: json['warrantyEnd'] as String? ?? '',
      serialNumber: json['serialNumber'] as String? ?? '',
      channel: json['channel'] as String? ?? '',
      note: json['note'] as String? ?? '',
      imageUrl: json['imageUrl'] as String? ?? '',
      receiptUrls: rawReceipts
          .whereType<String>()
          .map((e) => e.trim())
          .where((e) => e.isNotEmpty)
          .toList(),
      maintenanceDays: (json['maintenanceDays'] as num?)?.toInt() ?? 0,
      lastMaintainedDate: json['lastMaintainedDate'] as String? ?? '',
      recovered: (json['recovered'] as num?)?.toDouble() ?? 0,
      retiredDate: json['retiredDate'] as String? ?? '',
      retiredReason: json['retiredReason'] as String? ?? '',
      hidden: json['hidden'] as bool? ?? false,
      extras: rawExtras
          .whereType<Map<String, dynamic>>()
          .map(ItemExtra.fromJson)
          .toList(),
    );
  }

  Map<String, dynamic> toJson() => {
    'id': id,
    'name': name,
    'brand': brand,
    'category': category,
    'price': price,
    'purchaseDate': purchaseDate,
    'status': status.value,
    'room': room,
    'container': container,
    'warrantyEnd': warrantyEnd,
    'serialNumber': serialNumber,
    'channel': channel,
    'note': note,
    'imageUrl': imageUrl,
    'receiptUrls': receiptUrls,
    'maintenanceDays': maintenanceDays,
    'lastMaintainedDate': lastMaintainedDate,
    'recovered': recovered,
    'retiredDate': retiredDate,
    'retiredReason': retiredReason,
    'hidden': hidden,
    'extras': extras.map((e) => e.toJson()).toList(),
  };
}
