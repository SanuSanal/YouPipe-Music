package com.youpipe.music

import android.os.Handler
import android.os.Looper
import android.util.Log
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel
import java.io.BufferedInputStream
import java.io.BufferedOutputStream
import java.io.IOException
import java.net.InetAddress
import java.net.ServerSocket
import java.net.Socket
import java.util.UUID
import java.util.concurrent.Executors
import java.util.concurrent.TimeUnit

/**
 * Serves googlevideo streams to the phone's own players from 127.0.0.1 (docs/streaming.md): songs
 * (just_audio's ExoPlayer) and video mode (video_player's ExoPlayer: the muxed 360p stream, and each
 * stream of the HD manifest).
 *
 * ExoPlayer reads a stream with one open-ended request, which googlevideo throttles to about twice
 * real time, so the player's 3–5 minute buffer never filled (about 50 s ahead was measured). This
 * proxy fetches the same URL in 1 MB ranges with its client's User-Agent, like the downloader and
 * the cast relay, and those arrive at full speed: a whole song in about 2 s. Going through
 * [Googlevideo.client] also keeps playback on the address family extraction used
 * ([Googlevideo.preferIpv4]); ExoPlayer would connect in the system's order.
 *
 * [StreamRelay] does the relaying, and rides out lost signal and refused URLs.
 *
 * It listens on the loopback address only, and serves only URLs registered through the channel.
 */
object PlaybackProxy {
    private const val CHANNEL = "youpipe/playback_proxy"
    private const val TAG = "YouPipePlaybackProxy"

    /**
     * Tokens kept: the current and the preloaded song, or a video's HD manifest (up to about 8 streams), plus a few
     * that a retry may still use.
     */
    private const val KEEP_TOKENS = 64

    private val pool = Executors.newCachedThreadPool()
    private val relay = StreamRelay(pool, ::fetch, ::sizeOf)
    private val streams = LinkedHashMap<String, StreamRelay.Stream>()
    private var server: ServerSocket? = null
    private val mainHandler = Handler(Looper.getMainLooper())

    // Notices a dead connection sooner than the shared 30 s; same connection pool.
    private val client by lazy {
        Googlevideo.client
            .newBuilder()
            .connectTimeout(10, TimeUnit.SECONDS)
            .readTimeout(10, TimeUnit.SECONDS)
            .build()
    }

    fun register(messenger: BinaryMessenger) {
        val channel = MethodChannel(messenger, CHANNEL)
        channel.setMethodCallHandler { call, result ->
            when (call.method) {
                "url" -> {
                    val url = call.argument<String>("url")
                    if (url.isNullOrBlank()) {
                        result.error("BAD_ARGS", "url is required", null)
                        return@setMethodCallHandler
                    }
                    val mime = call.argument<String>("mimeType") ?: "application/octet-stream"
                    val size = call.argument<Number>("contentLength")?.toLong()?.takeIf { it > 0 }
                    // For songs: what to ask YouTube for when it refuses the URL (a changed IP address).
                    val videoId = call.argument<String>("videoId")
                    val itag = call.argument<Int>("itag")
                    val stream =
                        StreamRelay.Stream(
                            url,
                            mime,
                            size,
                            renew =
                                if (videoId == null || itag == null) {
                                    null
                                } else {
                                    { known -> StreamExtractorChannel.renewAudioUrl(videoId, itag, known) }
                                },
                            report = { message ->
                                mainHandler.post {
                                    channel.invokeMethod("log", mapOf("message" to message, "videoId" to videoId))
                                }
                            },
                        )
                    try {
                        result.success(urlFor(stream))
                    } catch (e: IOException) {
                        result.error("PROXY_FAILED", e.message ?: "Proxy unavailable", null)
                    }
                }

                else -> result.notImplemented()
            }
        }
    }

    /** A loopback URL that serves [stream]. */
    @Synchronized
    private fun urlFor(stream: StreamRelay.Stream): String {
        val socket =
            server?.takeIf { !it.isClosed }
                // 127.0.0.1 itself: getLoopbackAddress() is ::1 on Android, which the URL wouldn't reach.
                ?: ServerSocket(0, 50, InetAddress.getByName("127.0.0.1")).also {
                    server = it
                    pool.execute { accept(it) }
                }
        val token = UUID.randomUUID().toString().replace("-", "")
        streams[token] = stream
        while (streams.size > KEEP_TOKENS) streams.remove(streams.keys.first())
        return "http://127.0.0.1:${socket.localPort}/s/$token"
    }

    private fun accept(socket: ServerSocket) {
        while (!socket.isClosed) {
            val client = runCatching { socket.accept() }.getOrNull() ?: break
            pool.execute { runCatching { serve(client) }.onFailure { Log.d(TAG, "request ended: $it") } }
        }
    }

    private fun serve(client: Socket) =
        client.use { socket ->
            socket.soTimeout = 30_000
            val request = MiniHttp.readRequest(BufferedInputStream(socket.getInputStream())) ?: return
            val out = BufferedOutputStream(socket.getOutputStream(), 64 * 1024)
            val token = request.path?.takeIf { it.startsWith("/s/") }?.removePrefix("/s/")?.substringBefore('?')
            val stream = synchronized(this) { token?.let { streams[it] } }
            if (stream == null || (request.method != "GET" && request.method != "HEAD")) {
                StreamRelay.fail(out, 404)
                return
            }
            relay.serve(request, stream, out)
        }

    private fun sizeOf(url: String): Long =
        Googlevideo.range(url, 0, 0, client).use { response ->
            if (!response.isSuccessful) throw UpstreamException(response.code)
            Googlevideo.totalSize(response) ?: throw IOException("Unknown size")
        }

    /**
     * One chunk (at most [Googlevideo.CHUNK] bytes), read in full before it's passed
     * on: the upstream connection never sits idle while the player isn't reading (its buffer is
     * full), which googlevideo would close.
     */
    private fun fetch(
        url: String,
        start: Long,
        end: Long,
    ): ByteArray =
        Googlevideo.range(url, start, end, client).use { response ->
            if (!response.isSuccessful) throw UpstreamException(response.code)
            response.body?.bytes() ?: ByteArray(0)
        }
}
