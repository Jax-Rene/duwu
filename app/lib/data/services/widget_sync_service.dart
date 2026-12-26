import 'dart:convert';
import 'dart:io';
import 'dart:typed_data' show BytesBuilder;

import 'package:crypto/crypto.dart';
import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;

import '../../domain/models/item.dart';
import '../../domain/models/wish.dart';
import 'media_integrity.dart';
import 'server_bind_policy.dart';

// Never reuse a previous server's thumbnail for a matching item ID. The
// native widget needs only an opaque filename, not the source or credentials.
String widgetImageKey(
  String prefix,
  String id,
  String source,
  ServerConfig server,
) {
  if (source.trim().isEmpty) return '';
  final input = jsonEncode([
    prefix,
    id,
    source,
    server.baseUrl,
    server.apiToken,
  ]);
  return sha256.convert(utf8.encode(input)).toString();
}

const _maxWidgetImageBytes = 16 * 1024 * 1024;

Future<Uint8List?> loadWidgetRemoteImage(
  http.Client client,
  String source,
  ServerConfig server,
) async {
  final safe = sanitizeUntrustedMediaUrl(source, allowAsset: false);
  if (safe.isEmpty) return null;
  final owned = safe.startsWith('/uploads/');
  var url = safe;
  if (owned) {
    if (!server.isConfigured) return null;
    final base = validateServerUrl(
      server.baseUrl,
      allowInsecureLanHttp: server.allowInsecureLanHttp,
    );
    if (!base.isAllowed) return null;
    url = '${base.normalizedBaseUrl}$safe';
  }
  final request = http.Request('GET', Uri.parse(url))..followRedirects = false;
  if (owned) {
    request.headers['Authorization'] = 'Bearer ${server.apiToken.trim()}';
  }
  final response = await client.send(request);
  if (response.statusCode != 200 ||
      (response.contentLength ?? 0) > _maxWidgetImageBytes) {
    await response.stream.listen(null).cancel();
    return null;
  }
  final bytes = BytesBuilder(copy: false);
  await for (final chunk in response.stream) {
    if (bytes.length + chunk.length > _maxWidgetImageBytes) return null;
    bytes.add(chunk);
  }
  return bytes.isEmpty ? null : bytes.takeBytes();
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
  ServerConfig mediaServer = const ServerConfig(),
  Map<String, String>? imageSources,
}) {
  final ref = reference ?? DateTime.now();
  final publicInUse = items
      .where((i) => !i.hidden && i.status != ItemStatus.retired)
      .toList();

  final totalActiveValue = publicInUse.fold<double>(
    0.0,
    (sum, i) => sum + i.totalInvested,
  );
  final fallbackDailyCost = publicInUse.fold<double>(
    0.0,
    (sum, i) => sum + i.dailyCost(ref),
  );

  final inUseCalc = publicInUse
      .map((i) => {'netCost': i.netCost, 'purchaseDate': i.purchaseDate})
      .toList();

  final sorted = List<AssetItem>.from(publicInUse);
  if (poolMode == 'recent') {
    sorted.sort((a, b) => b.purchaseDate.compareTo(a.purchaseDate));
  } else {
    sorted.sort((a, b) => a.dailyCost(ref).compareTo(b.dailyCost(ref)));
  }

  final topItems = sorted.take(12).map((i) {
    final source = i.imageUrl.trim();
    final key = widgetImageKey('it', i.id, source, mediaServer);
    if (key.isNotEmpty) imageSources?[key] = source;
    return {
      'id': i.id,
      'name': i.name,
      'netCost': i.netCost,
      'purchaseDate': i.purchaseDate,
      'imageKey': key,
    };
  }).toList();

  final waitingWishes =
      wishes.where((w) => w.status == WishStatus.waiting).toList()..sort(
        (a, b) => a.remainingCoolDays(ref).compareTo(b.remainingCoolDays(ref)),
      );

  final topWishes = waitingWishes.take(8).map((w) {
    final source = w.imageUrl.trim();
    final key = widgetImageKey('wi', w.id, source, mediaServer);
    if (key.isNotEmpty) imageSources?[key] = source;
    return {
      'id': w.id,
      'name': w.name,
      'price': w.price,
      'createdDate': w.createdDate,
      'coolDays': w.coolDays,
      'imageKey': key,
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
    required Map<String, String> desired,
    required ServerConfig mediaServer,
  }) async {
    if (!Platform.isAndroid || thumbsDir.isEmpty || _caching) return false;
    _caching = true;
    try {
      final dir = Directory(thumbsDir);
      if (!dir.existsSync()) dir.createSync(recursive: true);

      // Remove the old manifest, which contained raw URLs.
      final manifest = File('${dir.path}/.manifest.json');
      if (manifest.existsSync()) await manifest.delete();
      var changed = false;
      for (final entry in desired.entries) {
        final key = entry.key;
        final source = entry.value;
        if (!RegExp(r'^[a-f0-9]{64}$').hasMatch(key)) continue;
        final target = File('${dir.path}/$key.img');
        if (target.existsSync() && target.lengthSync() > 0) continue;
        final bytes = await _loadBytes(
          source: source,
          mediaServer: mediaServer,
        );
        if (bytes != null && bytes.isNotEmpty) {
          final tmp = File('${target.path}.tmp');
          try {
            await tmp.writeAsBytes(bytes, flush: true);
            await tmp.rename(target.path);
            changed = true;
          } finally {
            if (tmp.existsSync()) await tmp.delete();
          }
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

      return changed;
    } catch (_) {
      return false;
    } finally {
      _caching = false;
    }
  }

  Future<Uint8List?> _loadBytes({
    required String source,
    required ServerConfig mediaServer,
  }) async {
    try {
      if (source.startsWith('asset:')) {
        final assetPath = source.substring(6);
        if (!isSafeAssetPath(assetPath)) return null;
        final data = await rootBundle.load(assetPath);
        return data.buffer.asUint8List();
      }
      final localPath = localFilePathFromMediaUrl(source);
      if (localPath != null) {
        final f = File(localPath);
        if (f.existsSync()) return await f.readAsBytes();
        return null;
      }
      final client = http.Client();
      try {
        return await loadWidgetRemoteImage(
          client,
          source,
          mediaServer,
        ).timeout(const Duration(seconds: 8));
      } finally {
        client.close();
      }
    } catch (_) {}
    return null;
  }
}
