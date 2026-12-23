package com.youpipe.music

import com.squareup.okhttp.OkHttpClient
import com.squareup.okhttp.Request
import org.junit.After
import org.junit.Assert.assertArrayEquals
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test
import java.io.BufferedInputStream
import java.io.BufferedOutputStream
import java.io.IOException
import java.net.InetAddress
import java.net.ServerSocket
import java.util.Collections
import java.util.concurrent.Executors
import java.util.concurrent.TimeUnit

/**
 * [StreamRelay] read over a real socket by OkHttp 2.7.5, the HTTP client behind Android's
 * HttpURLConnection, with a read timeout much shorter than the interruptions.
 */
class StreamRelayTest {
    private val file = ByteArray(5_000) { (it * 7).toByte() }
    private val pool = Executors.newCachedThreadPool()
    private val server = ServerSocket(0, 50, InetAddress.getByName("127.0.0.1"))
    private val log = Collections.synchronizedList(mutableListOf<String>())

    @After
    fun close() {
        server.close()
        pool.shutdownNow()
    }

    private fun stream(renew: ((Long?) -> String?)? = null) =
        StreamRelay.Stream("old", "audio/webm", file.size.toLong(), renew) { log.add(it) }

    private fun serve(
        stream: StreamRelay.Stream,
        patienceMs: Long = 10_000,
        fetch: (url: String, start: Long) -> Unit,
    ) {
        val relay =
            StreamRelay(
                pool,
                fetch = { url, start, end ->
                    fetch(url, start)
                    file.copyOfRange(start.toInt(), end.toInt() + 1)
                },
                sizeOf = { file.size.toLong() },
                chunkSize = 1_000,
                startPatienceMs = patienceMs,
                bodyPatienceMs = patienceMs,
                keepAliveMs = 100,
                retryDelayMs = 50,
                reportAfterMs = 500,
            )
        pool.execute {
            while (!server.isClosed) {
                val socket = runCatching { server.accept() }.getOrNull() ?: break
                pool.execute {
                    runCatching {
                        socket.use {
                            val request = MiniHttp.readRequest(BufferedInputStream(it.getInputStream()))!!
                            relay.serve(request, stream, BufferedOutputStream(it.getOutputStream()))
                        }
                    }
                }
            }
        }
    }

    private fun get(range: String? = null): Pair<Int, ByteArray> {
        val client = OkHttpClient().apply { setReadTimeout(500, TimeUnit.MILLISECONDS) }
        val request = Request.Builder().url("http://127.0.0.1:${server.localPort}/s/t")
        range?.let { request.header("Range", it) }
        val response = client.newCall(request.build()).execute()
        return response.code() to response.body().bytes()
    }

    /** Fails like a phone with no network for [ms] after the first call. */
    private fun outage(ms: Long): () -> Unit {
        var began = 0L
        return {
            if (began == 0L) began = System.nanoTime()
            if (System.nanoTime() - began < ms * 1_000_000) throw IOException("secret address")
        }
    }

    @Test
    fun `passes the file and its ranges on`() {
        serve(stream()) { _, _ -> }
        assertArrayEquals(file, get().second)
        val (code, part) = get("bytes=1500-3700")
        assertEquals(206, code)
        assertArrayEquals(file.copyOfRange(1500, 3701), part)
        assertTrue(log.isEmpty())
    }

    @Test
    fun `an outage mid-song longer than the player's timeout goes unnoticed`() {
        val signal = outage(1_500)
        serve(stream()) { _, start -> if (start == 2_000L) signal() }
        assertArrayEquals(file, get().second)
        assertEquals(1, log.size)
        assertTrue(log.single(), log.single().startsWith("Stream interrupted for 1 s (IOException)"))
    }

    @Test
    fun `an outage before the first byte is waited out too`() {
        val signal = outage(1_500)
        serve(stream()) { _, _ -> signal() }
        val (code, body) = get("bytes=0-")
        assertEquals(206, code)
        assertArrayEquals(file, body)
    }

    @Test
    fun `one hanging request doesn't time the player out`() {
        serve(stream()) { _, start -> if (start == 1_000L) Thread.sleep(1_500) }
        assertArrayEquals(file, get().second)
    }

    @Test
    fun `a link refused mid-song is renewed for the same file`() {
        val sizes = mutableListOf<Long?>()
        val renew = { size: Long? ->
            sizes.add(size)
            "new"
        }
        serve(stream(renew)) { url, start -> if (url == "old" && start >= 2_000) throw UpstreamException(403) }
        assertArrayEquals(file, get().second)
        assertEquals(listOf<Long?>(5_000L), sizes)
        assertEquals(listOf("Stream link refused (HTTP 403), using a new one"), log)
    }

    @Test
    fun `renewing waits for the network`() {
        val signal = outage(1_000)
        val renew = { _: Long? ->
            signal()
            "new"
        }
        serve(stream(renew)) { url, _ -> if (url == "old") throw UpstreamException(403) }
        assertArrayEquals(file, get().second)
    }

    @Test
    fun `a refusal that can't be renewed reaches the player at once`() {
        serve(stream()) { _, _ -> throw UpstreamException(403) }
        assertEquals(403, get().first)
        assertEquals(listOf("Stream failed: HTTP 403, after 0 s"), log)
    }

    @Test
    fun `several dead links in a row are replaced`() {
        var renewals = 0
        serve(stream { "new${++renewals}" }) { url, _ -> if (url != "new4") throw UpstreamException(403) }
        assertArrayEquals(file, get().second)
        assertEquals(4, renewals)
    }

    @Test
    fun `new links that are refused too are given up on, for the player's retries as well`() {
        var renewals = 0
        serve(stream { "new${++renewals}" }) { _, _ -> throw UpstreamException(403) }
        assertEquals(403, get().first)
        assertEquals(403, get().first)
        assertEquals(5, renewals)
    }

    @Test
    fun `gives up when the signal stays away, without logging addresses`() {
        serve(stream(), patienceMs = 700) { _, _ -> throw IOException("secret address") }
        assertEquals(502, get().first)
        assertEquals(listOf("Stream failed: IOException, after 0 s"), log)
    }

    @Test
    fun `stops trying once the player has gone`() {
        var calls = 0
        serve(stream()) { _, start ->
            if (start >= 1_000) {
                calls++
                throw IOException()
            }
        }
        java.net.Socket("127.0.0.1", server.localPort).use {
            it.getOutputStream().write("GET /s/t HTTP/1.1\r\n\r\n".toByteArray())
            it.getInputStream().read()
            Thread.sleep(300)
        }
        Thread.sleep(1_000)
        val after = calls
        Thread.sleep(700)
        assertEquals(after, calls)
        assertTrue(log.isEmpty())
    }
}
