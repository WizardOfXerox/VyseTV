package com.vyse.cloudstream.engine

import android.content.Context
import android.util.Log
import com.lagradost.cloudstream3.CloudStreamApp
import dev.akash.cs3engine.Engine
import dev.akash.cs3engine.android.AndroidPluginLoader
import dev.akash.cs3engine.android.PluginCrashGuard
import dev.akash.cs3engine.android.browserAgent
import dev.akash.cs3engine.host.HostHooks
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.launch
import java.util.function.Consumer

/**
 * The engine as VyseTV's service makes it, by name: [send] takes one JSON request, [out] gets each answer and event, in
 * any order and from any thread. [context]'s class loader and resources are this file's. No extension's window is ever
 * shown: there is no activity in the service's process.
 */
class PackEntry(context: Context, private val out: Consumer<String>) {
    private val scope = CoroutineScope(SupervisorJob() + Dispatchers.IO)
    private val engine: Engine

    init {
        HostHooks.log = { Log.i("VyseCloudStream", it) }
        HostHooks.toast = { Log.i("VyseCloudStream", "toast: $it") }
        HostHooks.event = { out.accept(it) }
        HostHooks.browserAgent = { runCatching { browserAgent(context) }.getOrNull() }
        CloudStreamApp.installContext(context)
        engine = Engine(AndroidPluginLoader(context), { context }, "android")
        PluginCrashGuard.install(engine::pluginIn, windows = { emptyList() }, fragments = { null })
    }

    fun send(line: String) {
        scope.launch {
            out.accept(
                try {
                    engine.respond(line)
                } catch (t: Throwable) {
                    Engine.answerFailure(line, t)
                },
            )
        }
    }
}
