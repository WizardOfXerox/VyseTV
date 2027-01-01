package com.vyse.vyse_tv

import android.content.Intent
import android.os.Bundle
import io.flutter.embedding.engine.FlutterEngine

/**
 * Runs a video player in its own OS process (`:player`) and Recents task card so the user
 * can browse the main VyseTV app separately, switch via Recents, or use Android split-screen
 * and freeform windows natively.
 */
class PlayerWindowActivity : MainActivity() {
  private var payloadPath: String? = null

  override fun onCreate(savedInstanceState: Bundle?) {
    payloadPath = intent?.getStringExtra(EXTRA_PAYLOAD_PATH)
    super.onCreate(savedInstanceState)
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
