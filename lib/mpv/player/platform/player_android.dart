import 'package:collection/collection.dart';
import 'package:flutter/services.dart';

import '../../../data/app_settings.dart';
import '../../../data/net.dart' show EncryptedDns;
import '../../support/audio_channel_limit.dart';
import '../../support/player_settings.dart';
import '../../models.dart';
import '../player_base.dart';

/// Android implementation using ExoPlayer with ASS subtitle support via libass-android.
class PlayerAndroid extends PlayerBase {
  static const _methodChannel = MethodChannel('vyse/exo_player');
  static const _eventChannel = EventChannel('vyse/exo_player/events');

  String _bufferTier = 'auto';
  bool _tunnelingEnabled = false;
  String _dvConversionMode = 'auto';
  bool _audioNormalizationEnabled = false;
  bool _audioPassthroughEnabled = false;
  bool _downmixEnabled = false;
  int _downmixCenterBoostDb = 0;
  bool _downmixNormalize = true;
  Map<String, Object?>? _subtitleStyleArgs;

  /// Server-reported frame rate for the next item, or null when unknown.
  ///
  /// Rides on `open` rather than a standalone call because it is per-item and
  /// must be known before the native side settles tunneling for that item.
  double? _contentFrameRate;

  /// VyseTV: the app has a smaller quality of the next video to go to, should its picture be too
  /// big for this device's decoder (set as `vyse-lower-quality`, rides on `open`).
  bool _lowerQuality = false;

  /// The native plugin switched from ExoPlayer to its mpv fallback for this
  /// session. Sticky for the instance lifetime, mirroring the native flag
  /// (which resets only on initialize/dispose).
  bool _usingMpvFallback = false;

  bool get usingMpvFallback => _usingMpvFallback;

  // VyseTV (see Player.mpvCore, Player.addSubtitleFile).
  @override
  bool get mpvCore => _usingMpvFallback;

  // VyseTV: what the plugin said the hand-over was for (see Player.handOver).
  ({String kind, String reason})? _handOver;

  @override
  ({String kind, String reason})? get handOver => _usingMpvFallback ? _handOver : null;

  // VyseTV: and the rest of it (see Player.handOverFacts).
  Map<String, Object?>? _handOverFacts;

  @override
  Map<String, Object?>? get handOverFacts => _usingMpvFallback ? _handOverFacts : null;

  /// The plugin's own `addSubtitleTrack`: Media3 attaches the file and prepares the video again
  /// at the same spot (it only takes subtitle files when it prepares); the mpv fallback runs
  /// `sub-add`. With nothing open yet there is nothing to add it to: the file goes in with
  /// [open], as one of its `externalSubtitles`.
  @override
  Future<bool> addSubtitleFile(String uri, {String? title, String? language}) async {
    if (disposed) return false;
    if (!initialized) return true;
    await invoke('addSubtitleTrack', {'uri': uri, 'title': title, 'language': language, 'select': true});
    return true;
  }

  /// Subtitles are hidden through the player's visibility toggle. Sticky
  /// across media opens, like mpv's global `sub-visibility`, so an episode
  /// change cannot put them back on screen.
  bool _subtitlesHidden = false;

  /// Track that un-hiding restores: whatever was selected when subtitles were
  /// hidden, then whatever was selected for the current media while hidden.
  String? _hiddenSubtitleTrackId;

  @override
  MethodChannel get methodChannel => _methodChannel;

  @override
  EventChannel get eventChannel => _eventChannel;

  @override
  String get logPrefix => 'ExoPlayer';

  @override
  String get playerType => 'exoplayer';

  // ExoPlayerPlugin no-ops a dispose whose instanceId is not the core's
  // creator, so a timed-out ownership wait may still force-dispose.
  @override
  bool get nativeDisposeIsStaleGuarded => true;

  @override
  bool get supportsSecondarySubtitles => false;

  // The fallback runs mpv over MediaCodec — the same display-switch decoder
  // constraint as PlayerNative on Android. The whole startup-gate chain
  // (setVideoFrameRate, playback-restart, seek/drop-buffers refresh,
  // open-paused) already routes per-core natively.
  @override
  bool get needsDecoderRefreshAfterDisplaySwitch => _usingMpvFallback;

  @override
  bool get detectsFpsAfterRender => true;

  @override
  bool get providesNativeStats => true;

  @override
  bool get audioPassthroughActive => _audioPassthroughEnabled;

  @override
  void handlePlayerEvent(String name, Map? data) {
    if (name == 'backend-switched') {
      // Native player switched from ExoPlayer to MPV due to unsupported format.
      // Clear stale ExoPlayer tracks so applyTrackSelectionWhenReady waits for
      // mpv's track-list instead of immediately applying with ExoPlayer IDs.
      final wasUsingMpvFallback = _usingMpvFallback;
      _usingMpvFallback = true;
      // VyseTV
      final kind = data?['kind'], reason = data?['reason'];
      _handOver = (kind: kind is String && kind.isNotEmpty ? kind : 'error', reason: reason is String ? reason : '');
      final stats = data?['stats'];
      _handOverFacts = {
        'detail': data?['detail'] is String ? data!['detail'] : '',
        'afterMs': data?['afterMs'] is num ? (data!['afterMs'] as num).toInt() : null,
        'stats': stats is Map ? stats.cast<String, Object?>() : const <String, Object?>{},
      };
      if (!wasUsingMpvFallback) {
        clearTracks();
      }
      backendSwitchedController.add(null);
      return;
    }

    super.handlePlayerEvent(name, data);
  }

  // Memoizes the in-flight init Future so concurrent callers share one
  // `invoke('initialize')`. ExoPlayer's native handleInitialize is
  // synchronous and would mask a Dart-side race anyway, but we mirror the
  // pattern from PlayerNative for consistency and to avoid a partial-init
  // hole if any observeProperty call throws.
  Future<void>? _initFuture;
  double _requestedRate = 1.0;

  Future<void> _ensureInitialized() async {
    if (initialized) return;
    return _initFuture ??= _doInitialize();
  }

  Future<void> _doInitialize() async {
    try {
      final result = await invoke<bool>('initialize', {
        'instanceId': nativeInstanceId,
        'bufferTier': _bufferTier,
        'tunnelingEnabled': _tunnelingEnabled,
        'dvConversionMode': _dvConversionMode,
        'audioPassthroughEnabled': _audioPassthroughEnabled,
        // Cheap (32-bit) TV boxes run the hardware video path a frame behind a GL
        // subtitle overlay; render the ASS one frame earlier there to realign.
        'assVideoLatencyFrames': PlayerSettings.lowEndHardware ? 1 : 0,
        // libass overlay raster scale from the "Render Resolution" subtitle setting
        // (Full / ¾ / ½ / ⅓ / ¼); < 1 trades sharpness for throughput on slow GPUs.
        'subtitleRenderScale': PlayerSettings.subtitleRenderResolution.androidRenderScale,
      });
      if (disposed) throw StateError('Player was disposed during initialization');
      if (result != true) {
        throw const PlayerInitializationException();
      }
      // VyseTV: whether a video Media3 can't play may go to mpv (the plugin outlives a player)
      await invoke('setAllowMpvFallback', {'allow': _allowMpvFallback});
      // VyseTV: how Media3 decodes video (Settings > Playback > Video decoding; said again at
      // each open, so a change applies from the next video)
      await _sayVideoDecoding();
      await _sayDns();

      // Register property observers before flipping `initialized` so partial
      // failures don't leave us in a half-initialized state that the memoized
      // future would falsely treat as ready.
      await observeCoreProperties(trackListFormat: 'string');
      await observeProperty('demuxer-cache-time', 'double');
      if (disposed) throw StateError('Player was disposed during initialization');

      // These settings can be queued before any operation initializes the
      // native core. Apply the latest requested values now so ExoPlayer and
      // the already-queued mpv fallback properties start in the same state.
      // VyseTV: the mpv this player hands a video to (when Media3 can't play it) decodes in
      // hardware, as the mpv engine does (PlayerNative asks for it once its core is up). The
      // plugin queues mpv properties and replays them on that core; with nothing queued it
      // decoded in software, and a 4K film there was a few frames a second on a TV.
      await invoke('setMpvProperty', {'name': 'hwdec', 'value': 'mediacodec,mediacodec-copy'});
      await invoke('setAudioNormalization', {'enabled': _audioNormalizationEnabled});
      await invoke('setAudioDownmix', {
        'enabled': _downmixEnabled,
        'centerBoostDb': _downmixCenterBoostDb,
        'normalize': _downmixNormalize,
      });
      if (_requestedRate != 1.0) {
        await invoke('setRate', {'rate': _requestedRate});
      }
      if (_subtitleStyleArgs != null) {
        await invoke('setSubtitleStyle', _subtitleStyleArgs);
      }
      if (disposed) throw StateError('Player was disposed during initialization');

      initialized = true;
    } catch (e) {
      _initFuture = null;
      if (!disposed) errorController.add(PlayerError(e.toString(), cause: PlayerError.playerInitFailed));
      rethrow;
    }
  }

  // A setting requested before the core is up is applied by _doInitialize from
  // the stored fields; one requested while an init is in flight has to be
  // replayed afterwards, but only if no newer request superseded it.
  Future<void> _applyWhenInitialized(Future<void> Function() apply, bool Function() stillRequested) async {
    final initFuture = _initFuture;
    if (initialized) {
      await apply();
    } else if (initFuture != null) {
      await initFuture;
      if (!disposed && initialized && stillRequested()) {
        await apply();
      }
    }
  }

  @override
  Future<void> open(
    Media media, {
    bool play = true,
    bool isLive = false,
    List<SubtitleTrack>? externalSubtitles,
    Duration? timelineDuration,
    Duration timelineOffset = Duration.zero,
  }) async {
    if (disposed) return;
    await _ensureInitialized();
    await _sayVideoDecoding();
    await _sayDns();
    final startPosition = media.start ?? timelineOffset;
    final previousState = state;
    final previousPosition = currentPosition;
    final previousTimelineDuration = configuredTimelineDuration;
    final previousTimelineOffset = this.timelineOffset;
    final previousExternalSubtitleMetadata = snapshotExternalSubtitleMetadata();
    configureTimeline(duration: timelineDuration, offset: timelineOffset);
    final sourceStart = sourcePositionFor(startPosition);
    final hasStartPosition = media.start != null && sourceStart > Duration.zero;
    clearTracks();
    setExternalSubtitleMetadata(externalSubtitles);
    resetPlaybackProgress(startPosition);
    setSeekable(false);

    try {
      // Show the video layer
      await setVisible(true);

      await invoke('open', {
        'uri': media.uri,
        'headers': media.headers,
        'startPositionMs': sourceStart.inMilliseconds,
        'hasStartPosition': hasStartPosition,
        'autoPlay': play,
        'isLive': isLive,
        if (_contentFrameRate != null) 'contentFrameRate': _contentFrameRate,
        if (_lowerQuality) 'lowerQuality': true,
        if (externalSubtitles != null && externalSubtitles.isNotEmpty)
          'externalSubtitles': externalSubtitles
              .where((s) => s.uri?.isNotEmpty == true)
              .map(
                (s) => {
                  'uri': s.uri,
                  'title': s.title,
                  'language': s.language,
                  'codec': s.codec,
                  'isDefault': s.isDefault,
                  'isForced': s.isForced,
                  'isContainer': s.isContainer,
                },
              )
              .toList(),
      });
    } catch (_) {
      if (!disposed) {
        configureTimeline(duration: previousTimelineDuration, offset: previousTimelineOffset);
        restorePlaybackProgress(previousState, position: previousPosition);
        restoreTracks(previousState);
        restoreExternalSubtitleMetadata(previousExternalSubtitleMetadata);
        setSeekable(previousState.seekable);
      }
      rethrow;
    }
  }

  @override
  Future<void> play() async {
    await invoke('play');
  }

  @override
  Future<void> pause() async {
    await invoke('pause');
  }

  @override
  Future<void> stop() async {
    if (disposed || !initialized) return;
    await invoke('stop');
    setSeekable(false);
    await setVisible(false);
  }

  @override
  Future<void> seek(Duration position) async {
    await runSeek(position, () => invoke('seek', {'positionMs': sourcePositionFor(position).inMilliseconds}));
  }

  @override
  Future<void> selectAudioTrack(AudioTrack track) async {
    await invoke('selectAudioTrack', {'trackId': track.id});
  }

  /// ExoPlayer has no renderer-level subtitle visibility switch, so hiding is
  /// implemented as deselection (see [setProperty]'s `sub-visibility` case).
  /// A selection arriving while subtitles are hidden — the automatic pass
  /// after an episode change, or a manual pick — becomes what un-hiding
  /// restores instead of putting subtitles back on screen, matching how mpv's
  /// global `sub-visibility` keeps hiding across files (#1779).
  @override
  Future<void> selectSubtitleTrack(SubtitleTrack track) async {
    if (_subtitlesHidden) {
      _hiddenSubtitleTrackId = track.id == SubtitleTrack.off.id ? null : track.id;
      return _selectSubtitleTrackNatively(SubtitleTrack.off);
    }
    return _selectSubtitleTrackNatively(track);
  }

  Future<void> _selectSubtitleTrackNatively(SubtitleTrack track) async {
    await invoke('selectSubtitleTrack', {'trackId': track.id});
  }

  @override
  Future<void> setVolume(double volume) async {
    await invoke('setVolume', {'volume': volume});
    if (!disposed) setVolumeState(volume);
  }

  @override
  Future<void> setRate(double rate) async {
    _requestedRate = rate;
    if (initialized) {
      await invoke('setRate', {'rate': rate});
    }
    // The ExoPlayer core emits no `speed` property, so the mirror below is the
    // only thing that lands the rate in PlayerState — same shape as setVolume.
    if (!disposed) setRateState(rate);
  }

  @override
  Future<void> setProperty(String name, String value) async {
    if (disposed) return;
    switch (name) {
      case 'pause':
        if (value == 'yes') {
          await pause();
        } else {
          await play();
        }
        break;
      case 'volume':
        await setVolume(double.tryParse(value) ?? 100);
        break;
      case 'speed':
        await setRate(double.tryParse(value) ?? 1.0);
        break;
      // Not an mpv property. mpv read-ahead is owned by the mpv.conf editor; this tier is
      // a named ExoPlayer read-ahead depth rather than a duration because the byte cap can
      // bind first (#1816).
      case 'exo-buffer-tier':
        _bufferTier = value;
        break;
      case 'tunneled-playback':
        _tunnelingEnabled = value != 'no';
        break;
      // VyseTV: see _lowerQuality
      case 'vyse-lower-quality':
        _lowerQuality = value == 'yes';
        break;
      case 'content-frame-rate':
        final fps = double.tryParse(value);
        _contentFrameRate = fps != null && fps > 0 ? fps : null;
        break;
      case 'dv-conversion-mode':
        _dvConversionMode = value;
        await _applyWhenInitialized(
          () => invoke('setDvConversionMode', {'mode': value}),
          () => _dvConversionMode == value,
        );
        break;
      case 'sub-visibility':
        if (value == 'no') {
          if (_subtitlesHidden) break;
          _subtitlesHidden = true;
          final current = state.track.subtitle;
          _hiddenSubtitleTrackId = current != null && current.id != SubtitleTrack.off.id ? current.id : null;
          if (_hiddenSubtitleTrackId != null) {
            await _selectSubtitleTrackNatively(SubtitleTrack.off);
          }
        } else {
          if (!_subtitlesHidden) break;
          _subtitlesHidden = false;
          final storedId = _hiddenSubtitleTrackId;
          _hiddenSubtitleTrackId = null;
          final track = storedId == null ? null : state.tracks.subtitle.firstWhereOrNull((t) => t.id == storedId);
          if (track != null) {
            await _selectSubtitleTrackNatively(track);
          }
        }
        break;
      default:
        await invoke('setMpvProperty', {'name': name, 'value': value});
    }
  }

  @override
  Future<void> setAudioNormalization(bool enabled) async {
    if (disposed) return;
    _audioNormalizationEnabled = enabled;
    await _applyWhenInitialized(
      () => invoke('setAudioNormalization', {'enabled': enabled}),
      () => _audioNormalizationEnabled == enabled,
    );
    // Keep mpv's normalization `af` flowing through setMpvProperty so the
    // plugin's pendingMpvProperties replay normalizes if exo falls back to mpv.
    await super.setAudioNormalization(enabled);
  }

  @override
  Future<void> setAudioChannelLimit(
    AudioChannelLimit limit, {
    required int centerBoostDb,
    required bool normalize,
  }) async {
    if (disposed) return;
    final effective = limit.onExoPlayer;
    final enabled = effective == AudioChannelLimit.stereo;
    _downmixEnabled = enabled;
    _downmixCenterBoostDb = centerBoostDb;
    _downmixNormalize = normalize;
    await _applyWhenInitialized(
      () => invoke('setAudioDownmix', {'enabled': enabled, 'centerBoostDb': centerBoostDb, 'normalize': normalize}),
      () => _downmixEnabled == enabled && _downmixCenterBoostDb == centerBoostDb && _downmixNormalize == normalize,
    );
    // Keep the mpv properties flowing through setMpvProperty so the plugin's
    // pendingMpvProperties replay applies the same limit if exo falls back to
    // mpv mid-session.
    await super.setAudioChannelLimit(effective, centerBoostDb: centerBoostDb, normalize: normalize);
  }

  @override
  Future<void> setAudioPassthrough(bool enabled) async {
    if (disposed) return;
    _audioPassthroughEnabled = enabled;
    await _applyWhenInitialized(
      () => invoke('setAudioPassthrough', {'enabled': enabled}),
      () => _audioPassthroughEnabled == enabled,
    );
    // Deliberately no 'audio-spdif' write: unlike normalization and downmix, the
    // mpv value is not this list. mpv force-passthroughs every codec named there
    // with no decode fallback, so the plugin derives it from the audio route when
    // the fallback core starts. Queuing the raw list here would overwrite it and
    // strand TrueHD/DTS-HD on sinks that cannot bitstream them (#1703).
  }

  @override
  Future<String?> getProperty(String name) async {
    if (disposed) return null;
    switch (name) {
      case 'pause':
        return state.playing ? 'no' : 'yes';
      case 'volume':
        return state.volume.toString();
      case 'speed':
        return state.rate.toString();
      case 'time-pos':
        return (state.position.inMilliseconds / 1000.0).toString();
      case 'duration':
        return (state.duration.inMilliseconds / 1000.0).toString();
      case 'seekable':
        return state.seekable ? 'yes' : 'no';
      case 'dv-conversion-mode':
        final stats = await getStats();
        final mode = stats['dvConversionDebugMode'];
        return mode?.toString().toLowerCase();
      // ExoPlayer detects the rate from rendered frames (`videoFps`); its mpv
      // fallback core reports mpv's own keys. Neither is observable, so the
      // display-matching read goes through one stats round trip.
      case 'container-fps':
        final stats = await getStats();
        final fps = stats['container-fps'] ?? stats['videoFps'];
        return fps?.toString();
      case 'estimated-vf-fps':
      case 'deinterlace-active':
      case 'ivtc-active':
        final stats = await getStats();
        return stats[name]?.toString();
      case 'width':
      case 'dwidth':
        final stats = await getStats();
        final width = stats['videoWidth'];
        return width?.toString();
      case 'height':
      case 'dheight':
        final stats = await getStats();
        final height = stats['videoHeight'];
        return height?.toString();
      default:
        return null;
    }
  }

  @override
  Future<Map<String, dynamic>> getStats() async {
    if (disposed) return {};
    try {
      final result = await invoke<Map>('getStats');
      return Map<String, dynamic>.from(result ?? {});
    } catch (e) {
      return {};
    }
  }

  @override
  Future<String> runtimePlayerType() async {
    if (disposed) return 'unknown';
    try {
      final result = await invoke<String>('getPlayerType');
      return result ?? 'unknown';
    } catch (e) {
      return 'unknown';
    }
  }

  /// Raw mpv commands don't apply to the ExoPlayer backend. Every command
  /// dispatched through the [Player] interface ('change-list', 'drop-buffers',
  /// 'sub-seek', 'screenshot') targets an mpv core and has always been a
  /// silent no-op here — including in the native MPV fallback mode.
  @override
  // ignore: no-empty-block - deliberate no-op, mpv commands target the mpv backend
  Future<void> command(List<String> args) async {}

  /// Apply subtitle styling to the native ExoPlayer layer.
  ///
  /// For non-ASS subtitles, applies CaptionStyleCompat (color, border, background).
  /// For ASS subtitles, applies font scale via libass setFontScale().
  @override
  Future<void> setSubtitleStyle({
    required double fontSize,
    required String textColor,
    required double borderSize,
    required String borderColor,
    required String bgColor,
    required int bgOpacity,
    int subtitlePosition = 100,
    bool bold = false,
    bool italic = false,
    bool anchorToScreen = false,
  }) async {
    if (disposed) return;
    final args = <String, Object?>{
      'fontSize': fontSize,
      'textColor': textColor,
      'borderSize': borderSize,
      'borderColor': borderColor,
      'bgColor': bgColor,
      'bgOpacity': bgOpacity,
      'subtitlePosition': subtitlePosition,
      'bold': bold,
      'italic': italic,
      'anchorToScreen': anchorToScreen,
    };
    _subtitleStyleArgs = args;
    await _applyWhenInitialized(() => invoke('setSubtitleStyle', args), () => identical(_subtitleStyleArgs, args));
  }

  /// Apply the box-fit mode to the native ExoPlayer layer.
  /// Maps to AspectRatioFrameLayout resize mode: 0=FIT, 1=ZOOM, 2=FILL.
  @override
  Future<void> setBoxFitMode(int mode) async {
    if (disposed || !initialized) return;
    await invoke('setBoxFitMode', {'mode': mode});
  }

  // VyseTV: whether a video Media3 can't play is handed to mpv (Settings > Playback). Told to the
  // native side as it starts and whenever it changes.
  bool _allowMpvFallback = true;

  String? _saidDecoding;

  /// Tells the plugin how Media3 is to decode video, when that changed since it was last told.
  Future<void> _sayVideoDecoding() async {
    final mode = AppSettings.videoDecoding.value;
    if (mode == _saidDecoding || disposed) return;
    try {
      await invoke('setVideoDecoding', {'mode': mode});
      _saidDecoding = mode;
    } catch (_) {
      // (an older plugin without it: it decodes as it always did)
    }
  }

  // (the plugin's, like the plugin, is one for the app: it starts with none)
  static String _saidDns = '';

  /// Tells the plugin which DNS-over-HTTPS server Media3 looks a video's host up with ('': the
  /// network's own DNS; Settings > Playback > Network > Encrypted DNS), when that changed since
  /// it was last told. Said at each open, so a change applies from the next video.
  Future<void> _sayDns() async {
    final url = EncryptedDns.server?.toString() ?? '';
    if (url == _saidDns || disposed) return;
    try {
      await invoke('setEncryptedDns', {'url': url});
      _saidDns = url;
    } catch (_) {
      // (an older plugin without it: the network's DNS, as before)
    }
  }

  @override
  Future<void> setAllowMpvFallback(bool allow) async {
    _allowMpvFallback = allow;
    if (disposed || !initialized) return;
    await invoke('setAllowMpvFallback', {'allow': allow});
  }

  /// Apply custom zoom to the native ExoPlayer layer.
  @override
  Future<void> setVideoZoom(double scale) async {
    if (disposed || !initialized) return;
    await invoke('setVideoZoom', {'scale': scale});
  }

  @override
  Future<bool> setVideoFrameRate(
    double fps,
    int durationMs, {
    int extraDelayMs = 0,
    int videoWidth = 0,
    int videoHeight = 0,
    bool matchResolution = false,
  }) async {
    if (disposed || !initialized) return false;
    final result = await invoke<bool>('setVideoFrameRate', {
      'fps': fps,
      'duration': durationMs,
      'extraDelayMs': extraDelayMs,
      'videoWidth': videoWidth,
      'videoHeight': videoHeight,
      'matchResolution': matchResolution,
    });
    return result ?? false;
  }

  @override
  Future<void> clearVideoFrameRate() async {
    if (disposed || !initialized) return;
    await invoke('clearVideoFrameRate');
  }

  @override
  Future<void> updateFrame() async {
    if (disposed || !initialized) return;
    await invoke('updateFrame');
  }

  @override
  Future<bool> requestAudioFocus() async {
    if (disposed) return false;
    await _ensureInitialized();
    return await invoke<bool>('requestAudioFocus') ?? false;
  }

  @override
  Future<void> abandonAudioFocus() async {
    if (disposed || !initialized) return;
    await invoke('abandonAudioFocus');
  }

  @override
  Future<void> setLogLevel(String level) async {
    if (disposed) return;
    await invoke('setLogLevel', {'level': level});
  }
}
