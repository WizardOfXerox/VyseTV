package com.vyse.player.exoplayer

import android.content.Context
import androidx.annotation.OptIn
import androidx.media3.common.C
import androidx.media3.common.Format
import androidx.media3.common.MimeTypes
import androidx.media3.common.Tracks
import androidx.media3.common.util.UnstableApi
import androidx.media3.common.util.Util
import androidx.media3.exoplayer.mediacodec.MediaCodecInfo
import androidx.media3.exoplayer.mediacodec.MediaCodecUtil
import java.util.Locale

/**
 * VyseTV addition (not in upstream).
 *
 * What this device's video decoders say about a picture, in words a tester's photo of the report
 * card can carry: Media3's verdict on each video track of the stream (handled, beyond what the
 * decoder lists, not supported), and what the decoders for its codec take (their largest size,
 * whether they list its profile and level).
 *
 * A tester's "4K won't play" used to leave nothing to go on: whether the TV's decoder had refused
 * the 4K picture, or the link had. And the app asks it before playing ([verdict]), so a 4K quality
 * no decoder here takes at that size is left out of the Quality menu.
 */
@OptIn(UnstableApi::class)
object VideoDecodeCheck {

  /** 1080p, with the 8 lines a codec rounds 1080 up to, and the width of a 1080p picture. */
  private const val HD_LINES = 1088
  private const val HD_WIDTH = 1920

  /** The most tracks the report names (an adaptive stream may list a dozen). */
  private const val MAX_TRACKS = 6

  /** Bigger than 1080p (a 1440p or 4K picture): the size TVs' decoders differ about. */
  fun biggerThanHd(format: Format?): Boolean {
    if (format == null) return false
    val w = format.width
    val h = format.height
    if (w <= 0 || h <= 0) return false
    // (a picture on its side counts by its longer edge)
    return maxOf(w, h) > HD_WIDTH + 128 || minOf(w, h) > HD_LINES
  }

  /** One line per video track: its size, codec and rate, Media3's verdict, and which is playing. */
  fun trackLines(tracks: Tracks): String? {
    val lines = mutableListOf<String>()
    for (group in tracks.groups) {
      if (group.type != C.TRACK_TYPE_VIDEO) continue
      for (i in 0 until group.length) {
        if (lines.size >= MAX_TRACKS) break
        val f = group.getTrackFormat(i)
        val support = runCatching { group.getTrackSupport(i) }.getOrDefault(-1)
        val playing = group.isTrackSelected(i)
        lines += "${describe(f)}: ${supportWords(support)}${if (playing) " (playing)" else ""}"
      }
    }
    return lines.takeIf { it.isNotEmpty() }?.joinToString("\n")
  }

  /** Media3's verdict on a track (C.FORMAT_*), in plain words, with its own name for it. */
  fun supportWords(support: Int): String = when (support) {
    C.FORMAT_HANDLED -> "the decoder takes it"
    C.FORMAT_EXCEEDS_CAPABILITIES -> "beyond what the decoder lists (EXCEEDS_CAPABILITIES)"
    C.FORMAT_UNSUPPORTED_SUBTYPE -> "no decoder for this codec (UNSUPPORTED_SUBTYPE)"
    C.FORMAT_UNSUPPORTED_DRM -> "protected, not playable here (UNSUPPORTED_DRM)"
    C.FORMAT_UNSUPPORTED_TYPE -> "not supported (UNSUPPORTED_TYPE)"
    else -> runCatching { Util.getFormatSupportString(support) }.getOrDefault("not known")
  }

  /** "3840×2160 avc1.640033 23.976 fps", as much of it as the stream says. */
  fun describe(f: Format): String = listOfNotNull(
    if (f.width > 0 && f.height > 0) "${f.width}×${f.height}" else null,
    f.codecs?.takeIf { it.isNotBlank() } ?: f.sampleMimeType,
    f.frameRate.takeIf { it > 0f }?.let { "${String.format(Locale.US, "%.3f", it).trimEnd('0').trimEnd('.')} fps" }
  ).joinToString(" ").ifEmpty { "video" }

  /**
   * What the decoders for [format]'s codec say about it, the hardware ones first, up to three:
   * "c2.amlogic.avc.decoder: up to 4096×2176, takes it" or "…, not its profile or level".
   */
  fun decoderLimit(context: Context, format: Format?): String? {
    if (format == null) return null
    val mime = format.sampleMimeType ?: return null
    if (!MimeTypes.isVideo(mime)) return null
    return runCatching {
      val decoders = decodersFor(format)
      if (decoders.isEmpty()) return@runCatching "No decoder on this device for $mime"
      decoders.take(3).joinToString("\n") { info ->
        val caps = info.capabilities?.videoCapabilities
        val max = caps?.let { "up to ${it.supportedWidths.upper}×${it.supportedHeights.upper}" }
        val words = when (judge(context, info, format)) {
          Judgement.TAKES -> "takes it"
          Judgement.NOT_THIS_LEVEL -> "not its profile or level"
          Judgement.NOT_THIS_SIZE -> "not at this size or rate"
        }
        listOfNotNull("${info.name}${if (info.softwareOnly) " (software)" else ""}", max, words).joinToString(", ")
      }
    }.getOrNull()
  }

  private enum class Judgement { TAKES, NOT_THIS_LEVEL, NOT_THIS_SIZE }

  private fun judge(context: Context, info: MediaCodecInfo, format: Format): Judgement {
    if (runCatching { info.isFormatSupported(context, format) }.getOrDefault(false)) return Judgement.TAKES
    val w = format.width
    val h = format.height
    if (w <= 0 || h <= 0) return Judgement.NOT_THIS_LEVEL
    val rate = if (format.frameRate > 0f) format.frameRate.toDouble() else Format.NO_VALUE.toDouble()
    val sized = runCatching { info.isVideoSizeAndRateSupported(w, h, rate) }.getOrDefault(true)
    return if (sized) Judgement.NOT_THIS_LEVEL else Judgement.NOT_THIS_SIZE
  }

  /** The device's decoders for [format], hardware first (Dolby Vision: its base layer's too). */
  private fun decodersFor(format: Format): List<MediaCodecInfo> {
    val mime = format.sampleMimeType ?: return emptyList()
    val alternative = MediaCodecUtil.getAlternativeCodecMimeType(format)
    val all = MediaCodecUtil.getDecoderInfos(mime, false, false) +
      (if (alternative != null) MediaCodecUtil.getDecoderInfos(alternative, false, false) else emptyList())
    return all.sortedBy { if (it.hardwareAccelerated) 0 else 1 }
  }

  /**
   * Whether a stream's quality, as its playlist describes it ([codecs] as in CODECS, which may
   * name the sound too; its size and rate), can be decoded here:
   *  - "yes": a decoder takes it as it is;
   *  - "level": a decoder takes the size, but none lists its profile and level (TVs under-report
   *    those: Media3 still tries it, so it is kept, and marked);
   *  - "no": no decoder for the codec, or none at that size and rate (it is left out);
   *  - "unknown": the playlist does not say enough, or the device could not be asked.
   */
  fun verdict(context: Context, codecs: String?, width: Int, height: Int, frameRate: Double): String {
    if (width <= 0 || height <= 0) return "unknown"
    val video = codecs?.let { Util.getCodecsOfType(it, C.TRACK_TYPE_VIDEO) }?.takeIf { it.isNotBlank() } ?: return "unknown"
    val mime = MimeTypes.getVideoMediaMimeType(video) ?: return "unknown"
    val format = Format.Builder()
      .setSampleMimeType(mime)
      .setCodecs(video)
      .setWidth(width)
      .setHeight(height)
      .setFrameRate(if (frameRate > 0) frameRate.toFloat() else Format.NO_VALUE.toFloat())
      .build()
    return runCatching {
      val decoders = decodersFor(format)
      if (decoders.isEmpty()) return@runCatching "no"
      val judged = decoders.map { judge(context, it, format) }
      when {
        judged.any { it == Judgement.TAKES } -> "yes"
        judged.any { it == Judgement.NOT_THIS_LEVEL } -> "level"
        else -> "no"
      }
    }.getOrDefault("unknown")
  }

  /** Whether this device has at least one hardware-accelerated decoder for [mime] (e.g. `video/av01`). */
  fun hasHardwareDecoder(mime: String): Boolean = runCatching {
    MediaCodecUtil.getDecoderInfos(mime, false, false).any { it.hardwareAccelerated && !it.softwareOnly }
  }.getOrDefault(false)
}
