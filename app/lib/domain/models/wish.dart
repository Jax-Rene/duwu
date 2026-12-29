import 'item.dart';

final _reWishFirstUrl = RegExp(r'https?://[^\s\u4e00-\u9fff「」【】<>"]+');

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

enum WishPriceSource {
  initial('initial', '首次记录'),
  direct('direct', '链接直抓'),
  webview('webview', '页面抓价'),
  ai('ai', 'AI 参考价'),
  manual('manual', '手动记价');

  const WishPriceSource(this.value, this.label);
  final String value;
  final String label;

  static WishPriceSource fromString(String? v) {
    return WishPriceSource.values.firstWhere(
      (e) => e.value == v,
      orElse: () => WishPriceSource.manual,
    );
  }
}

class WishPricePoint {
  const WishPricePoint({
    required this.id,
    required this.wishId,
    required this.price,
    this.source = WishPriceSource.manual,
    this.note = '',
    required this.recordedAt,
  });

  final String id;
  final String wishId;
  final double price;
  final WishPriceSource source;
  final String note;
  final String recordedAt; // RFC3339 or ISO-8601 UTC timestamp

  String get shortDateLabel {
    final dt = DateTime.tryParse(recordedAt)?.toLocal();
    if (dt == null) {
      return recordedAt.length >= 10
          ? recordedAt.substring(5, 10)
          : recordedAt;
    }
    final m = dt.month.toString().padLeft(2, '0');
    final d = dt.day.toString().padLeft(2, '0');
    return '$m-$d';
  }

  WishPricePoint copyWith({
    String? id,
    String? wishId,
    double? price,
    WishPriceSource? source,
    String? note,
    String? recordedAt,
  }) {
    return WishPricePoint(
      id: id ?? this.id,
      wishId: wishId ?? this.wishId,
      price: price ?? this.price,
      source: source ?? this.source,
      note: note ?? this.note,
      recordedAt: recordedAt ?? this.recordedAt,
    );
  }

  factory WishPricePoint.fromJson(Map<String, dynamic> json) {
    return WishPricePoint(
      id: json['id'] as String? ?? '',
      wishId: json['wishId'] as String? ?? '',
      price: (json['price'] as num?)?.toDouble() ?? 0,
      source: WishPriceSource.fromString(json['source'] as String?),
      note: json['note'] as String? ?? '',
      recordedAt: json['recordedAt'] as String? ?? '',
    );
  }

  Map<String, dynamic> toJson() => {
    'id': id,
    'wishId': wishId,
    'price': price,
    'source': source.value,
    if (note.isNotEmpty) 'note': note,
    'recordedAt': recordedAt,
  };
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
    this.targetPrice = 0,
    this.sourceUrl = '',
    this.monitorEnabled = false,
    this.monitorIntervalHours = 24,
    this.lastCheckedAt = '',
    this.lastCheckStatus = '',
    this.lastCheckMessage = '',
    this.priceHistory = const [],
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
  final double targetPrice;
  final String sourceUrl;
  final bool monitorEnabled;
  final int monitorIntervalHours;
  final String lastCheckedAt;
  final String lastCheckStatus; // "" | "ok" | "ai_fallback" | "blocked" | "error"
  final String lastCheckMessage;
  final List<WishPricePoint> priceHistory;

  int waitedDays([DateTime? reference]) {
    final now = reference ?? DateTime.now();
    final start = DateTime.tryParse(createdDate) ?? now;
    final diff = calendarDayDiff(start, now);
    return diff < 1 ? 1 : diff;
  }

  double progress([DateTime? reference]) =>
      (waitedDays(reference) / (coolDays <= 0 ? 1 : coolDays)).clamp(0.0, 1.0);

  bool isReady([DateTime? reference]) => waitedDays(reference) >= coolDays;

  int remainingCoolDays([DateTime? reference]) {
    final left = coolDays - waitedDays(reference);
    return left < 0 ? 0 : left;
  }

  double get currentPrice =>
      priceHistory.isNotEmpty ? priceHistory.last.price : price;

  double get initialPrice =>
      priceHistory.isNotEmpty ? priceHistory.first.price : price;

  double get lowestPrice {
    if (priceHistory.isEmpty) return price;
    var minVal = priceHistory.first.price;
    for (final pt in priceHistory) {
      if (pt.price < minVal) minVal = pt.price;
    }
    return minVal;
  }

  double get highestPrice {
    if (priceHistory.isEmpty) return price;
    var maxVal = priceHistory.first.price;
    for (final pt in priceHistory) {
      if (pt.price > maxVal) maxVal = pt.price;
    }
    return maxVal;
  }

  double get priceDelta => currentPrice - initialPrice;

  double get priceDeltaPercent =>
      initialPrice > 0 ? (priceDelta / initialPrice) * 100 : 0;

  bool get hasTargetPrice => targetPrice > 0;

  bool get isTargetReached =>
      hasTargetPrice && currentPrice > 0 && currentPrice <= targetPrice;

  bool isDualReady([DateTime? reference]) =>
      isReady(reference) && isTargetReached;

  String get effectiveSourceUrl {
    final direct = sourceUrl.trim();
    if (direct.isNotEmpty) return direct;
    final m = _reWishFirstUrl.firstMatch(reason);
    if (m == null) return '';
    return m.group(0)?.replaceAll(RegExp(r'[.,;!?)\]}]+$'), '') ?? '';
  }

  double get estimatedDailyCost => currentPrice / 365.0;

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
    double? targetPrice,
    String? sourceUrl,
    bool? monitorEnabled,
    int? monitorIntervalHours,
    String? lastCheckedAt,
    String? lastCheckStatus,
    String? lastCheckMessage,
    List<WishPricePoint>? priceHistory,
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
      targetPrice: targetPrice ?? this.targetPrice,
      sourceUrl: sourceUrl ?? this.sourceUrl,
      monitorEnabled: monitorEnabled ?? this.monitorEnabled,
      monitorIntervalHours: monitorIntervalHours ?? this.monitorIntervalHours,
      lastCheckedAt: lastCheckedAt ?? this.lastCheckedAt,
      lastCheckStatus: lastCheckStatus ?? this.lastCheckStatus,
      lastCheckMessage: lastCheckMessage ?? this.lastCheckMessage,
      priceHistory: priceHistory ?? this.priceHistory,
    );
  }

  factory WishItem.fromJson(Map<String, dynamic> json) {
    final rawHistory = json['priceHistory'] as List<dynamic>? ?? const [];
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
      targetPrice: (json['targetPrice'] as num?)?.toDouble() ?? 0,
      sourceUrl: json['sourceUrl'] as String? ?? '',
      monitorEnabled: json['monitorEnabled'] as bool? ?? false,
      monitorIntervalHours: (json['monitorIntervalHours'] as num?)?.toInt() ?? 24,
      lastCheckedAt: json['lastCheckedAt'] as String? ?? '',
      lastCheckStatus: json['lastCheckStatus'] as String? ?? '',
      lastCheckMessage: json['lastCheckMessage'] as String? ?? '',
      priceHistory: rawHistory
          .whereType<Map<String, dynamic>>()
          .map(WishPricePoint.fromJson)
          .toList(),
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
    if (targetPrice > 0) 'targetPrice': targetPrice,
    if (sourceUrl.isNotEmpty) 'sourceUrl': sourceUrl,
    if (monitorEnabled) 'monitorEnabled': monitorEnabled,
    'monitorIntervalHours': monitorIntervalHours,
    if (lastCheckedAt.isNotEmpty) 'lastCheckedAt': lastCheckedAt,
    if (lastCheckStatus.isNotEmpty) 'lastCheckStatus': lastCheckStatus,
    if (lastCheckMessage.isNotEmpty) 'lastCheckMessage': lastCheckMessage,
    if (priceHistory.isNotEmpty)
      'priceHistory': priceHistory.map((e) => e.toJson()).toList(),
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
