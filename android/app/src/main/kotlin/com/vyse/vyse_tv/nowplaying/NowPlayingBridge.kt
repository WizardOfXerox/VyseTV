package com.vyse.vyse_tv.nowplaying

import android.Manifest
import android.app.Activity
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.os.SystemClock
import android.util.Log
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel
import java.lang.ref.WeakReference

/**
 * VyseTV: music and audiobooks on a phone or tablet, as Android shows them outside the app: the
 * media notification, the lock screen, headset, Bluetooth, car and watch buttons, and playing on
 * with the screen off or the app closed (NowPlayingService).
 *
 * Dart says what plays (lib/data/playback/now_playing.dart, on the channel `vyse/now_playing`);
 * what is pressed outside the app comes back to Dart as a command. The players themselves (mpv)
 * stay where they are, in the app: this only describes them to Android and passes on its
 * buttons. Never on a TV.
 */
object NowPlayingBridge {
  private const val TAG = "VyseNowPlaying"
  const val CHANNEL = "vyse/now_playing"

  /** One entry of what plays: a song of the queue, or a chapter of the book. */
  data class Item(val id: String, val title: String, val artist: String, val album: String, val art: String?, val durationMs: Long)

  /** What plays, as Dart said it last. */
  data class State(
    val kind: String, // "music" or "book"
    val items: List<Item>,
    val index: Int,
    val playing: Boolean, // playing, or about to (a song being looked up, a chapter opening)
    val buffering: Boolean,
    val ended: Boolean,
    val positionMs: Long,
    val positionAt: Long, // when [positionMs] was so (SystemClock.elapsedRealtime)
    val durationMs: Long,
    val speed: Float,
    val canNext: Boolean,
    val canPrevious: Boolean,
    val liked: Boolean?, // a song: in your likes (null: not a song)
    val repeat: Int, // Player.REPEAT_MODE_*
    val shuffle: Boolean,
    val error: String?,
  ) {
    val current: Item? get() = items.getOrNull(index)
  }

  private val main = Handler(Looper.getMainLooper())

  @Volatile var state: State? = null
    private set

  private var channel: MethodChannel? = null
  private var appContext: Context? = null
  private var activityRef: WeakReference<Activity>? = null
  private var askedNotificationPermission = false

  /** The service, while it runs. */
  @Volatile var service: NowPlayingService? = null

  /** The engine of the app's Dart was handed this one to talk on (MainActivity). */
  fun attach(messenger: BinaryMessenger, context: Context) {
    appContext = context.applicationContext
    activityRef = if (context is Activity) WeakReference(context) else null
    channel = MethodChannel(messenger, CHANNEL).also { ch ->
      ch.setMethodCallHandler { call, result ->
        when (call.method) {
          "update" -> {
            @Suppress("UNCHECKED_CAST")
            apply(call.arguments as? Map<String, Any?> ?: emptyMap())
            result.success(null)
          }
          "clear" -> {
            clear()
            result.success(null)
          }
          else -> result.notImplemented()
        }
      }
    }
  }

  /** Whether something plays or is paused with a notification up: the app's Dart is needed. */
  val active: Boolean get() = state != null

  /** A command for the app's Dart: what was pressed outside the app. */
  fun send(method: String, argument: Any? = null) {
    main.post {
      val ch = channel
      if (ch == null) {
        Log.w(TAG, "no app to send $method to")
        return@post
      }
      ch.invokeMethod(method, argument)
    }
  }

  /** What is shown takes a change asked for outside the app at once; the app confirms it a
   *  moment later. (From where the song is now, not where it was last said to be.) */
  fun optimistic(change: (State) -> State) {
    val s = state ?: return
    state = change(s.copy(positionMs = NowPlayingPlayer.currentPositionMs(s), positionAt = SystemClock.elapsedRealtime()))
  }

  private fun apply(m: Map<String, Any?>) {
    val before = state
    @Suppress("UNCHECKED_CAST")
    val items = (m["items"] as? List<Map<String, Any?>>)?.map { i ->
      Item(
        id = i["id"] as? String ?: "",
        title = i["title"] as? String ?: "",
        artist = i["artist"] as? String ?: "",
        album = i["album"] as? String ?: "",
        art = (i["art"] as? String)?.takeIf { it.isNotBlank() },
        durationMs = (i["durationMs"] as? Number)?.toLong() ?: 0L,
      )
    } ?: before?.items ?: emptyList()
    val s = State(
      kind = m["kind"] as? String ?: "music",
      items = items,
      index = (m["index"] as? Number)?.toInt() ?: 0,
      playing = m["playing"] as? Boolean ?: false,
      buffering = m["buffering"] as? Boolean ?: false,
      ended = m["ended"] as? Boolean ?: false,
      positionMs = (m["positionMs"] as? Number)?.toLong() ?: 0L,
      positionAt = SystemClock.elapsedRealtime(),
      durationMs = (m["durationMs"] as? Number)?.toLong() ?: 0L,
      speed = (m["speed"] as? Number)?.toFloat() ?: 1f,
      canNext = m["canNext"] as? Boolean ?: false,
      canPrevious = m["canPrevious"] as? Boolean ?: true,
      liked = m["liked"] as? Boolean,
      repeat = (m["repeat"] as? Number)?.toInt() ?: 0,
      shuffle = m["shuffle"] as? Boolean ?: false,
      error = m["error"] as? String,
    )
    if (s.items.isEmpty()) {
      clear()
      return
    }
    state = s
    val running = service
    if (running != null) {
      running.refresh()
    } else {
      start()
    }
  }

  private fun start() {
    val context = appContext ?: return
    maybeRequestNotificationPermission(context)
    try {
      // A plain start, never startForegroundService: that promises Android a notification within
      // seconds, which Media3 only posts once it sees the session playing, so a song still loading
      // (or paused at once) had Android close the whole app (1.1.0, ForegroundServiceDidNotStart-
      // InTimeException). Media3 makes the service a foreground one itself when it plays.
      context.startService(Intent(context, NowPlayingService::class.java))
    } catch (e: Exception) {
      // (Android lets an app start a service from the foreground only: from the background it
      // is started by the system when one of its buttons is pressed)
      Log.w(TAG, "the media service could not start now: ${e.message}")
    }
  }

  private fun maybeRequestNotificationPermission(context: Context) {
    if (askedNotificationPermission || Build.VERSION.SDK_INT < Build.VERSION_CODES.TIRAMISU) return
    if (context.checkSelfPermission(Manifest.permission.POST_NOTIFICATIONS) == PackageManager.PERMISSION_GRANTED) return
    val activity = activityRef?.get() ?: return
    if (activity.isFinishing || activity.isDestroyed) return
    askedNotificationPermission = true
    try {
      activity.requestPermissions(arrayOf(Manifest.permission.POST_NOTIFICATIONS), 9401)
    } catch (e: Exception) {
      Log.w(TAG, "notification permission request skipped: ${e.message}")
    }
  }

  private fun clear() {
    state = null
    service?.end()
  }

  /** The service is gone: the next update starts it again. */
  fun serviceGone(s: NowPlayingService) {
    if (service === s) service = null
  }
}
