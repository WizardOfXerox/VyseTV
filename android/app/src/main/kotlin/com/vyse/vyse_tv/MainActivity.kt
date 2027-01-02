package com.vyse.vyse_tv

import android.app.ActivityManager
import android.app.AppOpsManager
import android.content.ActivityNotFoundException
import android.app.PictureInPictureParams
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.content.res.Configuration
import android.hardware.input.InputManager
import android.os.Build
import android.os.Bundle
import android.os.Process
import android.os.SystemClock
import android.provider.OpenableColumns
import android.util.Log
import android.speech.RecognizerIntent
import android.speech.tts.TextToSpeech
import android.util.Rational
import android.view.InputDevice
import android.view.KeyEvent
import android.view.MotionEvent
import android.view.View
import android.view.ViewGroup
import android.view.WindowInsets
import android.view.inputmethod.EditorInfo
import android.view.inputmethod.InputConnection
import android.view.inputmethod.InputMethodManager
import android.widget.FrameLayout
import androidx.annotation.RequiresApi
import com.vyse.player.DeferredSurfaceTextureListener
import com.vyse.player.ExternalPlayerChannel
import com.vyse.player.FlutterRenderer
import com.vyse.player.FlutterRendererPolicy
import com.vyse.player.RendererChoice
import com.vyse.player.RendererCrashFallback
import com.vyse.player.TvDetection
import com.vyse.player.exoplayer.DoviBridge
import com.vyse.player.exoplayer.ExoPlayerPlugin
import com.vyse.player.exoplayer.VideoDecodeCheck
import com.vyse.player.mpv.MpvAudioPlayerPlugin
import com.vyse.player.mpv.MpvPlayerPlugin
import com.vyse.player.shared.DeviceQuirks
import com.vyse.vyse_tv.nowplaying.NowPlayingBridge
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.android.FlutterTextureView
import io.flutter.embedding.android.RenderMode
import io.flutter.embedding.android.TransparencyMode
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.embedding.engine.FlutterEngineCache
import io.flutter.embedding.engine.FlutterShellArgs
import io.flutter.plugin.common.MethodChannel
import androidx.core.content.FileProvider
import java.io.File
import kotlin.math.abs

/**
 * Hosts the player (android/app/src/main/kotlin/com/vyse/player, copied
 * from upstream's activity): the video lives in a SurfaceView
 * *below* Flutter, so Flutter must render through a transparent TextureView.
 */
open class MainActivity : FlutterActivity() {
  private val pipChannelName = "vyse/pip"

  private var flutterTextureView: FlutterTextureView? = null
  private var flutterSurfaceReconnectPending = false
  private var activityStarted = false

  // Upstream's "open in another player" (vyse/external_player)
  private val externalPlayerChannel = ExternalPlayerChannel(this)

  // VyseTV: Android TV Watch Next (Continue Watching) cards (vyse/watch_next)
  private var watchNextManager: WatchNextManager? = null

  private var autoPipReady = false
  private var autoPipWidth = 16
  private var autoPipHeight = 9

  // Voice search (lib/widgets/voice_search.dart): the answer waiting for Android's "Speak now"
  private var pendingVoice: MethodChannel.Result? = null
  private var pendingFile: MethodChannel.Result? = null
  private var pendingCookie: MethodChannel.Result? = null
  private var tts: TextToSpeech? = null
  private var ttsReady = false
  private var pendingTtsText: String? = null
  private var pendingFileIsBook = false
  private var pendingStorage: MethodChannel.Result? = null

  // VyseTV: Download/VyseTV, the phone's own Download folder, where downloads can be found
  // outside the app and stay when it is uninstalled (lib/data/downloads/download_folder.dart)
  private fun sharedDownloads(): String =
    java.io.File(
      android.os.Environment.getExternalStoragePublicDirectory(android.os.Environment.DIRECTORY_DOWNLOADS),
      "VyseTV"
    ).path

  override fun onRequestPermissionsResult(requestCode: Int, permissions: Array<out String>, grantResults: IntArray) {
    super.onRequestPermissionsResult(requestCode, permissions, grantResults)
    if (requestCode != STORAGE_REQUEST) return
    val granted = grantResults.firstOrNull() == android.content.pm.PackageManager.PERMISSION_GRANTED
    pendingStorage?.success(if (granted) sharedDownloads() else null)
    pendingStorage = null
  }

  private fun speechIntent(prompt: String?): Intent =
    Intent(RecognizerIntent.ACTION_RECOGNIZE_SPEECH)
      .putExtra(RecognizerIntent.EXTRA_LANGUAGE_MODEL, RecognizerIntent.LANGUAGE_MODEL_FREE_FORM)
      .putExtra(RecognizerIntent.EXTRA_MAX_RESULTS, 1)
      .apply { if (!prompt.isNullOrBlank()) putExtra(RecognizerIntent.EXTRA_PROMPT, prompt) }

  // Whether a text box in the app has focus (lib/dpad/tv_text_input.dart says so, on TVs)
  private var nativeTextInputFocused = false
  private var imeLeakRestartBudget = 0
  private var lastImeLeakRestartUptime = 0L

  // Incoming deep links (`vysetv://bubble?...` or `vysetv://play?...` from Watch Next)
  private var deepLinkChannel: MethodChannel? = null
  private var deepLinkReady = false
  private var pendingDeepLink: String? = null

  private fun extractDeepLink(intent: Intent?): String? {
    if (intent?.action != Intent.ACTION_VIEW) return null
    val uri = intent.data ?: return null
    val scheme = uri.scheme?.lowercase() ?: return null
    return if (scheme == "vysetv") uri.toString() else null
  }

  override fun onCreate(savedInstanceState: Bundle?) {
    alive++
    super.onCreate(savedInstanceState)
    if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P && !TvDetection.isTv(this)) {
      window.attributes = window.attributes.apply {
        layoutInDisplayCutoutMode = android.view.WindowManager.LayoutParams.LAYOUT_IN_DISPLAY_CUTOUT_MODE_SHORT_EDGES
      }
    }
    extractDeepLink(intent)?.let { pendingDeepLink = it }
    if (TvDetection.isTv(this)) installTextEditorProxy()
  }

  override fun onNewIntent(intent: Intent) {
    super.onNewIntent(intent)
    setIntent(intent)
    val link = extractDeepLink(intent) ?: return
    val ch = deepLinkChannel
    if (deepLinkReady && ch != null) {
      ch.invokeMethod("onLink", link)
    } else {
      pendingDeepLink = link
    }
  }

  // ── Music and audiobooks after the app's screen is closed (phones and tablets) ──
  //
  // The app's Dart, and the players it drives, live in Flutter's engine, which an activity
  // otherwise takes with it when it goes: swiped away from the recent apps, the song stopped and
  // its notification stayed. On a phone the engine is the app's own (kept in Flutter's cache),
  // handed to each new screen, and let go with the screen only when nothing plays
  // (nowplaying/NowPlayingBridge); otherwise the media service lets it go when playback ends.
  // A TV keeps Flutter's own way: nothing plays there outside the app.
  override fun provideFlutterEngine(context: Context): FlutterEngine? {
    if (TvDetection.isTv(this)) return null
    FlutterEngineCache.getInstance().get(KEPT_ENGINE)?.let { return it }
    @Suppress("DEPRECATION")
    val engine = FlutterEngine(applicationContext, flutterShellArgs.toArray(), true, shouldRestoreAndSaveState())
    FlutterEngineCache.getInstance().put(KEPT_ENGINE, engine)
    return engine
  }

  override fun shouldDestroyEngineWithHost(): Boolean {
    if (TvDetection.isTv(this)) return super.shouldDestroyEngineWithHost()
    if (FlutterEngineCache.getInstance().get(KEPT_ENGINE) == null) return super.shouldDestroyEngineWithHost()
    // (a rotation, a second activity relaunch handoff, or active audio playback: keep the engine)
    if (alive > 1 || isChangingConfigurations || NowPlayingBridge.active) return false
    FlutterEngineCache.getInstance().remove(KEPT_ENGINE)
    return true
  }

  // ── How Flutter draws, chosen before it starts (upstream's activity) ──
  //
  // Flutter draws with Impeller on Android. On TV boxes its raster cost is far higher than
  // Skia's: upstream runs Skia below Android 12, on Fire TVs, on 32-bit TV chips (the low-memory,
  // low-throughput class, which many TCL and Hisense TVs are), on NVIDIA and Huawei, and on
  // anything without Vulkan 1.1 (FlutterRendererPolicy.kt, copied with the player and never used
  // until now). Testers found VyseTV slow on TVs where their other apps ran smoothly. And Dart's
  // heap otherwise grows to half of all memory, which gets apps killed on 2 GB boxes: there it
  // is capped (the manifest's OldGenHeapSize keeps Flutter from putting its default back).
  @Suppress("DEPRECATION") // (as in upstream: the per-device choice has no other way in yet)
  override fun getFlutterShellArgs(): FlutterShellArgs {
    val args = super.getFlutterShellArgs()
    val socModel = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) Build.SOC_MODEL else ""
    val forcedSkia = RendererCrashFallback.shouldUseSkia(this)
    val automatic = FlutterRendererPolicy.select(
      isEWaste = DeviceQuirks.isEWaste,
      manufacturer = Build.MANUFACTURER,
      isAndroidTv = TvDetection.isTv(this),
      sdkInt = Build.VERSION.SDK_INT,
      // FEATURE_VULKAN_HARDWARE_VERSION gives 1.1.0 as 0x401000
      supportsVulkan11 = packageManager.hasSystemFeature(PackageManager.FEATURE_VULKAN_HARDWARE_VERSION, 0x401000),
      is64Bit = Process.is64Bit(),
      socModel = socModel,
      hardware = Build.HARDWARE,
      forcedSkiaAfterCrash = forcedSkia
    )
    // VyseTV: a TV's owner can pick one in Settings > Appearance > Interface (RendererChoice)
    val renderer = if (TvDetection.isTv(this)) RendererChoice.resolve(this, automatic) else automatic
    RendererCrashFallback.recordStart(this, renderer)
    rendererInUse = renderer
    rendererAutomatic = automatic
    renderer.shellArgument?.let { args.add(it) }
    val lowRam = isLowRamClass()
    args.add("--old-gen-heap-size=${if (lowRam) 256 else defaultOldGenHeapSizeMegabytes()}")
    Log.i(TAG, "Renderer ${renderer.diagnosticName} (automatic: ${automatic.diagnosticName}, soc: $socModel, hw: ${Build.HARDWARE}, crashFallback: $forcedSkia), little memory: $lowRam")
    return args
  }

  // What getFlutterShellArgs chose, for the app (vyse/device getPerformanceSignals): the frame
  // timing readout and the Renderer row in Settings show it
  private var rendererInUse: FlutterRenderer? = null
  private var rendererAutomatic: FlutterRenderer? = null

  private fun memoryInfo(): Pair<ActivityManager, ActivityManager.MemoryInfo> {
    val activityManager = getSystemService(Context.ACTIVITY_SERVICE) as ActivityManager
    val info = ActivityManager.MemoryInfo()
    activityManager.getMemoryInfo(info)
    return activityManager to info
  }

  /** A 32-bit process, the system's low-memory flag, or about 2.2 GB of memory or less. */
  private fun isLowRamClass(): Boolean {
    val (activityManager, info) = memoryInfo()
    return !Process.is64Bit() || activityManager.isLowRamDevice || info.totalMem <= LOW_MEM_THRESHOLD_BYTES
  }

  /** Flutter's own default, half of all memory (the manifest's meta-data turns it off). */
  private fun defaultOldGenHeapSizeMegabytes(): Int = (memoryInfo().second.totalMem / 1e6 / 2).toInt()

  // ── The TV's on-screen keyboard (from upstream's activity) ──
  //
  // Android TV's low-memory setting (config_preventImeStartupUnlessTextEditor: Chromecast with
  // Google TV, TCL and Philips Google TVs) answers every keyboard start whose focused view does
  // not say it is a text editor by unbinding the keyboard. FlutterView never says so, so the
  // keyboard is drawn but the app holds no typing session: the letters go nowhere, and the
  // remote's arrows, meant for the keyboard's keys, fall through to the app, where they moved
  // focus about behind the keyboard (a tester could not type into the sign-in box).
  //
  // This 1-by-1 view inside FlutterView holds Android's focus in its place, says it is a text
  // editor while a text box in the app has focus, and hands the keyboard Flutter's own
  // connection. Keys are unaffected: FlutterView.dispatchKeyEvent runs before its focused child.
  private inner class TextEditorProxyView(context: Context, private val flutterView: View) : View(context) {
    init {
      isFocusable = true
      isFocusableInTouchMode = true
      importantForAccessibility = IMPORTANT_FOR_ACCESSIBILITY_NO
    }

    override fun onCheckIsTextEditor(): Boolean = nativeTextInputFocused

    override fun onCreateInputConnection(outAttrs: EditorInfo): InputConnection? = flutterView.onCreateInputConnection(outAttrs)

    override fun checkInputConnectionProxy(view: View): Boolean = view === flutterView
  }

  private fun installTextEditorProxy() {
    val flutterView = findViewById<View>(FLUTTER_VIEW_ID) as? ViewGroup ?: return
    flutterView.descendantFocusability = ViewGroup.FOCUS_AFTER_DESCENDANTS
    val proxy = TextEditorProxyView(this, flutterView)
    flutterView.addView(proxy, FrameLayout.LayoutParams(1, 1))
    // FlutterView may not have focus yet when onCreate installs the proxy.
    // Post the request until the proxy is attached and the window can accept focus.
    proxy.post {
      if (proxy.isAttachedToWindow && flutterView.hasWindowFocus() && !proxy.hasFocus()) {
        proxy.requestFocus()
      }
    }
  }

  private fun isImeVisible(): Boolean {
    val insets = window.decorView.rootWindowInsets ?: return false
    if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
      return insets.isVisible(WindowInsets.Type.ime())
    }
    @Suppress("DEPRECATION")
    return insets.systemWindowInsetBottom > 0
  }

  // A keyboard that is up owns the arrows: a healthy one takes them before the app does. One
  // arriving here means its typing session is not bound to this app, so bind it again and eat
  // the press, so focus cannot wander behind the keyboard. A few tries at most, a second apart,
  // so keys always flow again on a device that cannot be mended.
  private fun consumeLeakedImeNavigationKey(event: KeyEvent): Boolean {
    if (!nativeTextInputFocused || imeLeakRestartBudget <= 0) return false
    when (event.keyCode) {
      KeyEvent.KEYCODE_DPAD_UP,
      KeyEvent.KEYCODE_DPAD_DOWN,
      KeyEvent.KEYCODE_DPAD_LEFT,
      KeyEvent.KEYCODE_DPAD_RIGHT,
      KeyEvent.KEYCODE_DPAD_CENTER -> Unit
      else -> return false
    }
    if (!isImeVisible()) return false
    if (event.action == KeyEvent.ACTION_DOWN && event.repeatCount == 0) {
      val now = SystemClock.uptimeMillis()
      if (now - lastImeLeakRestartUptime >= IME_LEAK_RESTART_MIN_INTERVAL_MS) {
        lastImeLeakRestartUptime = now
        imeLeakRestartBudget--
        findViewById<View>(FLUTTER_VIEW_ID)?.let { view ->
          (getSystemService(Context.INPUT_METHOD_SERVICE) as InputMethodManager).restartInput(view)
        }
      }
    }
    return true
  }

  // (reaching the activity means the keyboard already passed on this key)
  override fun dispatchKeyEvent(event: KeyEvent): Boolean {
    if (consumeLeakedImeNavigationKey(event)) return true
    return super.dispatchKeyEvent(event)
  }

  // ── Game controllers (lib/dpad/gamepad.dart) ──
  //
  // Android sends a controller's buttons, and on most its D-pad, as keys, which reach the app as
  // they are. Its sticks and triggers, and the D-pad of a controller that reports it as a hat,
  // come as motion. Of that Android itself makes arrows of the left stick and the hat, with no
  // dead zone to speak of (a stick resting near the edge flickers, a push across the diagonal
  // presses two arrows), and drops the triggers. While the app's controller setting is on, the
  // motion goes to the app instead, which reads it as on every other platform. Not while a
  // keyboard is up: its keys are moved between with the D-pad, so the motion stays Android's.
  private var gamepadChannel: MethodChannel? = null

  // ── VyseTV: the screen's highest refresh rate, on a phone or tablet ──
  // Most phones hold an app to 60 Hz unless it asks for more. With Settings > Appearance >
  // Smooth motion on (the default), the window asks for the fastest rate the screen has at its
  // current resolution (90 or 120 Hz), through preferredRefreshRate: preferredDisplayModeId
  // stays the player's (FrameRateManager, matching a video's frame rate), and wins while set.
  // Never on a TV: a mode change there renegotiates HDMI (a black screen for a second or two).
  private var highRefresh = true

  private fun applyRefreshRate() {
    if (TvDetection.isTv(this) || Build.VERSION.SDK_INT < Build.VERSION_CODES.M) return
    val w = window ?: return
    val shown = runCatching {
      if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) display else @Suppress("DEPRECATION") windowManager.defaultDisplay
    }.getOrNull() ?: return
    val now = shown.mode
    val best = if (!highRefresh) 0f else shown.supportedModes
      .filter { it.physicalWidth == now.physicalWidth && it.physicalHeight == now.physicalHeight }
      .maxOfOrNull { it.refreshRate } ?: 0f
    if (w.attributes.preferredRefreshRate == best) return
    w.attributes = w.attributes.apply { preferredRefreshRate = best }
    Log.i("VyseDisplay", "preferredRefreshRate=$best (modes: ${shown.supportedModes.joinToString { "${it.physicalWidth}x${it.physicalHeight}@${it.refreshRate}" }})")
  }

  override fun onResume() {
    super.onResume()
    applyRefreshRate()
  }
  private var gamepadHatX = 0
  private var gamepadHatY = 0
  private var gamepadLt = false
  private var gamepadRt = false
  private var gamepadStickX = 0f
  private var gamepadStickY = 0f
  // the last motion went to Android (a keyboard was up), and what the app held was let go
  private var gamepadPassedOn = false
  private var gamepadWatching = false

  override fun dispatchGenericMotionEvent(event: MotionEvent): Boolean {
    val channel = gamepadChannel
    if (gamepadOn && channel != null && event.isFromSource(InputDevice.SOURCE_JOYSTICK) &&
      event.actionMasked == MotionEvent.ACTION_MOVE
    ) {
      if (!nativeTextInputFocused && !isImeVisible()) {
        gamepadPassedOn = false
        readGamepad(event, channel)
        return true
      }
      if (!gamepadPassedOn) {
        gamepadPassedOn = true
        letGoOfGamepad(channel)
      }
    }
    return super.dispatchGenericMotionEvent(event)
  }

  private fun readGamepad(event: MotionEvent, channel: MethodChannel) {
    fun button(name: String, down: Boolean) = channel.invokeMethod("button", mapOf("name" to name, "down" to down))
    fun hat(value: Float) = if (value > 0.5f) 1 else if (value < -0.5f) -1 else 0

    val hatX = hat(event.getAxisValue(MotionEvent.AXIS_HAT_X))
    if (hatX != gamepadHatX) {
      if (gamepadHatX != 0) button(if (gamepadHatX < 0) "left" else "right", false)
      if (hatX != 0) button(if (hatX < 0) "left" else "right", true)
      gamepadHatX = hatX
    }
    // (a hat's -1 is up)
    val hatY = hat(event.getAxisValue(MotionEvent.AXIS_HAT_Y))
    if (hatY != gamepadHatY) {
      if (gamepadHatY != 0) button(if (gamepadHatY < 0) "up" else "down", false)
      if (hatY != 0) button(if (hatY < 0) "up" else "down", true)
      gamepadHatY = hatY
    }

    // A trigger goes down past half way and comes up under a quarter, so one held near the
    // middle cannot flicker. Some controllers call theirs brake and gas.
    val lt = maxOf(event.getAxisValue(MotionEvent.AXIS_LTRIGGER), event.getAxisValue(MotionEvent.AXIS_BRAKE))
    if (!gamepadLt && lt > 0.5f || gamepadLt && lt < 0.25f) {
      gamepadLt = !gamepadLt
      button("lt", gamepadLt)
    }
    val rt = maxOf(event.getAxisValue(MotionEvent.AXIS_RTRIGGER), event.getAxisValue(MotionEvent.AXIS_GAS))
    if (!gamepadRt && rt > 0.5f || gamepadRt && rt < 0.25f) {
      gamepadRt = !gamepadRt
      button("rt", gamepadRt)
    }

    // the left stick, once it has moved a little from where it was last sent (Android's y grows
    // downwards; the app's goes up)
    val x = event.getAxisValue(MotionEvent.AXIS_X)
    val y = -event.getAxisValue(MotionEvent.AXIS_Y)
    if (abs(x - gamepadStickX) > 0.02f || abs(y - gamepadStickY) > 0.02f) {
      gamepadStickX = x
      gamepadStickY = y
      channel.invokeMethod("stick", mapOf("x" to x.toDouble(), "y" to y.toDouble()))
    }
  }

  /** Forgets what the motion held; [channel] given, the app lets go of it too. */
  private fun letGoOfGamepad(channel: MethodChannel?) {
    gamepadHatX = 0
    gamepadHatY = 0
    gamepadLt = false
    gamepadRt = false
    gamepadStickX = 0f
    gamepadStickY = 0f
    channel?.invokeMethod("reset", null)
  }

  // A controller coming or going: its name for Settings, and what a gone one held is let go
  // (no motion comes from a controller that has gone, to say its stick is back in the middle).
  private val gamepadDevices = object : InputManager.InputDeviceListener {
    override fun onInputDeviceAdded(deviceId: Int) = reportGamepads()

    override fun onInputDeviceChanged(deviceId: Int) = reportGamepads()

    override fun onInputDeviceRemoved(deviceId: Int) {
      letGoOfGamepad(gamepadChannel)
      reportGamepads()
    }
  }

  private fun watchGamepads(on: Boolean) {
    if (on == gamepadWatching) return
    gamepadWatching = on
    val input = getSystemService(Context.INPUT_SERVICE) as InputManager
    if (on) input.registerInputDeviceListener(gamepadDevices, null) else input.unregisterInputDeviceListener(gamepadDevices)
  }

  /** The first controller connected (sticks as well as buttons: not a remote), by name. */
  private fun reportGamepads() {
    val channel = gamepadChannel ?: return
    if (!gamepadOn) return
    val pad = InputDevice.getDeviceIds().asSequence().mapNotNull { InputDevice.getDevice(it) }.firstOrNull {
      !it.isVirtual && it.supportsSource(InputDevice.SOURCE_GAMEPAD) && it.supportsSource(InputDevice.SOURCE_JOYSTICK)
    }
    channel.invokeMethod("connected", pad?.name)
  }

  // ── Player: video under a transparent Flutter ──

  // Keep Flutter in the normal View hierarchy so the player's video/subtitle
  // SurfaceViews stay the only native composition layers.
  override fun getRenderMode(): RenderMode = RenderMode.texture

  // Transparent so the video below shows through wherever Flutter paints nothing.
  override fun getTransparencyMode(): TransparencyMode = TransparencyMode.transparent

  override fun onFlutterTextureViewCreated(flutterTextureView: FlutterTextureView) {
    this.flutterTextureView = flutterTextureView
    val original = flutterTextureView.surfaceTextureListener ?: return
    flutterTextureView.surfaceTextureListener =
      DeferredSurfaceTextureListener(
        delegate = original,
        onSurfaceAvailable = ::tryReconnectFlutterSurface,
        // A resize must rebuild the surface at the new size, or an idle screen
        // stays squeezed into the old buffer after a rotation.
        onResize = { swapFlutterSurface(flutterTextureView) }
      ) { surface ->
        flutterTextureView.isAvailable && flutterTextureView.surfaceTexture === surface
      }
  }

  override fun onStop() {
    activityStarted = false
    if (TvDetection.isTv(this)) flutterSurfaceReconnectPending = true
    // (a controller's motion goes to the app in front)
    watchGamepads(false)
    letGoOfGamepad(gamepadChannel)
    super.onStop()
  }

  override fun onStart() {
    super.onStart()
    activityStarted = true
    tryReconnectFlutterSurface()
    if (gamepadOn) {
      watchGamepads(true)
      reportGamepads()
    }
  }

  // Some TV firmware keeps an "available" TextureView while invalidating its
  // compositor surface in standby; swap the surface so rendering resumes.
  private fun tryReconnectFlutterSurface() {
    if (!activityStarted || !flutterSurfaceReconnectPending) return
    val textureView = flutterTextureView ?: return
    textureView.post {
      if (!activityStarted ||
        !flutterSurfaceReconnectPending ||
        textureView !== flutterTextureView ||
        !textureView.isAttachedToWindow ||
        !textureView.isAvailable
      ) {
        return@post
      }
      Log.i(TAG, "Reconnecting Flutter texture surface after Android TV standby")
      swapFlutterSurface(textureView)
      flutterSurfaceReconnectPending = false
    }
  }

  private fun swapFlutterSurface(textureView: FlutterTextureView) {
    textureView.pause()
    textureView.resume()
  }

  override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
    super.configureFlutterEngine(flutterEngine)
    flutterEngine.plugins.add(MpvPlayerPlugin())
    flutterEngine.plugins.add(ExoPlayerPlugin())
    flutterEngine.plugins.add(MpvAudioPlayerPlugin())
    // VyseTV: second audio-only core so audiobooks keep their own track next to music
    flutterEngine.plugins.add(MpvAudio2PlayerPlugin())
    // VyseTV: third audio-only core dedicated to live radio playback
    flutterEngine.plugins.add(MpvAudio3PlayerPlugin())
    // VyseTV: a third that plays nothing out loud: it decodes a video's sound for subtitle sync
    flutterEngine.plugins.add(MpvAudioListenerPlugin())
    externalPlayerChannel.attach(flutterEngine.dartExecutor.binaryMessenger)
    // VyseTV: music and audiobooks in the media notification and on the lock screen (phones)
    NowPlayingBridge.attach(flutterEngine.dartExecutor.binaryMessenger, this)
    // VyseTV: Android TV Watch Next (Continue Watching) cards (TV launchers)
    watchNextManager?.dispose()
    watchNextManager = WatchNextManager(this).also { it.attach(flutterEngine.dartExecutor.binaryMessenger) }

    // VyseTV: game controllers (see dispatchGenericMotionEvent). The app says whether its
    // setting has them on, at its start and whenever that changes.
    gamepadChannel = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "vyse/gamepad").also { channel ->
      channel.setMethodCallHandler { call, result ->
        if (call.method != "enable") {
          result.notImplemented()
          return@setMethodCallHandler
        }
        gamepadOn = call.arguments as? Boolean ?: false
        letGoOfGamepad(null)
        watchGamepads(gamepadOn && activityStarted)
        reportGamepads()
        result.success(null)
      }
    }

    // VyseTV: Settings > Appearance > Smooth motion (lib/core/platform/smooth_motion.dart)
    MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "vyse/display").setMethodCallHandler { call, result ->
      if (call.method != "highRefresh") {
        result.notImplemented()
        return@setMethodCallHandler
      }
      highRefresh = call.arguments as? Boolean ?: true
      applyRefreshRate()
      result.success(null)
    }

    // Upstream's device signals: lib/core/platform/device_performance.dart picks the lighter
    // visual tier from them on a weak box (no focus glow, instant focus animations, smaller caches)
    MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "vyse/device").setMethodCallHandler { call, result ->
      // VyseTV: what this TV can do with HDR and Dolby Vision, for the report card
      // (lib/data/playback/playback_report.dart)
      if (call.method == "getPlaybackCapabilities") {
        result.success(runCatching { DoviBridge.capabilities(this) }.getOrDefault(emptyMap<String, Any?>()))
        return@setMethodCallHandler
      }
      // VyseTV: whether this device's decoders take each quality of a stream, as its playlist
      // describes them (lib/data/playback/decode_check.dart): "yes", "level", "no" or "unknown"
      if (call.method == "videoDecodable") {
        val asked = (call.argument<List<Map<String, Any?>>>("variants") ?: emptyList())
        val app = applicationContext
        Thread {
          val answers = asked.map { v ->
            runCatching {
              VideoDecodeCheck.verdict(
                app,
                v["codecs"] as? String,
                (v["width"] as? Number)?.toInt() ?: 0,
                (v["height"] as? Number)?.toInt() ?: 0,
                (v["frameRate"] as? Number)?.toDouble() ?: 0.0
              )
            }.getOrDefault("unknown")
          }
          runOnUiThread { result.success(answers) }
        }.start()
        return@setMethodCallHandler
      }
      if (call.method == "hasHardwareDecoder") {
        val mime = call.argument<String>("mime") ?: "video/av01"
        Thread {
          val ok = runCatching { VideoDecodeCheck.hasHardwareDecoder(mime) }.getOrDefault(false)
          runOnUiThread { result.success(ok) }
        }.start()
        return@setMethodCallHandler
      }
      // VyseTV: start again (another profile was picked: its data is put in place as the app
      // starts, lib/data/profiles/profiles.dart)
      if (call.method == "restartApp") {
        val pm = packageManager
        val launch = pm.getLaunchIntentForPackage(packageName) ?: pm.getLeanbackLaunchIntentForPackage(packageName)
        val component = launch?.component
        if (component == null) {
          result.success(false)
          return@setMethodCallHandler
        }
        result.success(true)
        window.decorView.postDelayed({
          startActivity(Intent.makeRestartActivityTask(component))
          Runtime.getRuntime().exit(0)
        }, 250)
        return@setMethodCallHandler
      }
      // VyseTV: the app drew its first frames, so a renderer picked by hand stays (RendererChoice)
      if (call.method == "rendererStarted") {
        RendererChoice.confirm(this)
        result.success(null)
        return@setMethodCallHandler
      }
      if (call.method != "getPerformanceSignals") {
        result.notImplemented()
        return@setMethodCallHandler
      }
      val (activityManager, info) = memoryInfo()
      result.success(
        mapOf(
          // the process's own bitness: cheap TV boxes often run a 32-bit system
          "is64Bit" to Process.is64Bit(),
          "isLowRamDevice" to activityManager.isLowRamDevice,
          "totalMemBytes" to info.totalMem,
          "hardware" to Build.HARDWARE,
          "socModel" to (if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) Build.SOC_MODEL else ""),
          "model" to Build.MODEL,
          "osRelease" to Build.VERSION.RELEASE,
          // VyseTV: the renderer this start uses, and what the automatic choice is here
          "renderer" to rendererInUse?.diagnosticName,
          "rendererAutomatic" to rendererAutomatic?.diagnosticName
        )
      )
    }

    // VyseTV: voice search. One press of a search box's microphone listens at once, with
    // whatever this device has for it (on Android TV and Google TV, Google's own voice screen).
    MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "vyse/voice").setMethodCallHandler { call, result ->
      if (call.method != "listen") {
        result.notImplemented()
        return@setMethodCallHandler
      }
      val intent = speechIntent(call.argument<String>("prompt"))
      if (intent.resolveActivity(packageManager) == null) {
        result.error("UNAVAILABLE", "Nothing on this device listens for speech.", null)
        return@setMethodCallHandler
      }
      // a second press while one is listening answers the first with nothing
      pendingVoice?.success(null)
      pendingVoice = result
      try {
        @Suppress("DEPRECATION")
        startActivityForResult(intent, VOICE_REQUEST)
      } catch (e: ActivityNotFoundException) {
        pendingVoice = null
        result.error("UNAVAILABLE", "Nothing on this device listens for speech.", null)
      }
    }

    // VyseTV: a subtitle file of your own, for the player. Android's document picker (phones and
    // tablets; many TVs have none, and then the app asks for a path instead); what is picked is
    // copied into the app's cache under its own name and that path is answered, so no storage
    // permission is needed and the name's language ("Film.en.srt") still counts.
    // "pickBook": the same for a book of your own (an EPUB, for Novels): a bigger file is let in.
    MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "vyse/files").setMethodCallHandler { call, result ->
      // "sharedDownloads": the folder, or nothing while Android (10 and older) has not been
      // given leave to write there; with "ask" the person is asked.
      if (call.method == "sharedDownloads") {
        val permission = android.Manifest.permission.WRITE_EXTERNAL_STORAGE
        if (android.os.Build.VERSION.SDK_INT >= 30 ||
          checkSelfPermission(permission) == android.content.pm.PackageManager.PERMISSION_GRANTED
        ) {
          result.success(sharedDownloads())
        } else if (call.argument<Boolean>("ask") == true) {
          pendingStorage?.success(null)
          pendingStorage = result
          requestPermissions(arrayOf(permission), STORAGE_REQUEST)
        } else {
          result.success(null)
        }
        return@setMethodCallHandler
      }
      if (call.method != "pickSubtitle" && call.method != "pickBook") {
        result.notImplemented()
        return@setMethodCallHandler
      }
      pendingFileIsBook = call.method == "pickBook"
      val intent = Intent(Intent.ACTION_OPEN_DOCUMENT)
        .addCategory(Intent.CATEGORY_OPENABLE)
        .setType("*/*")
      pendingFile?.success(null)
      pendingFile = result
      try {
        @Suppress("DEPRECATION")
        startActivityForResult(intent, FILE_REQUEST)
      } catch (e: ActivityNotFoundException) {
        pendingFile = null
        result.error("UNAVAILABLE", "This device has no file picker.", null)
      }
    }
    // VyseTV: read subtitle cues aloud when AI Voice subtitle reading is enabled
    MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "vyse/tts").setMethodCallHandler { call, result ->
      when (call.method) {
        "speak" -> {
          val text = call.argument<String>("text")?.trim().orEmpty()
          if (text.isEmpty()) {
            result.success(null)
            return@setMethodCallHandler
          }
          if (tts == null) {
            pendingTtsText = text
            tts = TextToSpeech(applicationContext) { status ->
              ttsReady = (status == TextToSpeech.SUCCESS)
              val latest = pendingTtsText
              pendingTtsText = null
              if (ttsReady && !latest.isNullOrEmpty()) {
                tts?.speak(latest, TextToSpeech.QUEUE_FLUSH, null, "vyse_sub")
              }
            }
          } else if (ttsReady) {
            pendingTtsText = null
            tts?.speak(text, TextToSpeech.QUEUE_FLUSH, null, "vyse_sub")
          } else {
            pendingTtsText = text
          }
          result.success(null)
        }
        "stop" -> {
          pendingTtsText = null
          tts?.stop()
          result.success(null)
        }
        else -> result.notImplemented()
      }
    }

    // VyseTV: deep links (`vysetv://bubble?...` or `vysetv://play?...` from Watch Next)
    deepLinkReady = false
    deepLinkChannel = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "vyse/deep_link").also { ch ->
      ch.setMethodCallHandler { call, result ->
        if (call.method == "getInitialLink") {
          deepLinkReady = true
          val link = pendingDeepLink
          pendingDeepLink = null
          result.success(link)
        } else {
          result.notImplemented()
        }
      }
    }

    // VyseTV: whether a text box has focus, for the TV keyboard's stand-in view above
    MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "vyse/text_input").setMethodCallHandler { call, result ->
      if (call.method != "setNativeTextInputFocused") {
        result.notImplemented()
        return@setMethodCallHandler
      }
      val was = nativeTextInputFocused
      nativeTextInputFocused = call.arguments as? Boolean ?: false
      if (nativeTextInputFocused && !was) imeLeakRestartBudget = IME_LEAK_RESTART_BUDGET
      result.success(null)
    }

    // VyseTV: the updater hands a downloaded, checked APK to Android's own installer
    // (lib/data/updates/updater.dart). Android asks the person before anything is installed.
    MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "vyse/site_cookies").setMethodCallHandler { call, result ->
      if (call.method != "openWebView") {
        result.notImplemented()
        return@setMethodCallHandler
      }
      val url = call.argument<String>("url").orEmpty()
      if (url.isBlank()) {
        result.error("BAD_URL", "Missing URL.", null)
        return@setMethodCallHandler
      }
      if (pendingCookie != null) {
        result.error("BUSY", "Verification window already open.", null)
        return@setMethodCallHandler
      }
      pendingCookie = result
      startActivityForResult(
        Intent(this, CfCookieActivity::class.java).putExtra(CfCookieActivity.EXTRA_URL, url),
        COOKIE_REQUEST
      )
    }

    MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "vyse/update").setMethodCallHandler { call, result ->
      if (call.method != "install") {
        result.notImplemented()
        return@setMethodCallHandler
      }
      try {
        val file = File(call.argument<String>("path") ?: "")
        if (!file.isFile) {
          result.error("NO_FILE", "The update file is missing.", null)
          return@setMethodCallHandler
        }
        val uri = FileProvider.getUriForFile(this, "$packageName.updates", file)
        startActivity(
          Intent(Intent.ACTION_VIEW)
            .setDataAndType(uri, "application/vnd.android.package-archive")
            .addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION or Intent.FLAG_ACTIVITY_NEW_TASK)
        )
        result.success(true)
      } catch (e: Exception) {
        result.error("INSTALL_FAILED", "Android couldn't open the installer.", e.message)
      }
    }

    MethodChannel(flutterEngine.dartExecutor.binaryMessenger, pipChannelName).setMethodCallHandler { call, result ->
      when (call.method) {
        "isSupported" -> result.success(Build.VERSION.SDK_INT >= Build.VERSION_CODES.O && isPipSupportedDevice())
        "enter" -> {
          if (Build.VERSION.SDK_INT < Build.VERSION_CODES.O) {
            result.success(mapOf("success" to false, "errorCode" to "android_version"))
            return@setMethodCallHandler
          }
          if (!isPipSupportedDevice()) {
            result.success(mapOf("success" to false, "errorCode" to "not_supported"))
            return@setMethodCallHandler
          }
          if (!isPipPermissionGranted()) {
            result.success(mapOf("success" to false, "errorCode" to "permission_disabled"))
            return@setMethodCallHandler
          }
          try {
            val width = call.argument<Int>("width") ?: 16
            val height = call.argument<Int>("height") ?: 9
            val success = enterPictureInPictureMode(buildPipParams(width, height))
            result.success(if (success) mapOf("success" to true) else mapOf("success" to false, "errorCode" to "failed"))
          } catch (e: IllegalStateException) {
            result.success(mapOf("success" to false, "errorCode" to "not_supported"))
          } catch (e: Exception) {
            Log.w(TAG, "Failed to enter PiP", e)
            result.success(mapOf("success" to false, "errorCode" to "unknown", "errorMessage" to e.message))
          }
        }
        "setAutoPipReady" -> {
          if (!isPipSupportedDevice()) {
            autoPipReady = false
            result.success(true)
            return@setMethodCallHandler
          }
          autoPipReady = call.argument<Boolean>("ready") ?: false
          autoPipWidth = call.argument<Int>("width") ?: 16
          autoPipHeight = call.argument<Int>("height") ?: 9
          if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
            try {
              setPictureInPictureParams(buildPipParams(autoPipWidth, autoPipHeight, autoEnterEnabled = autoPipReady))
            } catch (e: Exception) {
              Log.w(TAG, "Failed to set auto-PiP params", e)
            }
          }
          result.success(true)
        }
        else -> result.notImplemented()
      }
    }
    MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "vyse/player_window").setMethodCallHandler { call, result ->
      when (call.method) {
        "openWindow" -> {
          val path = call.argument<String>("path")
          if (path.isNullOrBlank()) {
            result.success(false)
            return@setMethodCallHandler
          }
          try {
            val intent = Intent(this, PlayerWindowActivity::class.java).apply {
              putExtra(PlayerWindowActivity.EXTRA_PAYLOAD_PATH, path)
              addFlags(Intent.FLAG_ACTIVITY_NEW_DOCUMENT or Intent.FLAG_ACTIVITY_CLEAR_TOP or Intent.FLAG_ACTIVITY_SINGLE_TOP)
            }
            startActivity(intent)
            result.success(true)
          } catch (e: Exception) {
            Log.w(TAG, "Failed to open PlayerWindowActivity", e)
            result.success(false)
          }
        }
        else -> result.notImplemented()
      }
    }
  }

  @Deprecated("FlutterActivity still routes results through here")
  @Suppress("DEPRECATION")
  override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
    if (requestCode == COOKIE_REQUEST) {
      val answer = pendingCookie
      pendingCookie = null
      if (answer == null) return
      if (resultCode != RESULT_OK || data == null) {
        answer.success(null)
        return
      }
      answer.success(
        mapOf(
          "host" to (data.getStringExtra(CfCookieActivity.EXTRA_HOST) ?: ""),
          "cookie" to (data.getStringExtra(CfCookieActivity.EXTRA_COOKIE) ?: ""),
          "userAgent" to (data.getStringExtra(CfCookieActivity.EXTRA_UA) ?: ""),
        )
      )
      return
    }
    if (requestCode == VOICE_REQUEST) {
      val heard = if (resultCode == RESULT_OK) data?.getStringArrayListExtra(RecognizerIntent.EXTRA_RESULTS)?.firstOrNull() else null
      pendingVoice?.success(heard)
      pendingVoice = null
      return
    }
    if (requestCode == FILE_REQUEST) {
      val answer = pendingFile
      pendingFile = null
      val uri = if (resultCode == RESULT_OK) data?.data else null
      if (answer == null) return
      if (uri == null) {
        answer.success(null)
        return
      }
      // (copied off the main thread: a file on a cloud drive downloads as it is read)
      val book = pendingFileIsBook
      Thread {
        val copied = runCatching { copyPicked(uri, book) }
        runOnUiThread {
          copied.fold(
            onSuccess = { answer.success(it) },
            onFailure = { answer.error("UNREADABLE", it.message ?: "The file could not be read.", null) },
          )
        }
      }.start()
      return
    }
    if (!externalPlayerChannel.onActivityResult(requestCode, resultCode, data)) {
      super.onActivityResult(requestCode, resultCode, data)
    }
  }

  /** A picked document, copied into cache/picked under its own name: its path. */
  private fun copyPicked(uri: android.net.Uri, book: Boolean = false): String {
    val unnamed = if (book) "book.epub" else "subtitle.srt"
    var name = unnamed
    contentResolver.query(uri, arrayOf(OpenableColumns.DISPLAY_NAME), null, null, null)?.use { c ->
      if (c.moveToFirst()) c.getString(0)?.takeIf { it.isNotBlank() }?.let { name = it }
    }
    // (a name is all it keeps: no folders, nothing that leaves the folder)
    name = name.replace(Regex("[\\\\/:*?\"<>|\\u0000-\\u001f]"), "_").trim('.', ' ').ifEmpty { unnamed }
    val dir = File(cacheDir, "picked").apply { mkdirs() }
    dir.listFiles()?.forEach { it.delete() }
    val out = File(dir, name)
    val input = contentResolver.openInputStream(uri) ?: throw IllegalStateException("The file could not be opened.")
    input.use { src ->
      out.outputStream().use { dst ->
        val buf = ByteArray(64 * 1024)
        var total = 0L
        while (true) {
          val n = src.read(buf)
          if (n < 0) break
          total += n
          if (total > (if (book) MAX_BOOK_BYTES else MAX_PICKED_BYTES)) {
            throw IllegalStateException(if (book) "That file is too big to be a book." else "That file exceeds the 150 MB limit.")
          }
          dst.write(buf, 0, n)
        }
      }
    }
    return out.absolutePath
  }

  override fun onDestroy() {
    pendingTtsText = null
    tts?.stop()
    tts?.shutdown()
    tts = null
    ttsReady = false
    externalPlayerChannel.dispose()
    watchNextManager?.dispose()
    watchNextManager = null
    watchGamepads(false)
    super.onDestroy()
    alive--
  }

  // ── Picture-in-picture ──

  override fun onPictureInPictureModeChanged(isInPictureInPictureMode: Boolean, newConfig: Configuration) {
    super.onPictureInPictureModeChanged(isInPictureInPictureMode, newConfig)
    flutterEngine?.let { engine ->
      MethodChannel(engine.dartExecutor.binaryMessenger, pipChannelName).invokeMethod("onPipChanged", isInPictureInPictureMode)
      (engine.plugins.get(ExoPlayerPlugin::class.java) as? ExoPlayerPlugin)?.onPipModeChanged(isInPictureInPictureMode)
    }
  }

  override fun onUserLeaveHint() {
    super.onUserLeaveHint()
    // Auto PiP for API 26-30 (API 31+ uses setAutoEnterEnabled)
    if (isPipSupportedDevice() &&
      Build.VERSION.SDK_INT >= Build.VERSION_CODES.O &&
      Build.VERSION.SDK_INT < Build.VERSION_CODES.S &&
      autoPipReady &&
      isPipPermissionGranted()
    ) {
      try {
        flutterEngine?.dartExecutor?.binaryMessenger?.let { messenger ->
          MethodChannel(messenger, pipChannelName).invokeMethod("onAutoPipEntering", null)
        }
        enterPictureInPictureMode(buildPipParams(autoPipWidth, autoPipHeight))
      } catch (e: Exception) {
        Log.w(TAG, "Failed to enter auto-PiP", e)
      }
    }
  }

  private fun isPipSupportedDevice(): Boolean =
    !TvDetection.isTv(this) && packageManager.hasSystemFeature(PackageManager.FEATURE_PICTURE_IN_PICTURE)

  @RequiresApi(Build.VERSION_CODES.O)
  private fun isPipPermissionGranted(): Boolean {
    val appOps = getSystemService(Context.APP_OPS_SERVICE) as AppOpsManager
    @Suppress("DEPRECATION")
    return appOps.checkOpNoThrow(AppOpsManager.OPSTR_PICTURE_IN_PICTURE, applicationInfo.uid, packageName) ==
      AppOpsManager.MODE_ALLOWED
  }

  @RequiresApi(Build.VERSION_CODES.O)
  private fun buildPipParams(width: Int, height: Int, autoEnterEnabled: Boolean? = null): PictureInPictureParams {
    val (w, h) = if (width <= 0 || height <= 0) {
      Pair(16, 9)
    } else {
      val ratio = width.toFloat() / height.toFloat()
      when {
        ratio < 1f / 2.39f -> Pair(100, 239)
        ratio > 2.39f -> Pair(239, 100)
        else -> Pair(width, height)
      }
    }
    val builder = PictureInPictureParams.Builder().setAspectRatio(Rational(w, h))
    if (autoEnterEnabled != null && Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
      builder.setAutoEnterEnabled(autoEnterEnabled)
    }
    return builder.build()
  }

  /** Audiobooks' own mpv audio core (upstream ships one; VyseTV needs two). */
  class MpvAudio2PlayerPlugin : MpvPlayerPlugin(channelBase = "vyse/mpv_audio_player_2", audioOnly = true)

  /** Radios' own mpv audio core (`vyse/mpv_audio_player_3`), independent of music and audiobooks. */
  class MpvAudio3PlayerPlugin : MpvPlayerPlugin(channelBase = "vyse/mpv_audio_player_3", audioOnly = true)

  /** Decodes stretches of a video's sound to a file (ao=pcm) for subtitle sync by ear. */
  class MpvAudioListenerPlugin : MpvPlayerPlugin(channelBase = "vyse/mpv_audio_listener", audioOnly = true)

  companion object {
    /** Screens of the app open now (the media service lets the kept engine go only with none). */
    @Volatile private var alive = 0

    /**
     * Whether the app's controller setting is on (lib/dpad/gamepad.dart says so once, at its
     * start). Kept with the engine rather than the screen: on a phone the engine outlives it.
     */
    private var gamepadOn = false

    private const val KEPT_ENGINE = "vyse_main"

    /** Nothing plays and no screen of the app is open: the engine kept for playing goes. */
    fun releaseKeptEngineIfClosed() {
      if (alive > 0) return
      val engine = FlutterEngineCache.getInstance().get(KEPT_ENGINE) ?: return
      FlutterEngineCache.getInstance().remove(KEPT_ENGINE)
      engine.destroy()
    }

    private const val TAG = "VyseMainActivity"

    private const val VOICE_REQUEST = 7301
    private const val FILE_REQUEST = 7302
    private const val COOKIE_REQUEST = 7303
    private const val STORAGE_REQUEST = 7304
    private const val MAX_PICKED_BYTES = 150L shl 20
    private const val MAX_BOOK_BYTES = 400L shl 20

    // about 2.2 GB: above what 2 GB boxes report, below 3 GB ones (upstream's line)
    private const val LOW_MEM_THRESHOLD_BYTES = 2252L shl 20

    // repairs of a keyboard left without a typing session (see consumeLeakedImeNavigationKey)
    private const val IME_LEAK_RESTART_BUDGET = 2
    private const val IME_LEAK_RESTART_MIN_INTERVAL_MS = 1000L
  }
}
