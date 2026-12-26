import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:http/http.dart' as http;

import '../../domain/models/item.dart';
import '../../domain/models/wish.dart';

class ServerConfig {
  const ServerConfig({
    this.baseUrl = '',
    this.apiToken = '',
  });

  final String baseUrl;
  final String apiToken;

  bool get isConfigured =>
      baseUrl.trim().isNotEmpty && apiToken.trim().isNotEmpty;

  String get normalizedBaseUrl {
    final trimmed = baseUrl.trim();
    return trimmed.endsWith('/') ? trimmed.substring(0, trimmed.length - 1) : trimmed;
  }
}

class AiConfigStatus {
  const AiConfigStatus({
    this.configured = false,
    this.maskedKey = '',
    this.visionModel = 'gemini-4-hydrogen',
    this.imageModel = 'gemini-nano-banana-3',
  });

  final bool configured;
  final String maskedKey;
  final String visionModel;
  final String imageModel;

  factory AiConfigStatus.fromJson(Map<String, dynamic> json) {
    return AiConfigStatus(
      configured: json['configured'] as bool? ?? false,
      maskedKey: json['maskedKey'] as String? ?? '',
      visionModel: json['visionModel'] as String? ?? 'gemini-4-hydrogen',
      imageModel: json['imageModel'] as String? ?? 'gemini-nano-banana-3',
    );
  }
}

class AiRecognizeResult {
  const AiRecognizeResult({
    required this.name,
    required this.brand,
    required this.category,
    required this.estimatedPrice,
    this.purchaseDate = '',
    this.channel = '',
    required this.room,
    required this.container,
    required this.note,
    required this.stickerUrl,
    required this.originalUrl,
    this.imageModelUsed = '',
    this.warning = '',
  });

  final String name;
  final String brand;
  final String category;
  final double estimatedPrice;
  final String purchaseDate;
  final String channel;
  final String room;
  final String container;
  final String note;
  final String stickerUrl;
  final String originalUrl;
  final String imageModelUsed;
  final String warning;

  factory AiRecognizeResult.fromJson(Map<String, dynamic> json) {
    final item = json['item'] as Map<String, dynamic>? ?? const {};
    return AiRecognizeResult(
      name: item['name'] as String? ?? '',
      brand: item['brand'] as String? ?? '',
      category: item['category'] as String? ?? '生活',
      estimatedPrice: (item['estimatedPrice'] as num?)?.toDouble() ?? 0,
      purchaseDate: item['purchaseDate'] as String? ?? '',
      channel: item['channel'] as String? ?? '',
      room: item['room'] as String? ?? '书房',
      container: item['container'] as String? ?? '桌面',
      note: item['note'] as String? ?? '',
      stickerUrl: json['stickerUrl'] as String? ?? '',
      originalUrl: json['originalUrl'] as String? ?? '',
      imageModelUsed: json['imageModelUsed'] as String? ?? '',
      warning: json['warning'] as String? ?? '',
    );
  }
}

class ParsedOrderItem {
  const ParsedOrderItem({
    required this.name,
    required this.brand,
    required this.category,
    required this.price,
    required this.purchaseDate,
    required this.platform,
    required this.orderStatus,
    required this.isConsumable,
    required this.room,
    required this.container,
    required this.note,
  });

  final String name;
  final String brand;
  final String category;
  final double price;
  final String purchaseDate;
  final String platform;
  final String orderStatus; // completed | cancelled
  final bool isConsumable;
  final String room;
  final String container;
  final String note;

  bool get isCancelled => orderStatus == 'cancelled';

  ParsedOrderItem copyWith({
    String? name,
    String? brand,
    String? category,
    double? price,
    String? purchaseDate,
    String? platform,
    String? orderStatus,
    bool? isConsumable,
    String? room,
    String? container,
    String? note,
  }) {
    return ParsedOrderItem(
      name: name ?? this.name,
      brand: brand ?? this.brand,
      category: category ?? this.category,
      price: price ?? this.price,
      purchaseDate: purchaseDate ?? this.purchaseDate,
      platform: platform ?? this.platform,
      orderStatus: orderStatus ?? this.orderStatus,
      isConsumable: isConsumable ?? this.isConsumable,
      room: room ?? this.room,
      container: container ?? this.container,
      note: note ?? this.note,
    );
  }

  factory ParsedOrderItem.fromJson(Map<String, dynamic> json) {
    return ParsedOrderItem(
      name: json['name'] as String? ?? '',
      brand: json['brand'] as String? ?? '自选',
      category: json['category'] as String? ?? '生活',
      price: (json['price'] as num?)?.toDouble() ?? 0,
      purchaseDate: json['purchaseDate'] as String? ?? '',
      platform: json['platform'] as String? ?? '其他',
      orderStatus: json['orderStatus'] as String? ?? 'completed',
      isConsumable: json['isConsumable'] as bool? ?? false,
      room: json['room'] as String? ?? '书房',
      container: json['container'] as String? ?? '待整理',
      note: json['note'] as String? ?? '',
    );
  }
}

class ParseOrdersResponse {
  const ParseOrdersResponse({
    required this.orders,
    required this.platform,
    this.visionModel = '',
  });

  final List<ParsedOrderItem> orders;
  final String platform;
  final String visionModel;

  factory ParseOrdersResponse.fromJson(Map<String, dynamic> json) {
    final raw = json['orders'] as List<dynamic>? ?? const [];
    return ParseOrdersResponse(
      orders: raw
          .map((e) => ParsedOrderItem.fromJson(e as Map<String, dynamic>))
          .where((o) => o.name.trim().isNotEmpty)
          .toList(),
      platform: json['platform'] as String? ?? '其他',
      visionModel: json['visionModel'] as String? ?? '',
    );
  }
}

class ParsedLinkItem {
  const ParsedLinkItem({
    required this.name,
    required this.brand,
    required this.category,
    required this.price,
    required this.platform,
    required this.reason,
    required this.sourceUrl,
    this.room = '书房',
    this.container = '',
    this.imageUrl = '',
    this.stickerUrl = '',
    this.contentFetched = false,
    this.imageFetched = false,
    this.warning = '',
  });

  final String name;
  final String brand;
  final String category;
  final double price;
  final String platform;
  final String reason;
  final String sourceUrl;
  final String room;
  final String container;
  final String imageUrl;
  final String stickerUrl;
  final bool contentFetched;
  final bool imageFetched;
  final String warning;

  factory ParsedLinkItem.fromJson(Map<String, dynamic> json) {
    final room = (json['room'] as String? ?? '').trim();
    return ParsedLinkItem(
      name: json['name'] as String? ?? '',
      brand: json['brand'] as String? ?? '自选',
      category: json['category'] as String? ?? '数码',
      price: (json['price'] as num?)?.toDouble() ?? 0,
      platform: json['platform'] as String? ?? '其他',
      reason: json['reason'] as String? ?? '',
      sourceUrl: json['sourceUrl'] as String? ?? '',
      room: room.isEmpty ? '书房' : room,
      container: json['container'] as String? ?? '',
      imageUrl: json['imageUrl'] as String? ?? '',
      stickerUrl: json['stickerUrl'] as String? ?? '',
      contentFetched: json['contentFetched'] as bool? ?? false,
      imageFetched: json['imageFetched'] as bool? ?? false,
      warning: json['warning'] as String? ?? '',
    );
  }
}

class ResaleCopyResult {
  const ResaleCopyResult({
    required this.title,
    required this.body,
    required this.highlights,
    required this.suggestedMin,
    required this.suggestedMax,
    required this.suggestedReason,
    this.visionModel = '',
  });

  final String title;
  final String body;
  final List<String> highlights;
  final double suggestedMin;
  final double suggestedMax;
  final String suggestedReason;
  final String visionModel;

  factory ResaleCopyResult.fromJson(Map<String, dynamic> json) {
    final rawHl = json['highlights'] as List<dynamic>? ?? const [];
    return ResaleCopyResult(
      title: json['title'] as String? ?? '',
      body: json['body'] as String? ?? '',
      highlights: rawHl.whereType<String>().toList(),
      suggestedMin: (json['suggestedMin'] as num?)?.toDouble() ?? 0,
      suggestedMax: (json['suggestedMax'] as num?)?.toDouble() ?? 0,
      suggestedReason: json['suggestedReason'] as String? ?? '',
      visionModel: json['visionModel'] as String? ?? '',
    );
  }
}

class CleanupUploadsResult {
  const CleanupUploadsResult({
    required this.deletedCount,
    required this.freedBytes,
    required this.remainingCount,
  });

  final int deletedCount;
  final int freedBytes;
  final int remainingCount;

  factory CleanupUploadsResult.fromJson(Map<String, dynamic> json) {
    return CleanupUploadsResult(
      deletedCount: (json['deletedCount'] as num?)?.toInt() ?? 0,
      freedBytes: (json['freedBytes'] as num?)?.toInt() ?? 0,
      remainingCount: (json['remainingCount'] as num?)?.toInt() ?? 0,
    );
  }
}

class ApiClient {
  ApiClient({http.Client? client}) : _client = client ?? http.Client();

  final http.Client _client;
  static const _timeout = Duration(seconds: 8);

  Map<String, String> _headers(ServerConfig cfg, {bool jsonBody = true}) {
    return {
      if (jsonBody) 'Content-Type': 'application/json; charset=utf-8',
      if (cfg.apiToken.trim().isNotEmpty) 'Authorization': 'Bearer ${cfg.apiToken.trim()}',
    };
  }

  Future<bool> checkHealth(ServerConfig cfg) async {
    if (!cfg.isConfigured) return false;
    final res = await _client
        .get(Uri.parse('${cfg.normalizedBaseUrl}/healthz'))
        .timeout(_timeout);
    return res.statusCode == 200;
  }

  Future<DuwuSnapshot> fetchSnapshot(ServerConfig cfg) async {
    final res = await _client
        .get(
          Uri.parse('${cfg.normalizedBaseUrl}/api/v1/snapshot'),
          headers: _headers(cfg, jsonBody: false),
        )
        .timeout(_timeout);
    _ensureOk(res);
    return DuwuSnapshot.fromJson(jsonDecode(res.body) as Map<String, dynamic>);
  }

  Future<AssetItem> upsertItem(ServerConfig cfg, AssetItem item) async {
    final res = await _client
        .put(
          Uri.parse('${cfg.normalizedBaseUrl}/api/v1/items/${item.id}'),
          headers: _headers(cfg),
          body: jsonEncode(item.toJson()),
        )
        .timeout(_timeout);
    _ensureOk(res);
    return AssetItem.fromJson(jsonDecode(res.body) as Map<String, dynamic>);
  }

  Future<AssetItem> addExtra(ServerConfig cfg, String itemId, ItemExtra extra) async {
    final res = await _client
        .post(
          Uri.parse('${cfg.normalizedBaseUrl}/api/v1/items/$itemId/extras'),
          headers: _headers(cfg),
          body: jsonEncode(extra.toJson()),
        )
        .timeout(_timeout);
    _ensureOk(res);
    return AssetItem.fromJson(jsonDecode(res.body) as Map<String, dynamic>);
  }

  Future<AssetItem> updateExtra(ServerConfig cfg, String itemId, ItemExtra extra) async {
    final res = await _client
        .put(
          Uri.parse('${cfg.normalizedBaseUrl}/api/v1/items/$itemId/extras/${extra.id}'),
          headers: _headers(cfg),
          body: jsonEncode(extra.toJson()),
        )
        .timeout(_timeout);
    _ensureOk(res);
    return AssetItem.fromJson(jsonDecode(res.body) as Map<String, dynamic>);
  }

  Future<AssetItem> deleteExtra(ServerConfig cfg, String itemId, String extraId) async {
    final res = await _client
        .delete(
          Uri.parse('${cfg.normalizedBaseUrl}/api/v1/items/$itemId/extras/$extraId'),
          headers: _headers(cfg, jsonBody: false),
        )
        .timeout(_timeout);
    _ensureOk(res);
    return AssetItem.fromJson(jsonDecode(res.body) as Map<String, dynamic>);
  }

  Future<void> renameSpace(
    ServerConfig cfg, {
    required String oldRoom,
    required String newRoom,
    String oldContainer = '',
    String newContainer = '',
  }) async {
    final res = await _client
        .post(
          Uri.parse('${cfg.normalizedBaseUrl}/api/v1/spaces/rename'),
          headers: _headers(cfg),
          body: jsonEncode({
            'oldRoom': oldRoom,
            'newRoom': newRoom,
            'oldContainer': oldContainer,
            'newContainer': newContainer,
          }),
        )
        .timeout(_timeout);
    _ensureOk(res);
  }

  Future<void> moveItems(
    ServerConfig cfg, {
    required List<String> itemIds,
    required String room,
    required String container,
  }) async {
    final res = await _client
        .post(
          Uri.parse('${cfg.normalizedBaseUrl}/api/v1/spaces/move'),
          headers: _headers(cfg),
          body: jsonEncode({
            'itemIds': itemIds,
            'room': room,
            'container': container,
          }),
        )
        .timeout(_timeout);
    _ensureOk(res);
  }

  Future<AssetItem> retireItem(
    ServerConfig cfg,
    String itemId, {
    required double recovered,
    required String reason,
    required String retiredDate,
  }) async {
    final res = await _client
        .post(
          Uri.parse('${cfg.normalizedBaseUrl}/api/v1/items/$itemId/retire'),
          headers: _headers(cfg),
          body: jsonEncode({
            'recovered': recovered,
            'reason': reason,
            'retiredDate': retiredDate,
          }),
        )
        .timeout(_timeout);
    _ensureOk(res);
    return AssetItem.fromJson(jsonDecode(res.body) as Map<String, dynamic>);
  }

  Future<void> deleteItem(ServerConfig cfg, String itemId) async {
    final res = await _client
        .delete(
          Uri.parse('${cfg.normalizedBaseUrl}/api/v1/items/$itemId'),
          headers: _headers(cfg, jsonBody: false),
        )
        .timeout(_timeout);
    if (res.statusCode != 204 && res.statusCode != 404) {
      _ensureOk(res);
    }
  }

  Future<WishItem> upsertWish(ServerConfig cfg, WishItem wish) async {
    final res = await _client
        .put(
          Uri.parse('${cfg.normalizedBaseUrl}/api/v1/wishes/${wish.id}'),
          headers: _headers(cfg),
          body: jsonEncode(wish.toJson()),
        )
        .timeout(_timeout);
    _ensureOk(res);
    return WishItem.fromJson(jsonDecode(res.body) as Map<String, dynamic>);
  }

  Future<void> updateWishStatus(ServerConfig cfg, String wishId, WishStatus status) async {
    final res = await _client
        .patch(
          Uri.parse('${cfg.normalizedBaseUrl}/api/v1/wishes/$wishId/status'),
          headers: _headers(cfg),
          body: jsonEncode({'status': status.value}),
        )
        .timeout(_timeout);
    if (res.statusCode != 204 && res.statusCode != 404) {
      _ensureOk(res);
    }
  }

  Future<void> deleteWish(ServerConfig cfg, String wishId) async {
    final res = await _client
        .delete(
          Uri.parse('${cfg.normalizedBaseUrl}/api/v1/wishes/$wishId'),
          headers: _headers(cfg, jsonBody: false),
        )
        .timeout(_timeout);
    if (res.statusCode != 204 && res.statusCode != 404) {
      _ensureOk(res);
    }
  }

  Future<String> uploadImage(ServerConfig cfg, File file) async {
    final req = http.MultipartRequest(
      'POST',
      Uri.parse('${cfg.normalizedBaseUrl}/api/v1/uploads'),
    );
    if (cfg.apiToken.trim().isNotEmpty) {
      req.headers['Authorization'] = 'Bearer ${cfg.apiToken.trim()}';
    }
    req.files.add(await http.MultipartFile.fromPath('file', file.path));
    final streamed = await req.send().timeout(const Duration(seconds: 20));
    final res = await http.Response.fromStream(streamed);
    _ensureOk(res);
    final body = jsonDecode(res.body) as Map<String, dynamic>;
    return body['url'] as String? ?? '';
  }

  Future<AiConfigStatus> getAiConfig(ServerConfig cfg) async {
    final res = await _client
        .get(
          Uri.parse('${cfg.normalizedBaseUrl}/api/v1/ai/config'),
          headers: _headers(cfg, jsonBody: false),
        )
        .timeout(_timeout);
    _ensureOk(res);
    return AiConfigStatus.fromJson(jsonDecode(res.body) as Map<String, dynamic>);
  }

  Future<AiConfigStatus> saveAiConfig(
    ServerConfig cfg, {
    String? apiKey,
    String? imageModel,
    String? visionModel,
  }) async {
    final res = await _client
        .put(
          Uri.parse('${cfg.normalizedBaseUrl}/api/v1/ai/config'),
          headers: _headers(cfg),
          body: jsonEncode({
            if (apiKey != null && apiKey.trim().isNotEmpty) 'apiKey': apiKey.trim(),
            if (imageModel != null && imageModel.trim().isNotEmpty)
              'imageModel': imageModel.trim(),
            if (visionModel != null && visionModel.trim().isNotEmpty)
              'visionModel': visionModel.trim(),
          }),
        )
        .timeout(_timeout);
    _ensureOk(res);
    return AiConfigStatus.fromJson(jsonDecode(res.body) as Map<String, dynamic>);
  }

  Future<AiRecognizeResult> recognizePhoto(ServerConfig cfg, File file) async {
    final req = http.MultipartRequest(
      'POST',
      Uri.parse('${cfg.normalizedBaseUrl}/api/v1/ai/recognize'),
    );
    if (cfg.apiToken.trim().isNotEmpty) {
      req.headers['Authorization'] = 'Bearer ${cfg.apiToken.trim()}';
    }
    req.files.add(await http.MultipartFile.fromPath('file', file.path));
    final streamed = await req.send().timeout(const Duration(seconds: 95));
    final res = await http.Response.fromStream(streamed);
    _ensureOk(res);
    return AiRecognizeResult.fromJson(jsonDecode(res.body) as Map<String, dynamic>);
  }

  Future<String> generateSticker(
    ServerConfig cfg, {
    required String name,
    String brand = '',
    String category = '',
  }) async {
    final res = await _client
        .post(
          Uri.parse('${cfg.normalizedBaseUrl}/api/v1/ai/sticker'),
          headers: _headers(cfg),
          body: jsonEncode({
            'name': name,
            'brand': brand,
            'category': category,
          }),
        )
        .timeout(const Duration(seconds: 95));
    _ensureOk(res);
    final body = jsonDecode(res.body) as Map<String, dynamic>;
    return body['stickerUrl'] as String? ?? '';
  }

  Future<ParseOrdersResponse> parseOrderScreenshot(
    ServerConfig cfg,
    File file,
  ) async {
    final req = http.MultipartRequest(
      'POST',
      Uri.parse('${cfg.normalizedBaseUrl}/api/v1/ai/parse-orders'),
    );
    if (cfg.apiToken.trim().isNotEmpty) {
      req.headers['Authorization'] = 'Bearer ${cfg.apiToken.trim()}';
    }
    req.files.add(await http.MultipartFile.fromPath('file', file.path));
    final streamed = await req.send().timeout(const Duration(seconds: 70));
    final res = await http.Response.fromStream(streamed);
    _ensureOk(res);
    return ParseOrdersResponse.fromJson(
      jsonDecode(res.body) as Map<String, dynamic>,
    );
  }

  Future<ParsedLinkItem> parseEcommerceLink(
    ServerConfig cfg,
    String text, {
    bool generateSticker = true,
    Map<String, dynamic>? pageContext,
  }) async {
    final res = await _client
        .post(
          Uri.parse('${cfg.normalizedBaseUrl}/api/v1/ai/parse-link'),
          headers: _headers(cfg),
          body: jsonEncode({
            'text': text,
            'generateSticker': generateSticker,
            if (pageContext != null && pageContext.isNotEmpty)
              'pageContext': pageContext,
          }),
        )
        .timeout(const Duration(seconds: 85));
    _ensureOk(res);
    return ParsedLinkItem.fromJson(
      jsonDecode(res.body) as Map<String, dynamic>,
    );
  }

  Future<DuwuSnapshot> importSnapshot(ServerConfig cfg, DuwuSnapshot snap) async {
    final res = await _client
        .post(
          Uri.parse('${cfg.normalizedBaseUrl}/api/v1/backup/import'),
          headers: _headers(cfg),
          body: jsonEncode(snap.toJson()),
        )
        .timeout(const Duration(seconds: 15));
    _ensureOk(res);
    return DuwuSnapshot.fromJson(jsonDecode(res.body) as Map<String, dynamic>);
  }

  Future<ResaleCopyResult> generateResaleCopy(
    ServerConfig cfg,
    AssetItem item, {
    String platform = '闲鱼',
    String condition = '95新，功能完好',
  }) async {
    final res = await _client
        .post(
          Uri.parse('${cfg.normalizedBaseUrl}/api/v1/ai/resale-copy'),
          headers: _headers(cfg),
          body: jsonEncode({
            'name': item.name,
            'brand': item.brand,
            'category': item.category,
            'price': item.price,
            'purchaseDate': item.purchaseDate,
            'heldDays': item.heldDays(),
            'channel': item.channel,
            'note': item.note,
            'warrantyEnd': item.warrantyEnd,
            'platform': platform,
            'condition': condition,
            'extras': item.extras
                .map((e) => {'name': e.name, 'amount': e.amount})
                .toList(),
          }),
        )
        .timeout(const Duration(seconds: 45));
    _ensureOk(res);
    return ResaleCopyResult.fromJson(
      jsonDecode(res.body) as Map<String, dynamic>,
    );
  }

  Future<Uint8List> downloadBackupZip(ServerConfig cfg) async {
    final res = await _client
        .get(
          Uri.parse('${cfg.normalizedBaseUrl}/api/v1/backup/export-zip'),
          headers: _headers(cfg, jsonBody: false),
        )
        .timeout(const Duration(seconds: 60));
    _ensureOk(res);
    return res.bodyBytes;
  }

  Future<Uint8List> downloadExportCsv(ServerConfig cfg) async {
    final res = await _client
        .get(
          Uri.parse('${cfg.normalizedBaseUrl}/api/v1/backup/export-csv'),
          headers: _headers(cfg, jsonBody: false),
        )
        .timeout(const Duration(seconds: 20));
    _ensureOk(res);
    return res.bodyBytes;
  }

  Future<CleanupUploadsResult> cleanupOrphanUploads(ServerConfig cfg) async {
    final res = await _client
        .post(
          Uri.parse('${cfg.normalizedBaseUrl}/api/v1/maintenance/cleanup-uploads'),
          headers: _headers(cfg, jsonBody: false),
        )
        .timeout(const Duration(seconds: 25));
    _ensureOk(res);
    return CleanupUploadsResult.fromJson(
      jsonDecode(res.body) as Map<String, dynamic>,
    );
  }

  void _ensureOk(http.Response res) {
    if (res.statusCode < 200 || res.statusCode >= 300) {
      throw HttpException('Server error ${res.statusCode}: ${res.body}');
    }
  }
}
