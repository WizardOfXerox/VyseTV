package com.vyse.vyse_tv

import android.annotation.SuppressLint
import android.content.Context
import android.net.Uri
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.provider.BaseColumns
import android.util.Log
import androidx.tvprovider.media.tv.TvContractCompat
import androidx.tvprovider.media.tv.WatchNextProgram
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.util.concurrent.Executors

/**
 * VyseTV: Android TV Watch Next (Continue Watching) bridge on `vyse/watch_next`.
 *
 * Publishes, updates, and removes entries in Android TV's Watch Next content provider
 * (`content://android.media.tv/watch_next_program`) for launchers such as Projectivy and
 * stock Android TV / Google TV.
 *
 * Every ContentResolver operation runs on a dedicated single-threaded background executor and
 * is guarded against SecurityException / OEM firmware quirks so non-TV devices and unusual TV
 * ROMs safely no-op without ever crashing the app.
 */
@SuppressLint("RestrictedApi")
class WatchNextManager(context: Context) {
  private val appContext: Context = context.applicationContext
  private val mainHandler = Handler(Looper.getMainLooper())
  private var channel: MethodChannel? = null

  fun attach(messenger: BinaryMessenger) {
    channel?.setMethodCallHandler(null)
    channel = MethodChannel(messenger, CHANNEL).also { ch ->
      ch.setMethodCallHandler(::onMethodCall)
    }
  }

  fun dispose() {
    channel?.setMethodCallHandler(null)
    channel = null
  }

  private fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
    when (call.method) {
      "isSupported" -> runAsync(result) { isSupportedInternal() }
      "upsertWatchNext" -> {
        @Suppress("UNCHECKED_CAST")
        val payload = call.arguments as? Map<String, Any?>
        if (payload == null) {
          result.success(false)
          return
        }
        runAsync(result) { upsertWatchNextInternal(payload) }
      }
      "removeWatchNext" -> {
        val internalId = when (val arg = call.arguments) {
          is String -> arg
          is Map<*, *> -> arg["internalProviderId"] as? String
          else -> null
        }
        if (internalId.isNullOrBlank()) {
          result.success(false)
          return
        }
        runAsync(result) { removeWatchNextInternal(internalId) }
      }
      "clearAllWatchNext" -> runAsync(result) { clearAllWatchNextInternal() }
      "listWatchNextIds" -> runAsync(result) { listWatchNextIdsInternal() }
      else -> result.notImplemented()
    }
  }

  private fun <T> runAsync(result: MethodChannel.Result, block: () -> T) {
    executor.execute {
      val value = try {
        block()
      } catch (t: Throwable) {
        Log.w(TAG, "Watch Next operation failed: ${t.javaClass.simpleName}: ${t.message}")
        null
      }
      mainHandler.post {
        try {
          result.success(value)
        } catch (t: Throwable) {
          Log.w(TAG, "Failed to deliver Watch Next result: ${t.message}")
        }
      }
    }
  }

  private fun isSupportedInternal(): Boolean {
    if (Build.VERSION.SDK_INT < Build.VERSION_CODES.O) return false
    return try {
      appContext.packageManager.resolveContentProvider(TvContractCompat.AUTHORITY, 0) != null
    } catch (t: Throwable) {
      Log.w(TAG, "Unable to resolve TvProvider authority: ${t.message}")
      false
    }
  }

  private fun upsertWatchNextInternal(payload: Map<String, Any?>): Boolean {
    if (!isSupportedInternal()) return false
    val internalProviderId = (payload["internalProviderId"] as? String)?.trim()
    val title = (payload["title"] as? String)?.trim()
    val intentUriRaw = (payload["intentUri"] as? String)?.trim()
    if (internalProviderId.isNullOrEmpty() || title.isNullOrEmpty() || intentUriRaw.isNullOrEmpty()) {
      return false
    }

    val intentUri = parseUriOrNull(intentUriRaw) ?: return false
    val programType = when (payload["type"] as? String) {
      "movie" -> TvContractCompat.WatchNextPrograms.TYPE_MOVIE
      "tv_episode" -> TvContractCompat.WatchNextPrograms.TYPE_TV_EPISODE
      else -> TvContractCompat.WatchNextPrograms.TYPE_CLIP
    }
    val watchNextType = when (payload["watchNextType"] as? String) {
      "next" -> TvContractCompat.WatchNextPrograms.WATCH_NEXT_TYPE_NEXT
      else -> TvContractCompat.WatchNextPrograms.WATCH_NEXT_TYPE_CONTINUE
    }

    val episodeTitle = (payload["episodeTitle"] as? String)?.trim()?.takeIf { it.isNotEmpty() }
    val seasonNumber = (payload["seasonNumber"] as? Number)?.toInt()
    val episodeNumber = (payload["episodeNumber"] as? Number)?.toInt()
    val description = (payload["description"] as? String)?.trim()?.takeIf { it.isNotEmpty() }
    val posterArtUri = (payload["posterArtUri"] as? String)?.trim()?.let(::parseArtworkUriOrNull)
    val posterAspectRatio = when (payload["posterArtAspectRatio"] as? String) {
      "2_3" -> TvContractCompat.WatchNextPrograms.ASPECT_RATIO_2_3
      else -> TvContractCompat.WatchNextPrograms.ASPECT_RATIO_16_9
    }
    val durationMillis = (payload["durationMillis"] as? Number)?.toLong() ?: 0L
    val positionMillis = (payload["lastPlaybackPositionMillis"] as? Number)?.toLong()
    val engagementMillis = (payload["lastEngagementTimeUtcMillis"] as? Number)?.toLong()
      ?.takeIf { it > 0L }
      ?: System.currentTimeMillis()

    val builder = WatchNextProgram.Builder().apply {
      setInternalProviderId(internalProviderId)
      setType(programType)
      setWatchNextType(watchNextType)
      setTitle(title)
      setIntentUri(intentUri)
      setLastEngagementTimeUtcMillis(engagementMillis)
      if (episodeTitle != null) setEpisodeTitle(episodeTitle)
      if (seasonNumber != null && seasonNumber > 0) setSeasonNumber(seasonNumber)
      if (episodeNumber != null && episodeNumber > 0) setEpisodeNumber(episodeNumber)
      if (description != null) setDescription(description)
      if (posterArtUri != null) {
        setPosterArtUri(posterArtUri)
        setPosterArtAspectRatio(posterAspectRatio)
      }
      if (durationMillis > 0L) {
        val clampedDuration = durationMillis.coerceAtMost(Int.MAX_VALUE.toLong()).toInt()
        setDurationMillis(clampedDuration)
        if (watchNextType == TvContractCompat.WatchNextPrograms.WATCH_NEXT_TYPE_CONTINUE &&
          positionMillis != null &&
          positionMillis >= 0L
        ) {
          val clampedPosition = positionMillis.coerceIn(0L, clampedDuration.toLong()).toInt()
          setLastPlaybackPositionMillis(clampedPosition)
        }
      }
    }

    val values = builder.build().toContentValues()
    val resolver = appContext.contentResolver
    val matchingIds = findProgramRowIds(internalProviderId)
    return if (matchingIds.isNotEmpty()) {
      val primaryUri = TvContractCompat.buildWatchNextProgramUri(matchingIds.first())
      resolver.update(primaryUri, values, null, null)
      // Remove any stray duplicates for the same internalProviderId.
      for (duplicateId in matchingIds.drop(1)) {
        runCatching {
          resolver.delete(TvContractCompat.buildWatchNextProgramUri(duplicateId), null, null)
        }
      }
      true
    } else {
      resolver.insert(TvContractCompat.WatchNextPrograms.CONTENT_URI, values) != null
    }
  }

  private fun removeWatchNextInternal(internalProviderId: String): Boolean {
    if (!isSupportedInternal()) return false
    val resolver = appContext.contentResolver
    val matchingIds = findProgramRowIds(internalProviderId)
    var deleted = 0
    for (rowId in matchingIds) {
      deleted += resolver.delete(TvContractCompat.buildWatchNextProgramUri(rowId), null, null)
    }
    return deleted > 0
  }

  private fun clearAllWatchNextInternal(): Boolean {
    if (!isSupportedInternal()) return false
    val resolver = appContext.contentResolver
    val allRowIds = queryAllRowIds()
    for (rowId in allRowIds) {
      runCatching {
        resolver.delete(TvContractCompat.buildWatchNextProgramUri(rowId), null, null)
      }
    }
    return true
  }

  private fun listWatchNextIdsInternal(): List<String> {
    if (!isSupportedInternal()) return emptyList()
    val ids = LinkedHashSet<String>()
    val projection = arrayOf(
      BaseColumns._ID,
      TvContractCompat.WatchNextPrograms.COLUMN_INTERNAL_PROVIDER_ID,
    )
    // TvProvider forbids selection clauses on base WatchNextPrograms.CONTENT_URI for non-system
    // apps and automatically scopes queries to the calling package.
    appContext.contentResolver.query(
      TvContractCompat.WatchNextPrograms.CONTENT_URI,
      projection,
      null,
      null,
      null,
    )?.use { cursor ->
      val providerIdIndex = cursor.getColumnIndex(TvContractCompat.WatchNextPrograms.COLUMN_INTERNAL_PROVIDER_ID)
      if (providerIdIndex < 0) return emptyList()
      while (cursor.moveToNext()) {
        val providerId = cursor.getString(providerIdIndex)
        if (!providerId.isNullOrBlank()) ids.add(providerId)
      }
    }
    return ids.toList()
  }

  private fun findProgramRowIds(internalProviderId: String): List<Long> {
    val result = ArrayList<Long>()
    val projection = arrayOf(
      BaseColumns._ID,
      TvContractCompat.WatchNextPrograms.COLUMN_INTERNAL_PROVIDER_ID,
    )
    appContext.contentResolver.query(
      TvContractCompat.WatchNextPrograms.CONTENT_URI,
      projection,
      null,
      null,
      null,
    )?.use { cursor ->
      val idIndex = cursor.getColumnIndex(BaseColumns._ID)
      val providerIdIndex = cursor.getColumnIndex(TvContractCompat.WatchNextPrograms.COLUMN_INTERNAL_PROVIDER_ID)
      if (idIndex < 0 || providerIdIndex < 0) return emptyList()
      while (cursor.moveToNext()) {
        if (cursor.getString(providerIdIndex) == internalProviderId) {
          result.add(cursor.getLong(idIndex))
        }
      }
    }
    return result
  }

  private fun queryAllRowIds(): List<Long> {
    val result = ArrayList<Long>()
    val projection = arrayOf(BaseColumns._ID)
    appContext.contentResolver.query(
      TvContractCompat.WatchNextPrograms.CONTENT_URI,
      projection,
      null,
      null,
      null,
    )?.use { cursor ->
      val idIndex = cursor.getColumnIndex(BaseColumns._ID)
      if (idIndex < 0) return emptyList()
      while (cursor.moveToNext()) {
        result.add(cursor.getLong(idIndex))
      }
    }
    return result
  }

  private fun parseUriOrNull(raw: String): Uri? =
    try {
      Uri.parse(raw).takeIf { !it.scheme.isNullOrBlank() }
    } catch (_: Throwable) {
      null
    }

  private fun parseArtworkUriOrNull(raw: String): Uri? {
    val uri = parseUriOrNull(raw) ?: return null
    val scheme = uri.scheme?.lowercase() ?: return null
    return if (scheme == "http" || scheme == "https" || scheme == "content") uri else null
  }

  companion object {
    const val CHANNEL = "vyse/watch_next"
    private const val TAG = "VyseWatchNext"

    // Shared daemon single-thread executor so queued updates/removals on player exit or
    // activity stop finish in order off the main thread.
    private val executor = Executors.newSingleThreadExecutor { runnable ->
      Thread(runnable, "vyse-watch-next").apply { isDaemon = true }
    }
  }
}
