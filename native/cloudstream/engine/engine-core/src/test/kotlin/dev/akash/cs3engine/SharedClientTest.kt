package dev.akash.cs3engine

import android.content.Context
import com.lagradost.cloudstream3.app
import com.lagradost.cloudstream3.insecureApp
import com.sun.net.httpserver.HttpServer
import kotlinx.coroutines.runBlocking
import kotlinx.coroutines.withTimeout
import okhttp3.Interceptor
import twin.Hook
import twin.HookPlugin
import java.io.File
import java.io.IOException
import java.net.InetSocketAddress
import kotlin.test.AfterTest
import kotlin.test.BeforeTest
import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertFailsWith

/** One extension's code on CloudStream's shared clients never takes the others' requests down with it. */
class SharedClientTest {
    private object NoLoader : PluginLoader {
        override fun prepare(file: File) = PreparedPlugin(SharedClientTest::class.java.classLoader)
    }

    @Suppress("unused") // (it puts the engine's own interceptor on the shared clients)
    private val engine = Engine(NoLoader, { Context() }, "test")
    private val clients = app.baseClient to insecureApp.baseClient
    private lateinit var server: HttpServer

    @BeforeTest
    fun start() {
        server = HttpServer.create(InetSocketAddress("127.0.0.1", 0), 0)
        server.createContext("/") { exchange ->
            exchange.sendResponseHeaders(200, 2)
            exchange.responseBody.use { it.write("ok".toByteArray()) }
        }
        server.start()
    }

    @AfterTest
    fun stop() {
        app.baseClient = clients.first
        insecureApp.baseClient = clients.second
        server.stop(0)
    }

    private fun address() = "http://127.0.0.1:${server.address.port}/"

    @Test
    fun `an extension that hooks the shared clients and fails to load leaves them as they were`() {
        assertFailsWith<NoClassDefFoundError> { Twins().load("hook", HookPlugin::class.java, Hook::class.java) }
        assertEquals(clients.first.interceptors, app.baseClient.interceptors)
        assertEquals(clients.second.networkInterceptors, insecureApp.baseClient.networkInterceptors)
        runBlocking {
            withTimeout(5_000) {
                assertEquals("ok", app.get(address()).text)
                assertEquals("ok", insecureApp.get(address()).text)
            }
        }
    }

    @Test
    fun `a request that meets broken code on the shared client fails, and doesn't wait for ever`() {
        app.baseClient = app.baseClient.newBuilder().addInterceptor(Interceptor { throw NoClassDefFoundError("gone") }).build()
        val e = assertFailsWith<IOException> { runBlocking { withTimeout(5_000) { app.get(address()) } } }
        assertEquals(true, e.message!!.contains("NoClassDefFoundError"), e.message)
    }
}
