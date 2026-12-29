import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:path_provider/path_provider.dart';

import '../../domain/models/item.dart';
import '../../domain/models/wish.dart';

final _reControlOrSpace = RegExp(r'[\x00-\x1f\x7f\s]');

/// Returns `true` when [basename] is a single safe filename under `/uploads/`.
bool isSafeUploadBasename(String basename) {
  if (basename.isEmpty || basename.length > 200) return false;
  if (basename.startsWith('.') || basename.contains('..')) return false;
  if (basename.contains('/') ||
      basename.contains('\\') ||
      basename.contains(':') ||
      basename.contains('?') ||
      basename.contains('#') ||
      basename.contains('%')) {
    return false;
  }
  return !_reControlOrSpace.hasMatch(basename);
}

/// Returns `true` when [assetPath] is a safe relative path under `assets/`.
bool isSafeAssetPath(String assetPath) {
  if (!assetPath.startsWith('assets/') || assetPath.endsWith('/')) {
    return false;
  }
  if (assetPath.contains('\\') ||
      assetPath.contains('?') ||
      assetPath.contains('#') ||
      assetPath.contains('%') ||
      _reControlOrSpace.hasMatch(assetPath)) {
    return false;
  }
  final segments = assetPath.split('/');
  for (final seg in segments) {
    if (seg.isEmpty || seg == '.' || seg == '..' || seg.startsWith('.')) {
      return false;
    }
  }
  return segments.length >= 2;
}

/// Extracts a local filesystem path from a `file:` media URL, or `null` when
/// [raw] is not a `file:` URL.
String? localFilePathFromMediaUrl(String raw) {
  final trimmed = raw.trim();
  if (trimmed.length <= 5) return null;
  if (trimmed.substring(0, 5).toLowerCase() != 'file:') return null;
  final rest = trimmed.substring(5);
  if (rest.startsWith('//')) {
    final uri = Uri.tryParse(trimmed);
    if (uri != null && uri.scheme.toLowerCase() == 'file') {
      try {
        final path = uri.toFilePath();
        return path.isEmpty ? null : path;
      } catch (_) {
        return null;
      }
    }
    return null;
  }
  return rest.isEmpty ? null : rest;
}

/// Returns `true` if [raw] refers to a local `file:` media URL.
bool isLocalFileMediaUrl(String raw) => localFilePathFromMediaUrl(raw) != null;

/// Sanitizes an untrusted media URL (from remote API, JSON backup, or AI).
///
/// Permits only relative `/uploads/<safe-basename>`, `https://` URLs without
/// embedded credentials, and (when [allowAsset] is `true`) `asset:assets/...`.
String sanitizeUntrustedMediaUrl(String raw, {bool allowAsset = true}) {
  final trimmed = raw.trim();
  if (trimmed.isEmpty || _reControlOrSpace.hasMatch(trimmed)) return '';

  if (trimmed.startsWith('/uploads/')) {
    final basename = trimmed.substring('/uploads/'.length);
    return isSafeUploadBasename(basename) ? trimmed : '';
  }

  if (allowAsset && trimmed.startsWith('asset:')) {
    final assetPath = trimmed.substring('asset:'.length);
    return isSafeAssetPath(assetPath) ? trimmed : '';
  }

  final uri = Uri.tryParse(trimmed);
  if (uri != null &&
      uri.scheme.toLowerCase() == 'https' &&
      uri.host.isNotEmpty &&
      uri.userInfo.isEmpty) {
    return trimmed;
  }
  return '';
}

/// Sanitizes an untrusted web link (such as an e-commerce `sourceUrl`),
/// permitting only `https://` and `http://` URLs without embedded credentials.
String sanitizeUntrustedWebUrl(String raw) {
  final trimmed = raw.trim();
  if (trimmed.isEmpty || _reControlOrSpace.hasMatch(trimmed)) return '';
  final uri = Uri.tryParse(trimmed);
  if (uri == null || uri.host.isEmpty || uri.userInfo.isNotEmpty) return '';
  final scheme = uri.scheme.toLowerCase();
  return (scheme == 'https' || scheme == 'http') ? trimmed : '';
}

AssetItem sanitizeUntrustedAssetItem(AssetItem item) {
  final nextImage = sanitizeUntrustedMediaUrl(item.imageUrl);
  final nextReceipts = <String>[];
  var receiptsChanged = false;
  for (final r in item.receiptUrls) {
    final clean = sanitizeUntrustedMediaUrl(r);
    if (clean.isNotEmpty) {
      nextReceipts.add(clean);
      if (clean != r) receiptsChanged = true;
    } else {
      receiptsChanged = true;
    }
  }
  if (nextImage == item.imageUrl && !receiptsChanged) return item;
  return item.copyWith(imageUrl: nextImage, receiptUrls: nextReceipts);
}

WishItem sanitizeUntrustedWishItem(WishItem wish) {
  final nextImage = sanitizeUntrustedMediaUrl(wish.imageUrl);
  final nextSourceUrl = sanitizeUntrustedWebUrl(wish.sourceUrl);
  if (nextImage == wish.imageUrl && nextSourceUrl == wish.sourceUrl) {
    return wish;
  }
  return wish.copyWith(imageUrl: nextImage, sourceUrl: nextSourceUrl);
}

DuwuSnapshot sanitizeUntrustedSnapshot(DuwuSnapshot snapshot) {
  return DuwuSnapshot(
    items: snapshot.items.map(sanitizeUntrustedAssetItem).toList(),
    wishes: snapshot.wishes.map(sanitizeUntrustedWishItem).toList(),
    archivedWishes: snapshot.archivedWishes
        .map(sanitizeUntrustedWishItem)
        .toList(),
    savedAmount: snapshot.savedAmount,
    resistedCount: snapshot.resistedCount,
  );
}

/// Persists picked local media files into an app-private durable directory
/// under the platform documents folder without mutating or deleting originals.
class LocalMediaStore {
  LocalMediaStore({
    Future<Directory> Function()? documentsDirProvider,
    this.subDirName = 'duwu_media',
    this.imageNormalizer,
  }) : _documentsDirProvider =
           documentsDirProvider ?? getApplicationDocumentsDirectory;

  final Future<Directory> Function() _documentsDirProvider;
  final String subDirName;
  final UploadImageNormalizer? imageNormalizer;

  static const _allowedExts = <String>{
    '.jpg',
    '.jpeg',
    '.png',
    '.webp',
    '.gif',
    '.heic',
    '.heif',
    '.bmp',
    '.avif',
  };

  /// Copies a local `file:` URL into the durable app-private media directory.
  ///
  /// Returns non-`file:` URLs, already-durable files, and missing legacy files
  /// unchanged without mutating or deleting originals.
  Future<String> persistFileUrl(
    String rawUrl, {
    Map<String, String>? sessionCache,
  }) async {
    final sourcePath = localFilePathFromMediaUrl(rawUrl);
    if (sourcePath == null) return rawUrl;

    final cached = sessionCache?[rawUrl];
    if (cached != null) return cached;

    try {
      if (await FileSystemEntity.type(sourcePath) !=
          FileSystemEntityType.file) {
        return rawUrl;
      }

      final docsDir = await _documentsDirProvider();
      final sep = Platform.pathSeparator;
      final mediaDir = Directory('${docsDir.path}$sep$subDirName');
      final sourceFile = File(sourcePath);

      if (await mediaDir.exists()) {
        final resolvedDir = await _resolveEntityPath(mediaDir);
        final resolvedSrc = await _resolveEntityPath(sourceFile);
        if (_isPathInsideDir(resolvedSrc, resolvedDir)) {
          final normalized = 'file:$sourcePath';
          sessionCache?[rawUrl] = normalized;
          return normalized;
        }
      } else {
        await mediaDir.create(recursive: true);
      }

      // Verify unusual images can really be converted on this device before
      // recording an operation in the FIFO queue. Keep the original locally.
      if (imageNormalizer != null) {
        final check = await prepareImageForUpload(
          sourceFile,
          normalizer: imageNormalizer,
        );
        await check.dispose();
      }
      final fingerprint = await _fingerprintFile(sourceFile);
      final destFile = File(
        '${mediaDir.path}${sep}media_$fingerprint${_safeExtension(sourcePath)}',
      );

      if (!await destFile.exists()) {
        final tmpFile = File(
          '${mediaDir.path}$sep'
          '.tmp_${fingerprint}_${DateTime.now().microsecondsSinceEpoch}',
        );
        try {
          await sourceFile.copy(tmpFile.path);
          await tmpFile.rename(destFile.path);
        } catch (_) {
          if (await tmpFile.exists()) {
            try {
              await tmpFile.delete();
            } catch (_) {}
          }
          rethrow;
        }
      }

      final durableUrl = 'file:${destFile.path}';
      sessionCache?[rawUrl] = durableUrl;
      return durableUrl;
    } on UploadImageException {
      rethrow;
    } on FileSystemException {
      rethrow;
    } catch (_) {
      throw const FileSystemException('无法保存图片，请重新选择或检查剩余空间');
    }
  }

  Future<AssetItem> persistItemMedia(AssetItem item) async {
    final cache = <String, String>{};
    var changed = false;

    final nextCover = await persistFileUrl(item.imageUrl, sessionCache: cache);
    if (nextCover != item.imageUrl) changed = true;

    final nextReceipts = <String>[];
    for (final r in item.receiptUrls) {
      final persisted = await persistFileUrl(r, sessionCache: cache);
      if (persisted != r) changed = true;
      nextReceipts.add(persisted);
    }

    if (!changed) return item;
    return item.copyWith(imageUrl: nextCover, receiptUrls: nextReceipts);
  }

  Future<WishItem> persistWishMedia(WishItem wish) async {
    final nextCover = await persistFileUrl(wish.imageUrl);
    return nextCover == wish.imageUrl
        ? wish
        : wish.copyWith(imageUrl: nextCover);
  }

  Future<String> _resolveEntityPath(FileSystemEntity entity) async {
    try {
      return await entity.resolveSymbolicLinks();
    } catch (_) {
      return entity.path;
    }
  }

  bool _isPathInsideDir(String candidatePath, String dirPath) {
    final sep = Platform.pathSeparator;
    var normDir = dirPath;
    while (normDir.length > 1 && normDir.endsWith(sep)) {
      normDir = normDir.substring(0, normDir.length - 1);
    }
    final prefix = normDir.endsWith(sep) ? normDir : '$normDir$sep';
    return candidatePath.startsWith(prefix);
  }

  String _safeExtension(String filePath) {
    final name = filePath.replaceAll('\\', '/').split('/').last;
    final dot = name.lastIndexOf('.');
    if (dot <= 0 || dot == name.length - 1) return '.jpg';
    final ext = name.substring(dot).toLowerCase();
    return _allowedExts.contains(ext) ? ext : '.jpg';
  }

  Future<String> _fingerprintFile(File file) async =>
      (await sha256.bind(file.openRead()).first).toString();
}

const int kMaxServerUploadImageBytes = 10 * 1024 * 1024;
const int kMaxNormalizeInputImageBytes = 50 * 1024 * 1024;
const int kUploadImageMaxEdge = 2560;
const _ftypImageBrands = <String>{
  'heic',
  'heix',
  'hevc',
  'hevx',
  'heim',
  'heis',
  'hevm',
  'hevs',
  'mif1',
  'msf1',
  'avif',
  'avis',
};

enum DetectedImageFormat {
  jpeg,
  png,
  webp,
  normalizable,
  unsupported;

  bool get isServerSupported => this == jpeg || this == png || this == webp;
  bool get isDecodable => this != unsupported;
  String get ext => this == png ? '.png' : (this == webp ? '.webp' : '.jpg');
}

typedef UploadImageNormalizer =
    Future<String?> Function(String path, {int maxEdge, int maxBytes});

class UploadImageException implements Exception {
  const UploadImageException(this.message);
  final String message;
  @override
  String toString() => message;
}

class PreparedUploadImage {
  const PreparedUploadImage({
    required this.file,
    required this.format,
    required this.isTemporary,
    this.uploadFilename,
  });
  final File file;
  final DetectedImageFormat format;
  final bool isTemporary;
  final String? uploadFilename;

  Future<void> dispose() async {
    if (!isTemporary) return;
    try {
      if (await file.exists()) await file.delete();
    } catch (_) {}
  }
}

/// Detects an image container format from leading header bytes.
DetectedImageFormat detectImageFormatFromHeader(List<int> b) {
  final n = b.length;
  if (n < 2) return DetectedImageFormat.unsupported;
  bool eq(int o, String s) {
    if (o + s.length > n) return false;
    for (var i = 0; i < s.length; i++) {
      if (b[o + i] != s.codeUnitAt(i)) return false;
    }
    return true;
  }

  if (n >= 3 && b[0] == 0xFF && b[1] == 0xD8 && b[2] == 0xFF) {
    return DetectedImageFormat.jpeg;
  }
  if (n >= 8 &&
      b[0] == 0x89 &&
      eq(1, 'PNG') &&
      b[4] == 0x0D &&
      b[5] == 0x0A &&
      b[6] == 0x1A &&
      b[7] == 0x0A) {
    return DetectedImageFormat.png;
  }
  if (n >= 12 && eq(0, 'RIFF') && eq(8, 'WEBP')) {
    return DetectedImageFormat.webp;
  }
  if ((n >= 6 && (eq(0, 'GIF87a') || eq(0, 'GIF89a'))) ||
      (b[0] == 0x42 && b[1] == 0x4D) ||
      (n >= 4 &&
          ((b[0] == 0 && b[1] == 0 && b[2] == 1 && b[3] == 0) ||
              (b[0] == 0x49 && b[1] == 0x49 && b[2] == 0x2A && b[3] == 0) ||
              (b[0] == 0x4D && b[1] == 0x4D && b[2] == 0 && b[3] == 0x2A)))) {
    return DetectedImageFormat.normalizable;
  }
  if (n >= 12 && eq(4, 'ftyp')) {
    final boxSize = (b[0] << 24) | (b[1] << 16) | (b[2] << 8) | b[3];
    if (boxSize > 0 && boxSize < 12) return DetectedImageFormat.unsupported;
    final limit = (boxSize >= 16 && boxSize <= n) ? boxSize : n;
    for (var pos = 8; pos + 4 <= limit; pos = pos == 8 ? 16 : pos + 4) {
      if (_ftypImageBrands.contains(
        String.fromCharCodes(b.sublist(pos, pos + 4)),
      )) {
        return DetectedImageFormat.normalizable;
      }
    }
  }
  return DetectedImageFormat.unsupported;
}

Future<({DetectedImageFormat format, int length})> inspectLocalImage(
  File file,
) async {
  if (!await file.exists()) throw const UploadImageException('图片文件不存在，请重新选择图片');
  final length = await file.length();
  if (length <= 0) throw const UploadImageException('图片文件为空，请重新选择图片');
  final raf = await file.open(mode: FileMode.read);
  late final List<int> header;
  try {
    header = await raf.read(64);
  } finally {
    await raf.close();
  }
  final format = detectImageFormatFromHeader(header);
  if (!format.isDecodable) {
    throw const UploadImageException('图片格式不受支持或文件已损坏，仅支持 JPEG、PNG、WebP 图片');
  }
  return (format: format, length: length);
}

/// Prepares a local image for server upload (`JPEG`/`PNG`/`WebP`, <= 10MiB).
Future<PreparedUploadImage> prepareImageForUpload(
  File file, {
  UploadImageNormalizer? normalizer,
  int maxEdge = kUploadImageMaxEdge,
  int maxBytes = kMaxServerUploadImageBytes,
}) async {
  final info = await inspectLocalImage(file);
  if (info.format.isServerSupported && info.length <= maxBytes) {
    return PreparedUploadImage(
      file: file,
      format: info.format,
      isTemporary: false,
      uploadFilename: _uploadFilename(file.path, info.format),
    );
  }
  if (info.length > kMaxNormalizeInputImageBytes) {
    throw const UploadImageException('图片文件过大，请先压缩或裁剪后再上传');
  }
  final fallback = info.format.isServerSupported
      ? '图片体积超过 10MB 限制，请压缩或裁剪后重试'
      : '当前设备无法转换该图片格式，请另存为 JPEG、PNG 或 WebP 后重试';
  if (normalizer == null) throw UploadImageException(fallback);
  final String? normalizedPath;
  try {
    normalizedPath = await normalizer(
      file.path,
      maxEdge: maxEdge,
      maxBytes: maxBytes,
    );
  } on UploadImageException {
    rethrow;
  } catch (_) {
    throw const UploadImageException('图片格式转换失败，请另存为 JPEG、PNG 或 WebP 后重试');
  }
  final outPath = normalizedPath?.trim() ?? '';
  if (outPath.isEmpty) throw UploadImageException(fallback);
  final outFile = File(outPath);
  final isTemp = await _canonicalPath(file) != await _canonicalPath(outFile);
  try {
    final outInfo = await inspectLocalImage(outFile);
    if (!outInfo.format.isServerSupported || outInfo.length > maxBytes) {
      throw const UploadImageException('转换后的图片不符合服务端格式或 10MB 限制，请裁剪后重试');
    }
    return PreparedUploadImage(
      file: outFile,
      format: outInfo.format,
      isTemporary: isTemp,
      uploadFilename: _uploadFilename(outFile.path, outInfo.format),
    );
  } catch (_) {
    if (isTemp) {
      try {
        if (await outFile.exists()) await outFile.delete();
      } catch (_) {}
    }
    rethrow;
  }
}

String? _uploadFilename(String path, DetectedImageFormat f) {
  final base = path.replaceAll('\\', '/').split('/').last;
  final lo = base.toLowerCase();
  if ((f == DetectedImageFormat.jpeg &&
          (lo.endsWith('.jpg') || lo.endsWith('.jpeg'))) ||
      (f == DetectedImageFormat.png && lo.endsWith('.png')) ||
      (f == DetectedImageFormat.webp && lo.endsWith('.webp'))) {
    return null;
  }
  final dot = base.lastIndexOf('.');
  final stem = (dot > 0 ? base.substring(0, dot) : base).trim();
  return '${stem.isEmpty ? 'upload' : stem}${f.ext}';
}

Future<String> _canonicalPath(File f) async {
  try {
    return await f.resolveSymbolicLinks();
  } catch (_) {
    return f.absolute.path;
  }
}
