import 'package:flutter/foundation.dart';

/// Vertical short-video feed item modeled on Tadami's `ShortVideoItem` (FEED_CONTRACT v31).
@immutable
class ReelItem {
  const ReelItem({
    required this.id,
    required this.ownId,
    required this.sourceId,
    required this.sourceName,
    required this.videoUrl,
    this.videoUrlHd,
    this.posterUrl = '',
    this.title = '',
    this.author = '',
    this.authorDisplay = '',
    this.durationSec,
    this.hasAudio = true,
    this.tags = const [],
    this.webUrl,
    this.viewsCount,
    this.likesCount,
    this.headers = const {},
    this.resolveRef,
  });

  /// Stable composite key `<sourceId>:<ownId>`.
  final String id;
  final String ownId;
  final String sourceId;
  final String sourceName;
  final String videoUrl;
  final String? videoUrlHd;
  final String posterUrl;
  final String title;

  /// Opaque creator identifier sent back to `creatorFeed(...)`.
  final String author;

  /// Human-readable creator label (`@name`). Falls back to [author].
  final String authorDisplay;

  final double? durationSec;
  final bool hasAudio;
  final List<String> tags;
  final String? webUrl;
  final int? viewsCount;
  final int? likesCount;
  final Map<String, String> headers;

  /// Optional opaque metadata ref used by lazy-resolving sources (e.g. PeerTube instance + uuid).
  final String? resolveRef;

  String get creatorLabel => authorDisplay.isNotEmpty ? authorDisplay : author;

  String preferredPlayUrl({required bool preferHd}) =>
      preferHd && (videoUrlHd?.isNotEmpty ?? false) ? videoUrlHd! : videoUrl;

  ReelItem copyWith({
    String? videoUrl,
    String? videoUrlHd,
    String? posterUrl,
    String? title,
    Map<String, String>? headers,
  }) => ReelItem(
    id: id,
    ownId: ownId,
    sourceId: sourceId,
    sourceName: sourceName,
    videoUrl: videoUrl ?? this.videoUrl,
    videoUrlHd: videoUrlHd ?? this.videoUrlHd,
    posterUrl: posterUrl ?? this.posterUrl,
    title: title ?? this.title,
    author: author,
    authorDisplay: authorDisplay,
    durationSec: durationSec,
    hasAudio: hasAudio,
    tags: tags,
    webUrl: webUrl,
    viewsCount: viewsCount,
    likesCount: likesCount,
    headers: headers ?? this.headers,
    resolveRef: resolveRef,
  );

  Map<String, Object?> toJson() => {
    'id': id,
    'ownId': ownId,
    'sourceId': sourceId,
    'sourceName': sourceName,
    'videoUrl': videoUrl,
    if (videoUrlHd != null && videoUrlHd!.isNotEmpty) 'videoUrlHd': videoUrlHd,
    if (posterUrl.isNotEmpty) 'posterUrl': posterUrl,
    if (title.isNotEmpty) 'title': title,
    if (author.isNotEmpty) 'author': author,
    if (authorDisplay.isNotEmpty) 'authorDisplay': authorDisplay,
    if (durationSec != null) 'durationSec': durationSec,
    'hasAudio': hasAudio,
    if (tags.isNotEmpty) 'tags': tags,
    if (webUrl != null && webUrl!.isNotEmpty) 'webUrl': webUrl,
    if (viewsCount != null) 'viewsCount': viewsCount,
    if (likesCount != null) 'likesCount': likesCount,
    if (headers.isNotEmpty) 'headers': headers,
  };

  static ReelItem? fromJson(Object? j) {
    if (j is! Map) return null;
    final id = '${j['id'] ?? ''}'.trim();
    final ownId = '${j['ownId'] ?? ''}'.trim();
    final sourceId = '${j['sourceId'] ?? ''}'.trim();
    final videoUrl = '${j['videoUrl'] ?? ''}'.trim();
    if (id.isEmpty || sourceId.isEmpty) return null;
    final hdrs = <String, String>{};
    if (j['headers'] is Map) {
      for (final e in (j['headers'] as Map).entries) {
        final k = '${e.key}'.trim();
        final v = '${e.value}'.replaceAll(RegExp(r'[\r\n]'), '').trim();
        if (k.isNotEmpty && v.isNotEmpty) hdrs[k] = v;
      }
    }
    return ReelItem(
      id: id,
      ownId: ownId.isEmpty ? id : ownId,
      sourceId: sourceId,
      sourceName: '${j['sourceName'] ?? sourceId}'.trim(),
      videoUrl: videoUrl,
      videoUrlHd: j['videoUrlHd'] is String && (j['videoUrlHd'] as String).isNotEmpty ? j['videoUrlHd'] as String : null,
      posterUrl: '${j['posterUrl'] ?? ''}'.trim(),
      title: '${j['title'] ?? ''}'.trim(),
      author: '${j['author'] ?? ''}'.trim(),
      authorDisplay: '${j['authorDisplay'] ?? ''}'.trim(),
      durationSec: j['durationSec'] is num ? (j['durationSec'] as num).toDouble() : null,
      hasAudio: j['hasAudio'] != false,
      tags: [for (final t in j['tags'] is List ? j['tags'] as List : const []) '$t'],
      webUrl: j['webUrl'] is String ? j['webUrl'] as String : null,
      viewsCount: j['viewsCount'] is num ? (j['viewsCount'] as num).toInt() : null,
      likesCount: j['likesCount'] is num ? (j['likesCount'] as num).toInt() : null,
      headers: hdrs,
    );
  }

  @override
  bool operator ==(Object other) => other is ReelItem && other.id == id;

  @override
  int get hashCode => id.hashCode;
}

/// Paginated response for Reels feeds (mirrors Tadami `FeedPage`).
@immutable
class ReelFeedPage {
  const ReelFeedPage({
    required this.items,
    required this.hasNextPage,
    this.nextCursor,
  });

  final List<ReelItem> items;
  final bool hasNextPage;
  final String? nextCursor;
}
