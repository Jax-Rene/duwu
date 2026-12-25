import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;

import '../../domain/models/item.dart';
import '../../domain/models/wish.dart';

/// Generates a stable filesystem-safe key for an item or wish thumbnail.
String widgetImageKey(String prefix, String id) {
  final safe = id.replaceAll(RegExp(r'[^a-zA-Z0-9_-]'), '_');
  return '${prefix}_$safe';
}

/// Builds a pure JSON payload for the Android native widgets.
/// Strictly excludes hidden items and includes `inUseCalc` for midnight recomputation.
Map<String, dynamic> buildWidgetPayload({
  required List<AssetItem> items,
  required List<WishItem> wishes,
  required double savedAmount,
  required int resistedCount,
  required String poolMode,
  DateTime? reference,
}) {
  final ref = reference ?? DateTime.now();
  final publicInUse = items
      .where((i) => !i.hidden && i.status != ItemStatus.retired)
      .toList();

  final totalActiveValue =
      publicInUse.fold<double>(0.0, (sum, i) => sum + i.totalInvested);
  final fallbackDailyCost =
      publicInUse.fold<double>(0.0, (sum, i) => sum + i.dailyCost(ref));

  final inUseCalc = publicInUse
      .map((i) => {
            'netCost': i.netCost,
            'purchaseDate': i.purchaseDate,
          })
      .toList();

  final sorted = List<AssetItem>.from(publicInUse);
  if (poolMode == 'recent') {
    sorted.sort((a, b) => b.purchaseDate.compareTo(a.purchaseDate));
  } else {
    sorted.sort((a, b) => a.dailyCost(ref).compareTo(b.dailyCost(ref)));
  }

  final topItems = sorted.take(12).map((i) {
    final hasImage = i.imageUrl.trim().isNotEmpty;
    return {
      'id': i.id,
      'name': i.name,
      'netCost': i.netCost,
      'purchaseDate': i.purchaseDate,
      'imageKey': hasImage ? widgetImageKey('it', i.id) : '',
      'imageUrl': i.imageUrl.trim(),
    };
  }).toList();

  final waitingWishes = wishes
      .where((w) => w.status == WishStatus.waiting)
      .toList()
    ..sort((a, b) => a.remainingCoolDays(ref).compareTo(b.remainingCoolDays(ref)));

  final topWishes = waitingWishes.take(8).map((w) {
    final hasImage = w.imageUrl.trim().isNotEmpty;
    return {
      'id': w.id,
      'name': w.name,
      'price': w.price,
      'createdDate': w.createdDate,
      'coolDays': w.coolDays,
      'imageKey': hasImage ? widgetImageKey('wi', w.id) : '',
      'imageUrl': w.imageUrl.trim(),
    };
  }).toList();

  return {
    'totalActiveValue': totalActiveValue,
    'inUseCount': publicInUse.length,
    'fallbackDailyCost': fallbackDailyCost,
    'savedAmount': savedAmount,
    'resistedCount': resistedCount,
    'poolMode': poolMode,
    'inUseCalc': inUseCalc,
    'items': topItems,
    'wishes': topWishes,
  };
}

class WidgetSyncService {
  WidgetSyncService._();

  static final WidgetSyncService instance = WidgetSyncService._();
  bool _caching = false;

  /// Downloads or copies thumbnails into Android's `widget_thumbs` dir.
  /// Returns `true` if any thumbnail file was added or updated.
  Future<bool> syncThumbnails({
    required String thumbsDir,
    required Map<String, dynamic> payload,
    required String serverBaseUrl,
    required String apiToken,
  }) async {
    if (!Platform.isAndroid || thumbsDir.isEmpty || _caching) return false;
    _caching = true;
    try {
      final dir = Directory(thumbsDir);
      if (!dir.existsSync()) dir.createSync(recursive: true);

      final manifestFile = File('${dir.path}/.manifest.json');
      Map<String, String> manifest = {};
      if (manifestFile.existsSync()) {
        try {
          final decoded = jsonDecode(manifestFile.readAsStringSync());
          if (decoded is Map) {
            manifest = decoded.map((k, v) => MapEntry(k.toString(), v.toString()));
          }
        } catch (_) {}
      }

      final desired = <String, String>{};
      for (final section in ['items', 'wishes']) {
        final list = payload[section];
        if (list is! List) continue;
        for (final raw in list) {
          if (raw is! Map) continue;
          final key = (raw['imageKey'] as String? ?? '').trim();
          final url = (raw['imageUrl'] as String? ?? '').trim();
          if (key.isNotEmpty && url.isNotEmpty) {
            desired[key] = url;
          }
        }
      }

      var changed = false;
      final nextManifest = <String, String>{};

      for (final entry in desired.entries) {
        final key = entry.key;
        final source = entry.value;
        final target = File('${dir.path}/$key.img');

        if (manifest[key] == source && target.existsSync() && target.lengthSync() > 0) {
          nextManifest[key] = source;
          continue;
        }

        final bytes = await _loadBytes(
          source: source,
          serverBaseUrl: serverBaseUrl,
          apiToken: apiToken,
        );
        if (bytes != null && bytes.isNotEmpty) {
          await target.writeAsBytes(bytes, flush: true);
          nextManifest[key] = source;
          changed = true;
        }
      }

      // Clean up orphaned thumbnails
      if (dir.existsSync()) {
        for (final entity in dir.listSync()) {
          if (entity is! File) continue;
          final name = entity.uri.pathSegments.last;
          if (!name.endsWith('.img')) continue;
          final key = name.substring(0, name.length - 4);
          if (!desired.containsKey(key)) {
            try {
              entity.deleteSync();
              changed = true;
            } catch (_) {}
          }
        }
      }

      manifestFile.writeAsStringSync(jsonEncode(nextManifest));
      return changed;
    } catch (_) {
      return false;
    } finally {
      _caching = false;
    }
  }

  Future<Uint8List?> _loadBytes({
    required String source,
    required String serverBaseUrl,
    required String apiToken,
  }) async {
    try {
      if (source.startsWith('asset:')) {
        final data = await rootBundle.load(source.substring(6));
        return data.buffer.asUint8List();
      }
      if (source.startsWith('file:')) {
        final f = File(source.substring(5));
        if (f.existsSync()) return await f.readAsBytes();
        return null;
      }
      String? url;
      Map<String, String>? headers;
      if (source.startsWith('http://') || source.startsWith('https://')) {
        url = source;
      } else if (source.startsWith('/uploads/') && serverBaseUrl.trim().isNotEmpty) {
        final base = serverBaseUrl.trim().endsWith('/')
            ? serverBaseUrl.trim().substring(0, serverBaseUrl.trim().length - 1)
            : serverBaseUrl.trim();
        url = '$base$source';
        final token = apiToken.trim();
        if (token.isNotEmpty) {
          headers = {'Authorization': 'Bearer $token'};
        }
      }
      if (url == null) return null;
      final res = await http
          .get(Uri.parse(url), headers: headers)
          .timeout(const Duration(seconds: 8));
      if (res.statusCode == 200 && res.bodyBytes.isNotEmpty) {
        return res.bodyBytes;
      }
    } catch (_) {}
    return null;
  }
}
