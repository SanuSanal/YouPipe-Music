package com.youpipe.music

import java.io.IOException
import java.io.OutputStream
import java.util.concurrent.Callable
import java.util.concurrent.ExecutionException
import java.util.concurrent.ExecutorService
import java.util.concurrent.TimeUnit
import java.util.concurrent.TimeoutException
import java.util.concurrent.atomic.AtomicBoolean

/** An HTTP error from googlevideo. */
internal class UpstreamException(
    val code: Int,
) : IOException("HTTP $code")

/**
 * Relays one upstream file to a local player, riding out what happens to a phone on the move
 * (docs/streaming.md): short losses of signal, and URLs that YouTube refuses (dead from the
 * start, or the phone's IP address changed).
 *
 * It matters because ExoPlayer gives up on a song after 3 quick retries (about 3 s), however much is
 * still buffered; the music then stops when that buffer runs out, long after the signal is back.
 *
 * No Android classes here, so it runs in plain unit tests.
 */
internal class StreamRelay(
    private val pool: ExecutorService,
    /** Bytes `start`..`end` of a URL; throws [UpstreamException] for an HTTP error. */
    private val fetch: (url: String, start: Long, end: Long) -> ByteArray,
    private val sizeOf: (url: String) -> Long,
    private val chunkSize: Long = Googlevideo.CHUNK,
    /** How long to keep trying before the response has started, and in the middle of it. */
    private val startPatienceMs: Long = 45_000,
    private val bodyPatienceMs: Long = 180_000,
    /** Below ExoPlayer's 8 s read timeout. */
    private val keepAliveMs: Long = 4_000,
    private val retryDelayMs: Long = 1_000,
    /** Shorter interruptions aren't worth a line in the Error log. */
    private val reportAfterMs: Long = 5_000,
) {
    class Stream(
        @Volatile var url: String,
        val mime: String,
        @Volatile var size: Long?,
        /** A new URL for the same file (of the given size, when known); null when there's none. */
        private val renew: ((size: Long?) -> String?)? = null,
        /** For the Error log. */
        val report: (String) -> Unit = {},
    ) {
        /** New URLs in a row that were refused as well. */
        private var renewals = 0

        /** Replaces the [refused] URL, unless another request already has. False when there's no other to try. */
        @Synchronized
        fun renewFrom(
            refused: String,
            reason: String,
        ): Boolean {
            if (url != refused) return true
            if (renewals >= MAX_RENEWALS) return false
            url = renew?.invoke(size) ?: return false
            renewals++
            report("Stream link refused ($reason), using a new one")
            return true
        }

        @Synchronized
        fun worked(used: String) {
            if (url == used) renewals = 0
        }
    }

    fun serve(
        request: MiniHttp.Request,
        stream: Stream,
        out: OutputStream,
    ) {
        // Interim responses keep the player waiting while the first chunk is on its way. The real head
        // comes after it, so a failure still reaches the player as an HTTP error.
        val stillHere = {
            out.write("HTTP/1.1 100 Continue\r\n\r\n".toByteArray(Charsets.ISO_8859_1))
            out.flush()
        }
        val rangeHeader = request.headers["range"]
        val size: Long
        val start: Long
        val end: Long
        var chunk: ByteArray
        try {
            size = stream.size ?: steadily(stream, startPatienceMs, stillHere, sizeOf).also { stream.size = it }
            val range = MiniHttp.parseRange(rangeHeader, size)
            start = range.first
            end = range.second
            chunk = steadily(stream, startPatienceMs, stillHere) { fetch(it, start, minOf(end, start + chunkSize - 1)) }
        } catch (e: UpstreamException) {
            fail(out, e.code.takeIf { it in 400..599 } ?: 502)
            return
        } catch (e: IOException) {
            fail(out, 502)
            return
        }
        val headers =
            buildMap {
                put("Content-Type", stream.mime)
                put("Content-Length", (end - start + 1).toString())
                put("Accept-Ranges", "bytes")
                if (rangeHeader != null) put("Content-Range", "bytes $start-$end/$size")
            }
        if (rangeHeader != null) {
            MiniHttp.writeHead(out, 206, "Partial Content", headers)
        } else {
            MiniHttp.writeHead(out, 200, "OK", headers)
        }
        if (request.method == "HEAD") {
            out.flush()
            return
        }
        var offset = start
        while (true) {
            offset += chunk.size
            if (offset > end || chunk.isEmpty()) {
                out.write(chunk)
                break
            }
            // The chunk's last bytes are held back and handed over one at a time while the next chunk
            // is delayed: that keeps the player's read from timing out.
            var sent = maxOf(0, chunk.size - RESERVE)
            out.write(chunk, 0, sent)
            out.flush()
            val from = offset
            val next =
                steadily(
                    stream,
                    bodyPatienceMs,
                    waiting = {
                        if (sent < chunk.size) {
                            out.write(chunk, sent++, 1)
                            out.flush()
                        }
                    },
                ) { fetch(it, from, minOf(end, from + chunkSize - 1)) }
            // Still failing after all that closes the connection; ExoPlayer then asks again from where it is.
            out.write(chunk, sent, chunk.size - sent)
            chunk = next
        }
        out.flush()
    }

    /**
     * Runs [get] in the background with [retrying], calling [waiting] every [keepAliveMs] meanwhile. When
     * [waiting] fails, the player has closed the connection, and the work is dropped.
     */
    private fun <T> steadily(
        stream: Stream,
        patienceMs: Long,
        waiting: () -> Unit,
        get: (url: String) -> T,
    ): T {
        val dropped = AtomicBoolean()
        val work = pool.submit(Callable { retrying(stream, patienceMs, dropped, get) })
        try {
            while (true) {
                try {
                    return work.get(keepAliveMs, TimeUnit.MILLISECONDS)
                } catch (_: TimeoutException) {
                    waiting()
                }
            }
        } catch (e: ExecutionException) {
            throw e.cause ?: e
        } finally {
            dropped.set(true)
            work.cancel(true)
        }
    }

    /**
     * Runs [get] until it works, for up to [patienceMs]. A refused URL is replaced with a new one; no
     * network and server errors are tried again; anything else fails at once.
     */
    private fun <T> retrying(
        stream: Stream,
        patienceMs: Long,
        dropped: AtomicBoolean,
        get: (url: String) -> T,
    ): T {
        val began = System.nanoTime()

        fun elapsedMs() = TimeUnit.NANOSECONDS.toMillis(System.nanoTime() - began)

        fun giveUp(e: IOException): Nothing {
            stream.report("Stream failed: ${describe(e)}, after ${elapsedMs() / 1000} s")
            throw e
        }

        var attempts = 0
        var interruption: IOException? = null
        while (true) {
            val url = stream.url
            try {
                val result = get(url)
                stream.worked(url)
                interruption?.takeIf { elapsedMs() >= reportAfterMs }?.let {
                    stream.report("Stream interrupted for ${elapsedMs() / 1000} s (${describe(it)}), then carried on")
                }
                return result
            } catch (e: IOException) {
                if (dropped.get()) throw e
                var problem = e
                if (e is UpstreamException && e.code in REFUSED) {
                    try {
                        if (!stream.renewFrom(url, describe(e))) giveUp(e)
                        continue
                    } catch (offline: IOException) {
                        if (offline === e || dropped.get()) throw offline
                        problem = offline
                    }
                } else if (e is UpstreamException && e.code != 429 && e.code < 500) {
                    giveUp(e)
                }
                interruption = problem
                if (elapsedMs() >= patienceMs) giveUp(problem)
                Thread.sleep(minOf(retryDelayMs shl minOf(attempts++, 10), retryDelayMs * 5))
            }
        }
    }

    companion object {
        /** Bytes held back per chunk; at one per [keepAliveMs] they outlast [bodyPatienceMs]. */
        private const val RESERVE = 256

        /** An expired URL, or one bound to an IP address the phone no longer has. */
        private val REFUSED = setOf(403, 404, 410)

        /**
         * YouTube hands out links that are refused from the start: 7 of 24 while testing on
         * 2026-12-23, once three in a row. Counted per song, not per request, so the player's own
         * retries don't ask YouTube for ever more.
         */
        private const val MAX_RENEWALS = 5

        /** Without the exception's message, which can hold IP addresses: users post the Error log publicly. */
        private fun describe(e: IOException) = if (e is UpstreamException) "HTTP ${e.code}" else e.javaClass.simpleName

        fun fail(
            out: OutputStream,
            code: Int,
        ) {
            MiniHttp.writeHead(out, code, "Error", emptyMap())
            out.flush()
        }
    }
}
