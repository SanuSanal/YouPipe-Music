package com.youpipe.music

import android.content.Context
import android.net.ConnectivityManager
import android.net.Network
import android.net.NetworkCapabilities
import android.os.Handler
import android.os.Looper
import android.util.Log
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.EventChannel

/**
 * Follows the phone's connection (lib/data/network.dart), so Home and Explore can reload when it comes back and
 * the Error log can say what the phone was on: `{online, label}`, at once and on every change.
 */
object NetworkChannel {
    private const val CHANNEL = "youpipe/network"

    fun register(
        context: Context,
        messenger: BinaryMessenger,
    ) {
        val manager = context.applicationContext.getSystemService(ConnectivityManager::class.java)
        EventChannel(messenger, CHANNEL).setStreamHandler(Follower(manager))
    }

    private class Follower(
        private val manager: ConnectivityManager,
    ) : EventChannel.StreamHandler {
        private val mainHandler = Handler(Looper.getMainLooper())
        private var callback: ConnectivityManager.NetworkCallback? = null

        override fun onListen(
            arguments: Any?,
            events: EventChannel.EventSink,
        ) {
            onCancel(null)
            var last: Pair<Boolean, String>? = null

            // Capabilities also change with the signal strength: only real changes are passed on.
            fun send(
                from: ConnectivityManager.NetworkCallback,
                online: Boolean,
                label: String,
            ) = mainHandler.post {
                if (callback !== from || last == online to label) return@post
                last = online to label
                events.success(mapOf("online" to online, "label" to label))
            }

            val follower =
                object : ConnectivityManager.NetworkCallback() {
                    override fun onCapabilitiesChanged(
                        network: Network,
                        capabilities: NetworkCapabilities,
                    ) {
                        send(this, true, describe(capabilities))
                    }

                    override fun onLost(network: Network) {
                        send(this, false, "offline")
                    }
                }
            callback = follower
            // Without a network the callback stays silent until there is one.
            if (manager.activeNetwork == null) send(follower, false, "offline")
            try {
                manager.registerDefaultNetworkCallback(follower)
            } catch (e: RuntimeException) {
                // Some phones refuse this (too many callbacks, a vendor's permission bug).
                callback = null
                Log.w("YouPipe", "can't follow the network: $e")
            }
        }

        override fun onCancel(arguments: Any?) {
            callback?.let { runCatching { manager.unregisterNetworkCallback(it) } }
            callback = null
        }
    }

    /** E.g. "mobile data, VPN". No network names or addresses: users post the Error log publicly. */
    private fun describe(capabilities: NetworkCapabilities): String {
        val kinds =
            listOf(
                NetworkCapabilities.TRANSPORT_WIFI to "Wi-Fi",
                NetworkCapabilities.TRANSPORT_CELLULAR to "mobile data",
                NetworkCapabilities.TRANSPORT_ETHERNET to "Ethernet",
                NetworkCapabilities.TRANSPORT_BLUETOOTH to "Bluetooth",
                NetworkCapabilities.TRANSPORT_VPN to "VPN",
            ).filter { capabilities.hasTransport(it.first) }.joinToString { it.second }.ifEmpty { "other network" }
        val works = capabilities.hasCapability(NetworkCapabilities.NET_CAPABILITY_VALIDATED)
        return if (works) kinds else "$kinds (internet not confirmed)"
    }
}
