package com.vyse.vyse_tv

import android.content.Intent
import android.content.pm.ActivityInfo
import android.os.Build
import android.os.Bundle
import android.view.WindowManager
import androidx.core.view.WindowCompat
import androidx.core.view.WindowInsetsCompat
import androidx.core.view.WindowInsetsControllerCompat
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

/**
 * Runs a video player in its own OS process (`:player`) and Recents task card so the user
 * can browse the main VyseTV app separately, switch via Recents, or use Android split-screen
 * and freeform windows natively.
 */
class PlayerWindowActivity : MainActivity() {
  private var payloadPath: String? = null

  private fun applyImmersiveFullscreen() {
    if (isInMultiWindowMode) return
    WindowCompat.setDecorFitsSystemWindows(window, false)
    window.clearFlags(WindowManager.LayoutParams.FLAG_FORCE_NOT_FULLSCREEN)
    @Suppress("DEPRECATION")
    window.addFlags(WindowManager.LayoutParams.FLAG_FULLSCREEN)
    if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P) {
      val lp = window.attributes
      lp.layoutInDisplayCutoutMode = WindowManager.LayoutParams.LAYOUT_IN_DISPLAY_CUTOUT_MODE_SHORT_EDGES
      window.attributes = lp
    }
    val controller = WindowCompat.getInsetsController(window, window.decorView)
    controller.systemBarsBehavior = WindowInsetsControllerCompat.BEHAVIOR_SHOW_TRANSIENT_BARS_BY_SWIPE
    controller.hide(WindowInsetsCompat.Type.systemBars())
  }

  override fun onCreate(savedInstanceState: Bundle?) {
    payloadPath = intent?.getStringExtra(EXTRA_PAYLOAD_PATH)
    super.onCreate(savedInstanceState)
    applyImmersiveFullscreen()
  }

  override fun onResume() {
    super.onResume()
    applyImmersiveFullscreen()
  }

  override fun onWindowFocusChanged(hasFocus: Boolean) {
    super.onWindowFocusChanged(hasFocus)
    if (hasFocus) applyImmersiveFullscreen()
  }

  override fun onNewIntent(intent: Intent) {
    super.onNewIntent(intent)
    val next = intent.getStringExtra(EXTRA_PAYLOAD_PATH)
    if (!next.isNullOrBlank() && next != payloadPath) {
      // Restart this task cleanly with the new payload so playback swaps without stale state.
      setIntent(intent)
      recreate()
    }
  }

  override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
    super.configureFlutterEngine(flutterEngine)
    MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "vyse/player_window").setMethodCallHandler { call, result ->
      when (call.method) {
        "closeWindow" -> {
          returnToMainApp()
          result.success(true)
        }
        else -> result.notImplemented()
      }
    }
  }

  private fun returnToMainApp() {
    requestedOrientation = ActivityInfo.SCREEN_ORIENTATION_UNSPECIFIED
    try {
      val back = Intent(this, MainActivity::class.java).apply {
        addFlags(Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_REORDER_TO_FRONT or Intent.FLAG_ACTIVITY_SINGLE_TOP)
      }
      startActivity(back)
    } catch (_: Exception) {}
    finishAndRemoveTask()
  }

  override fun onDestroy() {
    requestedOrientation = ActivityInfo.SCREEN_ORIENTATION_UNSPECIFIED
    super.onDestroy()
  }

  override fun provideFlutterEngine(context: android.content.Context): FlutterEngine? = null

  override fun shouldDestroyEngineWithHost(): Boolean = true

  override fun getDartEntrypointArgs(): List<String> {
    val p = payloadPath
    return if (!p.isNullOrBlank()) listOf("--player-window", p) else emptyList()
  }

  companion object {
    const val EXTRA_PAYLOAD_PATH = "player_window_payload_path"
  }
}
