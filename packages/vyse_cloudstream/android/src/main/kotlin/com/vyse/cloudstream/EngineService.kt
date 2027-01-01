package com.vyse.cloudstream

import android.app.Service
import android.content.Context
import android.content.Intent
import android.os.Binder
import android.os.Build
import android.os.IBinder
import android.os.Parcel
import android.os.ParcelFileDescriptor
import android.os.Process
import android.util.Log
import android.webkit.WebView
import dalvik.system.PathClassLoader
import java.io.File
import java.util.function.Consumer

/**
 * The process the CloudStream engine runs in. The app binds to it and hands it the engine's file, its folder and one end
 * of a line ([START]); requests come in on that line and answers go out, a JSON text to each. Once the app's end is
 * closed, by the app or by its death, this process ends itself.
 */
class EngineService : Service() {
    private var begun = false

    override fun onCreate() {
        super.onCreate()
        // The app's own pages are in the app's process, and Android wants each process's apart.
        if (Build.VERSION.SDK_INT >= 28) runCatching { WebView.setDataDirectorySuffix("cloudstream") }
    }

    private val binder = object : Binder() {
        override fun onTransact(code: Int, data: Parcel, reply: Parcel?, flags: Int): Boolean {
            if (code != START) return super.onTransact(code, data, reply, flags)
            val apk = File(data.readString()!!)
            val home = File(data.readString()!!)
            val line = ParcelFileDescriptor.CREATOR.createFromParcel(data)
            // One engine to a process: extensions put things in places all of it shares.
            if (begun) return false.also { line.close() }
            begun = true
            Thread({ serve(apk, home, line) }, "cloudstream").start()
            reply?.writeNoException()
            return true
        }
    }

    override fun onBind(intent: Intent?): IBinder = binder

    private fun serve(apk: File, home: File, line: ParcelFileDescriptor) {
        try {
            home.mkdirs()
            // Android 14 opens code only from a file that nothing can write to.
            apk.setReadOnly()
            // Android's own classes above it and nothing of the app's: the engine brings all it needs.
            val classes = PathClassLoader(apk.path, null, Context::class.java.classLoader)
            val context = EngineContext(applicationContext, classes, apk, home)
            Thread.currentThread().contextClassLoader = classes
            val out = ParcelFileDescriptor.AutoCloseOutputStream(line.dup()).buffered()
            val write = Consumer<String> { text ->
                val bytes = text.toByteArray()
                synchronized(out) {
                    runCatching {
                        out.write(bytes)
                        out.write('\n'.code)
                        out.flush()
                    }
                }
            }
            val entry = classes.loadClass("com.vyse.cloudstream.engine.PackEntry")
            val engine = entry.getConstructor(Context::class.java, Consumer::class.java).newInstance(context, write)
            val send = entry.getMethod("send", String::class.java)
            ParcelFileDescriptor.AutoCloseInputStream(line).bufferedReader().forEachLine { if (it.isNotBlank()) send.invoke(engine, it) }
        } catch (t: Throwable) {
            Log.e("VyseCloudStream", "the engine did not run", (t as? java.lang.reflect.InvocationTargetException)?.cause ?: t)
        }
        Process.killProcess(Process.myPid())
    }

    companion object {
        const val START = IBinder.FIRST_CALL_TRANSACTION
    }
}
