package com.vyse.cloudstream

import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.content.ServiceConnection
import android.os.Build
import android.os.Handler
import android.os.IBinder
import android.os.Looper
import android.os.Parcel
import android.os.ParcelFileDescriptor
import io.flutter.embedding.engine.plugins.FlutterPlugin
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.util.concurrent.Executors

/**
 * The app's end of the line to [EngineService] (`vyse/cloudstream`): start{run, apk, data}, send{run, line}, stop{run},
 * forget (the settings extensions kept);
 * and to Dart line{run, line} and ended{run, why}. `run` is Dart's number for one engine, so that nothing of one that
 * has ended is taken for the next one's.
 */
class CloudStreamPlugin : FlutterPlugin, MethodChannel.MethodCallHandler {
    private lateinit var channel: MethodChannel
    private lateinit var app: Context
    private val main = Handler(Looper.getMainLooper())
    private val runs = HashMap<Int, Run>()

    override fun onAttachedToEngine(binding: FlutterPlugin.FlutterPluginBinding) {
        app = binding.applicationContext
        channel = MethodChannel(binding.binaryMessenger, "vyse/cloudstream")
        channel.setMethodCallHandler(this)
    }

    override fun onDetachedFromEngine(binding: FlutterPlugin.FlutterPluginBinding) {
        channel.setMethodCallHandler(null)
        runs.values.toList().forEach { it.end("the app closed") }
    }

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        val id = call.argument<Int>("run") ?: return result.error("run", "which engine?", null)
        when (call.method) {
            "start" -> Run(id, call.argument<String>("apk")!!, call.argument<String>("data")!!, result).also { runs[id] = it }.start()
            "send" -> {
                runs[id]?.send(call.argument<String>("line")!!)
                result.success(null)
            }
            "stop" -> {
                runs[id]?.end("closed")
                result.success(null)
            }
            "forget" -> {
                File(app.applicationInfo.dataDir, "shared_prefs").list().orEmpty()
                    .filter { it.startsWith(EngineContext.PREFS) && it.endsWith(".xml") }
                    .forEach { app.deleteSharedPreferences(it.removeSuffix(".xml")) }
                result.success(null)
            }
            else -> result.notImplemented()
        }
    }

    /** One engine, from [start] to [end]. All on the main thread but the reading and writing. */
    private inner class Run(val id: Int, val apk: String, val home: String, var starting: MethodChannel.Result?) : ServiceConnection {
        private val writer = Executors.newSingleThreadExecutor()
        private var line: ParcelFileDescriptor? = null
        private var out: java.io.OutputStream? = null
        private var bound = false
        private var over = false
        private var told = false
        private var process: IBinder? = null

        fun start() {
            // Bound plainly, the engine would be as dear to Android as the film on screen. On a TV short of memory it
            // is the engine that has to go first: the next search starts it again.
            val spare = if (Build.VERSION.SDK_INT >= 30) Context.BIND_NOT_PERCEPTIBLE else 0
            bound = try {
                app.bindService(Intent(app, EngineService::class.java), this, Context.BIND_AUTO_CREATE or spare)
            } catch (e: RuntimeException) {
                false // (Android, or the maker's own version of it, won't have it)
            }
            if (!bound) end("Android did not start its process")
        }

        override fun onServiceConnected(name: ComponentName, service: IBinder) {
            if (over) return
            if (line != null) return end("its process was started anew") // (the engine it had is gone)
            process = service
            val (ours, theirs) = ParcelFileDescriptor.createReliableSocketPair()
            line = ours
            out = ParcelFileDescriptor.AutoCloseOutputStream(ours.dup())
            val data = Parcel.obtain()
            val taken = try {
                data.writeString(apk)
                data.writeString(home)
                theirs.writeToParcel(data, 0)
                service.transact(EngineService.START, data, null, IBinder.FLAG_ONEWAY)
            } catch (e: Exception) {
                false
            } finally {
                data.recycle()
                theirs.close()
            }
            if (!taken) return end("its process did not take the line")
            Thread({ read(ours) }, "cloudstream-line").start()
            starting?.success(null)
            starting = null
        }

        private fun read(from: ParcelFileDescriptor) {
            runCatching {
                ParcelFileDescriptor.AutoCloseInputStream(from).bufferedReader().forEachLine { text ->
                    main.post { if (!over) channel.invokeMethod("line", mapOf("run" to id, "line" to text)) }
                }
            }
            main.post { end("its process ended") }
        }

        fun send(text: String) {
            val to = out ?: return
            writer.execute {
                runCatching {
                    to.write((text + "\n").toByteArray())
                    to.flush()
                }
            }
        }

        override fun onServiceDisconnected(name: ComponentName) = end("its process ended")

        fun end(why: String) {
            if (over) return
            over = true
            runs.remove(id)
            writer.execute { runCatching { out?.close() } }
            writer.shutdown()
            // Both ways at once: the engine's reading ends, and so does ours.
            runCatching { line?.fileDescriptor?.let { android.system.Os.shutdown(it, android.system.OsConstants.SHUT_RDWR) } }
            if (bound) runCatching { app.unbindService(this) }
            starting?.error("start", why, null)
            starting = null
            // Told once the process is gone, for the next engine needs a new one.
            val tell = Runnable {
                if (!told) {
                    told = true
                    channel.invokeMethod("ended", mapOf("run" to id, "why" to why))
                }
            }
            val gone = runCatching { process?.linkToDeath({ main.post(tell) }, 0) ?: tell.run() }
            if (gone.isFailure) tell.run() else main.postDelayed(tell, 2000)
        }
    }
}
