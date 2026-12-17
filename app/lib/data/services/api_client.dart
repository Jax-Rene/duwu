import 'dart:convert';
import 'dart:io';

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

  Future<GuiwuSnapshot> fetchSnapshot(ServerConfig cfg) async {
    final res = await _client
        .get(
          Uri.parse('${cfg.normalizedBaseUrl}/api/v1/snapshot'),
          headers: _headers(cfg, jsonBody: false),
        )
        .timeout(_timeout);
    _ensureOk(res);
    return GuiwuSnapshot.fromJson(jsonDecode(res.body) as Map<String, dynamic>);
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

  Future<GuiwuSnapshot> importSnapshot(ServerConfig cfg, GuiwuSnapshot snap) async {
    final res = await _client
        .post(
          Uri.parse('${cfg.normalizedBaseUrl}/api/v1/backup/import'),
          headers: _headers(cfg),
          body: jsonEncode(snap.toJson()),
        )
        .timeout(const Duration(seconds: 15));
    _ensureOk(res);
    return GuiwuSnapshot.fromJson(jsonDecode(res.body) as Map<String, dynamic>);
  }

  void _ensureOk(http.Response res) {
    if (res.statusCode < 200 || res.statusCode >= 300) {
      throw HttpException('Server error ${res.statusCode}: ${res.body}');
    }
  }
}
