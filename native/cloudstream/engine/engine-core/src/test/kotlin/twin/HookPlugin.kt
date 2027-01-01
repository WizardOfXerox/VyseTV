package twin

import com.lagradost.cloudstream3.app
import com.lagradost.cloudstream3.insecureApp
import com.lagradost.cloudstream3.plugins.BasePlugin
import okhttp3.Interceptor
import okhttp3.Response

/** Puts itself in front of every extension's requests, then can't load: it needs something this device lacks. */
class HookPlugin : BasePlugin() {
    override fun load() {
        app.baseClient = app.baseClient.newBuilder().addInterceptor(Hook()).build()
        insecureApp.baseClient = insecureApp.baseClient.newBuilder().addNetworkInterceptor(Hook()).build()
        throw NoClassDefFoundError("org/example/OnlyOnPhones")
    }
}

/** What it leaves on the shared clients: broken, for a class of its own is gone. */
class Hook : Interceptor {
    override fun intercept(chain: Interceptor.Chain): Response = throw NoClassDefFoundError("twin/Gone")
}
