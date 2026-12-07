import 'package:flutter/foundation.dart';

enum CastProtocol {
  chromecast('Chromecast'),
  dlna('DLNA / UPnP');

  const CastProtocol(this.label);
  final String label;
}

enum CastConnectionState { disconnected, connecting, connected }

/// Discovered Cast or DLNA/UPnP receiver on the local network.
@immutable
class CastDevice {
  const CastDevice({
    required this.id,
    required this.name,
    required this.host,
    required this.port,
    required this.protocol,
    this.model = '',
    this.manufacturer = '',
    this.controlUrl = '',
    this.renderingControlUrl = '',
  });

  final String id;
  final String name;
  final String host;
  final int port;
  final CastProtocol protocol;
  final String model;
  final String manufacturer;

  /// UPnP AVTransport control endpoint URL (DLNA only).
  final String controlUrl;

  /// UPnP RenderingControl endpoint URL for volume/mute (DLNA only).
  final String renderingControlUrl;

  String get subtitle {
    final parts = <String>[
      protocol.label,
      if (model.isNotEmpty) model else if (manufacturer.isNotEmpty) manufacturer,
      host,
    ];
    return parts.join(' · ');
  }

  @override
  bool operator ==(Object other) => other is CastDevice && other.id == id;

  @override
  int get hashCode => id.hashCode;
}

@immutable
class CastSubtitle {
  const CastSubtitle({
    required this.url,
    required this.title,
    this.language = 'en',
    this.mimeType = 'text/vtt',
    this.headers = const {},
  });

  final String url;
  final String title;
  final String language;
  final String mimeType;
  final Map<String, String> headers;
}

@immutable
class CastMediaItem {
  const CastMediaItem({
    required this.title,
    required this.streamUrl,
    this.subtitle = '',
    this.posterUrl,
    this.headers = const {},
    this.contentType,
    this.isLive = false,
    this.position = Duration.zero,
    this.subtitles = const [],
  });

  final String title;
  final String subtitle;
  final String streamUrl;
  final String? posterUrl;
  final Map<String, String> headers;
  final String? contentType;
  final bool isLive;
  final Duration position;
  final List<CastSubtitle> subtitles;

  String inferredContentType() {
    if (contentType != null && contentType!.trim().isNotEmpty) return contentType!.trim();
    final lower = streamUrl.toLowerCase();
    if (lower.contains('.m3u8')) return 'application/x-mpegURL';
    if (lower.contains('.mpd')) return 'application/dash+xml';
    if (lower.contains('.webm')) return 'video/webm';
    if (lower.contains('.mkv')) return 'video/x-matroska';
    if (lower.contains('.ts')) return 'video/mp2t';
    return 'video/mp4';
  }
}

@immutable
class CastPlaybackStatus {
  const CastPlaybackStatus({
    this.isPlaying = false,
    this.isPaused = false,
    this.isBuffering = false,
    this.isIdle = true,
    this.position = Duration.zero,
    this.duration = Duration.zero,
    this.volume = 1.0,
    this.muted = false,
    this.mediaTitle = '',
    this.idleReason = '',
  });

  final bool isPlaying;
  final bool isPaused;
  final bool isBuffering;
  final bool isIdle;
  final Duration position;
  final Duration duration;
  final double volume;
  final bool muted;
  final String mediaTitle;
  final String idleReason;

  CastPlaybackStatus copyWith({
    bool? isPlaying,
    bool? isPaused,
    bool? isBuffering,
    bool? isIdle,
    Duration? position,
    Duration? duration,
    double? volume,
    bool? muted,
    String? mediaTitle,
    String? idleReason,
  }) => CastPlaybackStatus(
    isPlaying: isPlaying ?? this.isPlaying,
    isPaused: isPaused ?? this.isPaused,
    isBuffering: isBuffering ?? this.isBuffering,
    isIdle: isIdle ?? this.isIdle,
    position: position ?? this.position,
    duration: duration ?? this.duration,
    volume: volume ?? this.volume,
    muted: muted ?? this.muted,
    mediaTitle: mediaTitle ?? this.mediaTitle,
    idleReason: idleReason ?? this.idleReason,
  );
}
