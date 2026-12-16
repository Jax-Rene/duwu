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
    this.recovered = 0,
    this.retiredDate = '',
    this.retiredReason = '',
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
  final String imageUrl; // asset:..., /uploads/..., or absolute URL / local path
  final double recovered;
  final String retiredDate;
  final String retiredReason;
  final List<ItemExtra> extras;

  double get extrasTotal => extras.fold(0.0, (sum, e) => sum + e.amount);
  double get totalInvested => price + extrasTotal;
  double get netCost => (totalInvested - recovered).clamp(0.0, double.infinity);

  int heldDays([DateTime? reference]) {
    final start = DateTime.tryParse(purchaseDate) ?? DateTime.now();
    final end = (status == ItemStatus.retired && retiredDate.isNotEmpty)
        ? (DateTime.tryParse(retiredDate) ?? reference ?? DateTime.now())
        : (reference ?? DateTime.now());
    final diff = DateTime(end.year, end.month, end.day)
        .difference(DateTime(start.year, start.month, start.day))
        .inDays;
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
    return DateTime(end.year, end.month, end.day)
        .difference(DateTime(now.year, now.month, now.day))
        .inDays;
  }

  bool needsAttention([DateTime? reference]) {
    if (status == ItemStatus.retired) return false;
    if (status == ItemStatus.idle) return true;
    final left = warrantyDaysLeft(reference);
    return left != null && left > 0 && left <= 45;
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
    double? recovered,
    String? retiredDate,
    String? retiredReason,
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
      recovered: recovered ?? this.recovered,
      retiredDate: retiredDate ?? this.retiredDate,
      retiredReason: retiredReason ?? this.retiredReason,
      extras: extras ?? this.extras,
    );
  }

  factory AssetItem.fromJson(Map<String, dynamic> json) {
    final rawExtras = json['extras'] as List<dynamic>? ?? const [];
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
      recovered: (json['recovered'] as num?)?.toDouble() ?? 0,
      retiredDate: json['retiredDate'] as String? ?? '',
      retiredReason: json['retiredReason'] as String? ?? '',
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
        'recovered': recovered,
        'retiredDate': retiredDate,
        'retiredReason': retiredReason,
        'extras': extras.map((e) => e.toJson()).toList(),
      };
}
