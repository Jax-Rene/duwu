import 'item.dart';

enum WishStatus {
  waiting('waiting'),
  bought('bought'),
  abandoned('abandoned');

  const WishStatus(this.value);
  final String value;

  static WishStatus fromString(String? v) {
    return WishStatus.values.firstWhere(
      (e) => e.value == v,
      orElse: () => WishStatus.waiting,
    );
  }
}

class WishItem {
  const WishItem({
    required this.id,
    required this.name,
    required this.brand,
    required this.category,
    required this.price,
    required this.createdDate,
    required this.coolDays,
    this.reason = '',
    this.imageUrl = '',
    this.status = WishStatus.waiting,
  });

  final String id;
  final String name;
  final String brand;
  final String category;
  final double price;
  final String createdDate; // YYYY-MM-DD
  final int coolDays;
  final String reason;
  final String imageUrl;
  final WishStatus status;

  int waitedDays([DateTime? reference]) {
    final start = DateTime.tryParse(createdDate) ?? DateTime.now();
    final now = reference ?? DateTime.now();
    final diff = DateTime(now.year, now.month, now.day)
        .difference(DateTime(start.year, start.month, start.day))
        .inDays;
    return diff < 1 ? 1 : diff;
  }

  double progress([DateTime? reference]) =>
      (waitedDays(reference) / (coolDays <= 0 ? 1 : coolDays)).clamp(0.0, 1.0);

  bool isReady([DateTime? reference]) => waitedDays(reference) >= coolDays;

  int remainingCoolDays([DateTime? reference]) {
    final left = coolDays - waitedDays(reference);
    return left < 0 ? 0 : left;
  }

  double get estimatedDailyCost => price / 365.0;

  WishItem copyWith({
    String? id,
    String? name,
    String? brand,
    String? category,
    double? price,
    String? createdDate,
    int? coolDays,
    String? reason,
    String? imageUrl,
    WishStatus? status,
  }) {
    return WishItem(
      id: id ?? this.id,
      name: name ?? this.name,
      brand: brand ?? this.brand,
      category: category ?? this.category,
      price: price ?? this.price,
      createdDate: createdDate ?? this.createdDate,
      coolDays: coolDays ?? this.coolDays,
      reason: reason ?? this.reason,
      imageUrl: imageUrl ?? this.imageUrl,
      status: status ?? this.status,
    );
  }

  factory WishItem.fromJson(Map<String, dynamic> json) {
    return WishItem(
      id: json['id'] as String? ?? '',
      name: json['name'] as String? ?? '',
      brand: json['brand'] as String? ?? '',
      category: json['category'] as String? ?? '数码',
      price: (json['price'] as num?)?.toDouble() ?? 0,
      createdDate: json['createdDate'] as String? ?? '',
      coolDays: (json['coolDays'] as num?)?.toInt() ?? 14,
      reason: json['reason'] as String? ?? '',
      imageUrl: json['imageUrl'] as String? ?? '',
      status: WishStatus.fromString(json['status'] as String?),
    );
  }

  Map<String, dynamic> toJson() => {
        'id': id,
        'name': name,
        'brand': brand,
        'category': category,
        'price': price,
        'createdDate': createdDate,
        'coolDays': coolDays,
        'reason': reason,
        'imageUrl': imageUrl,
        'status': status.value,
      };
}

class DuwuSnapshot {
  const DuwuSnapshot({
    required this.items,
    required this.wishes,
    this.archivedWishes = const [],
    required this.savedAmount,
    required this.resistedCount,
  });

  final List<AssetItem> items;
  final List<WishItem> wishes;
  final List<WishItem> archivedWishes;
  final double savedAmount;
  final int resistedCount;

  factory DuwuSnapshot.fromJson(Map<String, dynamic> json) {
    return DuwuSnapshot(
      items: (json['items'] as List<dynamic>? ?? const [])
          .whereType<Map<String, dynamic>>()
          .map(AssetItem.fromJson)
          .toList(),
      wishes: (json['wishes'] as List<dynamic>? ?? const [])
          .whereType<Map<String, dynamic>>()
          .map(WishItem.fromJson)
          .toList(),
      archivedWishes: (json['archivedWishes'] as List<dynamic>? ?? const [])
          .whereType<Map<String, dynamic>>()
          .map(WishItem.fromJson)
          .toList(),
      savedAmount: (json['savedAmount'] as num?)?.toDouble() ?? 0,
      resistedCount: (json['resistedCount'] as num?)?.toInt() ?? 0,
    );
  }

  Map<String, dynamic> toJson() => {
        'items': items.map((e) => e.toJson()).toList(),
        'wishes': wishes.map((e) => e.toJson()).toList(),
        'archivedWishes': archivedWishes.map((e) => e.toJson()).toList(),
        'savedAmount': savedAmount,
        'resistedCount': resistedCount,
      };
}
