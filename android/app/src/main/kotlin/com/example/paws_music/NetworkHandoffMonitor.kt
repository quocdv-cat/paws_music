package com.example.paws_music

import android.content.Context
import android.net.ConnectivityManager
import android.net.Network
import android.net.NetworkCapabilities
import android.os.Handler
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel

internal data class NetworkChangeEvent(
    val networkHandle: Long,
    val transport: String,
    val reason: String
)

/**
 * Pure, JVM-testable state machine tracking default Android network transitions.
 *
 * Suppresses the initial registration callback (`onAvailable` / `onCapabilitiesChanged`)
 * so cold-start engine attach never triggers a spurious proxy connection reset.
 * Emits a [NetworkChangeEvent] only when the active network genuinely changes
 * (network handle change, transport change such as Wi-Fi <-> Cellular or VPN toggle,
 * or recovery after `onLost`).
 */
internal class NetworkHandoffTracker(
    private val onNetworkChanged: (NetworkChangeEvent) -> Unit
) {
    private val lock = Any()
    private var hasBaseline: Boolean = false
    private var lastNetworkHandle: Long? = null
    private var lastTransportSignature: String? = null
    private var wasLost: Boolean = false

    fun onAvailable(networkHandle: Long, transportSignature: String?): Boolean {
        val event = synchronized(lock) {
            if (!hasBaseline) {
                hasBaseline = true
                lastNetworkHandle = networkHandle
                lastTransportSignature = transportSignature
                wasLost = false
                return@synchronized null
            }

            val reason = when {
                wasLost -> "reconnected"
                lastNetworkHandle != networkHandle -> "network_switch"
                transportSignature != null &&
                    lastTransportSignature != null &&
                    transportSignature != lastTransportSignature -> "transport_changed"
                else -> null
            }

            lastNetworkHandle = networkHandle
            if (transportSignature != null) {
                lastTransportSignature = transportSignature
            }
            wasLost = false

            reason?.let {
                NetworkChangeEvent(
                    networkHandle = networkHandle,
                    transport = transportSignature ?: lastTransportSignature ?: "unknown",
                    reason = it
                )
            }
        }

        if (event != null) {
            onNetworkChanged(event)
            return true
        }
        return false
    }

    fun onCapabilitiesChanged(networkHandle: Long, transportSignature: String): Boolean {
        val event = synchronized(lock) {
            if (!hasBaseline) {
                hasBaseline = true
                lastNetworkHandle = networkHandle
                lastTransportSignature = transportSignature
                wasLost = false
                return@synchronized null
            }

            val reason = when {
                wasLost -> "reconnected"
                lastNetworkHandle != networkHandle -> "network_switch"
                lastTransportSignature == null -> {
                    lastTransportSignature = transportSignature
                    null
                }
                transportSignature != lastTransportSignature -> "transport_changed"
                else -> null
            }

            lastNetworkHandle = networkHandle
            lastTransportSignature = transportSignature
            wasLost = false

            reason?.let {
                NetworkChangeEvent(
                    networkHandle = networkHandle,
                    transport = transportSignature,
                    reason = it
                )
            }
        }

        if (event != null) {
            onNetworkChanged(event)
            return true
        }
        return false
    }

    fun onLost(networkHandle: Long) {
        synchronized(lock) {
            if (hasBaseline && lastNetworkHandle == networkHandle) {
                wasLost = true
            }
        }
    }

    fun reset() {
        synchronized(lock) {
            hasBaseline = false
            lastNetworkHandle = null
            lastTransportSignature = null
            wasLost = false
        }
    }

    companion object {
        fun buildTransportSignature(
            hasWifi: Boolean,
            hasCellular: Boolean,
            hasEthernet: Boolean,
            hasVpn: Boolean
        ): String {
            val parts = ArrayList<String>(4)
            if (hasWifi) parts.add("wifi")
            if (hasCellular) parts.add("cellular")
            if (hasEthernet) parts.add("ethernet")
            if (hasVpn) parts.add("vpn")
            return if (parts.isEmpty()) "other" else parts.joinToString("+")
        }

        fun extractTransportSignature(capabilities: NetworkCapabilities?): String? {
            if (capabilities == null) return null
            return buildTransportSignature(
                hasWifi = capabilities.hasTransport(NetworkCapabilities.TRANSPORT_WIFI),
                hasCellular = capabilities.hasTransport(NetworkCapabilities.TRANSPORT_CELLULAR),
                hasEthernet = capabilities.hasTransport(NetworkCapabilities.TRANSPORT_ETHERNET),
                hasVpn = capabilities.hasTransport(NetworkCapabilities.TRANSPORT_VPN)
            )
        }
    }
}

internal interface NetworkCallbackRegistrationHandle {
    fun unregister()
}

internal fun interface NetworkCallbackRegistrar {
    fun register(tracker: NetworkHandoffTracker): NetworkCallbackRegistrationHandle?
}

internal class AndroidConnectivityRegistrar(
    private val appContext: Context
) : NetworkCallbackRegistrar {
    override fun register(tracker: NetworkHandoffTracker): NetworkCallbackRegistrationHandle? {
        val connectivityManager = appContext.getSystemService(Context.CONNECTIVITY_SERVICE)
            as? ConnectivityManager ?: return null

        val callback = object : ConnectivityManager.NetworkCallback() {
            override fun onAvailable(network: Network) {
                val transport = try {
                    NetworkHandoffTracker.extractTransportSignature(
                        connectivityManager.getNetworkCapabilities(network)
                    )
                } catch (_: Throwable) {
                    null
                }
                tracker.onAvailable(network.networkHandle, transport)
            }

            override fun onCapabilitiesChanged(
                network: Network,
                networkCapabilities: NetworkCapabilities
            ) {
                val transport =
                    NetworkHandoffTracker.extractTransportSignature(networkCapabilities) ?: "other"
                tracker.onCapabilitiesChanged(network.networkHandle, transport)
            }

            override fun onLost(network: Network) {
                tracker.onLost(network.networkHandle)
            }
        }

        connectivityManager.registerDefaultNetworkCallback(callback)
        return object : NetworkCallbackRegistrationHandle {
            override fun unregister() {
                connectivityManager.unregisterNetworkCallback(callback)
            }
        }
    }
}

internal fun interface NetworkEventEmitter {
    fun emit(event: NetworkChangeEvent)
}

/**
 * Engine-scoped Android ConnectivityManager monitor notifying Dart over
 * [NETWORK_EVENTS_CHANNEL] whenever the active default network genuinely transitions,
 * allowing [YouTubeStreamProxy] to recycle stale keep-alive HTTP sockets.
 */
internal class NetworkHandoffMonitor(
    private val registrar: NetworkCallbackRegistrar,
    private val emitEvent: (NetworkChangeEvent) -> Unit
) {
    constructor(
        appContext: Context,
        mainHandler: Handler
    ) : this(
        registrar = AndroidConnectivityRegistrar(appContext),
        emitEvent = { _ -> }
    ) {
        this.mainHandler = mainHandler
    }

    companion object {
        const val NETWORK_EVENTS_CHANNEL = "com.example.paws_music/network_events"
        const val METHOD_ON_NETWORK_CHANGED = "onNetworkChanged"
    }

    private val lock = Any()
    private var mainHandler: Handler? = null
    private var channel: MethodChannel? = null
    private var registrationHandle: NetworkCallbackRegistrationHandle? = null
    private var registered: Boolean = false

    val isRegistered: Boolean
        get() = synchronized(lock) { registered }

    private val tracker = NetworkHandoffTracker { event ->
        dispatchEvent(event)
    }

    fun register(messenger: BinaryMessenger): Boolean {
        val ch = MethodChannel(messenger, NETWORK_EVENTS_CHANNEL)
        return registerInternal(channelOverride = ch)
    }

    internal fun registerForTesting(): Boolean = registerInternal(channelOverride = null)

    private fun registerInternal(channelOverride: MethodChannel?): Boolean {
        synchronized(lock) {
            if (registered) return true
            tracker.reset()
            channel = channelOverride
            return try {
                val handle = registrar.register(tracker)
                if (handle != null) {
                    registrationHandle = handle
                    registered = true
                    true
                } else {
                    channel = null
                    false
                }
            } catch (_: Throwable) {
                registrationHandle = null
                channel = null
                registered = false
                false
            }
        }
    }

    fun unregister() {
        val handleToRelease = synchronized(lock) {
            val h = registrationHandle
            registrationHandle = null
            channel = null
            registered = false
            tracker.reset()
            h
        }
        try {
            handleToRelease?.unregister()
        } catch (_: Throwable) {
        }
    }

    private fun dispatchEvent(event: NetworkChangeEvent) {
        val activeChannel: MethodChannel?
        val handler: Handler?
        val isActive: Boolean
        synchronized(lock) {
            isActive = registered
            activeChannel = channel
            handler = mainHandler
        }
        if (!isActive) return

        if (activeChannel == null) {
            try {
                emitEvent(event)
            } catch (_: Throwable) {
            }
            return
        }

        val payload = mapOf(
            "networkHandle" to event.networkHandle,
            "transport" to event.transport,
            "reason" to event.reason
        )
        val invokeBlock = {
            try {
                activeChannel.invokeMethod(METHOD_ON_NETWORK_CHANGED, payload)
            } catch (_: Throwable) {
            }
        }
        if (handler != null) {
            try {
                handler.post(invokeBlock)
            } catch (_: Throwable) {
            }
        } else {
            invokeBlock()
        }
    }
}
