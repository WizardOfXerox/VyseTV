package dev.akash.cs3engine.host

import java.util.concurrent.atomic.AtomicInteger

/**
 * How many requests extensions wait on now, over CloudStream's shared clients. Whose they are isn't known: work an
 * extension started aside, in a scope of its own, says nothing of where it comes from.
 */
object RunningRequests {
    private val running = AtomicInteger()

    val any: Boolean get() = running.get() > 0

    inline fun <T> count(request: () -> T): T {
        began()
        try {
            return request()
        } finally {
            ended()
        }
    }

    fun began() {
        running.incrementAndGet()
    }

    fun ended() {
        running.decrementAndGet()
    }
}
