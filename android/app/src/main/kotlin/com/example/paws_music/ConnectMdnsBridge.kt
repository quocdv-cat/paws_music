package com.example.paws_music

import android.content.Context
import android.net.nsd.NsdManager
import android.net.nsd.NsdServiceInfo
import android.os.Build
import android.os.Handler
import android.os.Looper
import androidx.annotation.RequiresApi
import io.flutter.plugin.common.MethodChannel
import java.util.concurrent.ExecutorService
import java.util.concurrent.Executors

internal data class ConnectMdnsPeer(
    val serviceName: String,
    val host: String,
    val port: Int,
    val hubHash: String,
    val deviceId: String,
    val platform: String,
    val version: String,
    val proto: String,
    val lanEnabled: Boolean,
    val headless: Boolean
) {
    fun toFoundMap(): Map<String, Any?> = mapOf(
        "serviceName" to serviceName,
        "host" to host,
        "port" to port,
        "hh" to hubHash,
        "did" to deviceId,
        "plat" to platform,
        "ver" to version,
        "proto" to proto,
        "lan" to lanEnabled,
        "hl" to headless
    )

    fun toLostMap(): Map<String, Any?> = mapOf(
        "serviceName" to serviceName,
        "did" to deviceId
    )
}

internal interface MdnsDiscoveryCallbacks {
    fun onServiceResolved(
        serviceName: String?,
        candidateHosts: List<String>,
        port: Int,
        rawAttributes: Map<String, ByteArray?>?
    )

    fun onServiceLost(serviceName: String?)
}

internal interface MdnsDiscoveryHandle {
    fun stop()
}

internal fun interface MdnsDiscoveryBackend {
    fun start(serviceType: String, callbacks: MdnsDiscoveryCallbacks): MdnsDiscoveryHandle?
}

internal class AndroidNsdDiscoveryBackend(
    appContext: Context
) : MdnsDiscoveryBackend {
    private val context: Context = appContext.applicationContext

    override fun start(serviceType: String, callbacks: MdnsDiscoveryCallbacks): MdnsDiscoveryHandle? {
        val nsdManager = context.getSystemService(Context.NSD_SERVICE) as? NsdManager
            ?: return null

        val lock = Any()
        var stopped = false
        val resolveExecutor: ExecutorService = Executors.newSingleThreadExecutor { runnable ->
            Thread(runnable, "pawse-mdns-resolve").apply { isDaemon = true }
        }
        val activeApi34Callbacks = LinkedHashMap<String, Any>()
        val legacyResolveQueue = ArrayDeque<NsdServiceInfo>()
        var legacyResolveInFlight = false

        lateinit var discoveryListener: NsdManager.DiscoveryListener

        fun drainLegacyResolveQueue() {
            val nextInfo = synchronized(lock) {
                if (stopped || legacyResolveInFlight) return
                val head = legacyResolveQueue.removeFirstOrNull() ?: return
                legacyResolveInFlight = true
                head
            }
            @Suppress("DEPRECATION")
            val resolveListener = object : NsdManager.ResolveListener {
                override fun onResolveFailed(serviceInfo: NsdServiceInfo, errorCode: Int) {
                    synchronized(lock) { legacyResolveInFlight = false }
                    drainLegacyResolveQueue()
                }

                override fun onServiceResolved(resolvedInfo: NsdServiceInfo) {
                    val isStopped = synchronized(lock) {
                        legacyResolveInFlight = false
                        stopped
                    }
                    if (!isStopped) {
                        val hostAddr = resolvedInfo.host?.hostAddress
                        callbacks.onServiceResolved(
                            serviceName = resolvedInfo.serviceName,
                            candidateHosts = listOfNotNull(hostAddr),
                            port = resolvedInfo.port,
                            rawAttributes = resolvedInfo.attributes
                        )
                    }
                    drainLegacyResolveQueue()
                }
            }
            try {
                @Suppress("DEPRECATION")
                nsdManager.resolveService(nextInfo, resolveListener)
            } catch (_: Throwable) {
                synchronized(lock) { legacyResolveInFlight = false }
                drainLegacyResolveQueue()
            }
        }

        @RequiresApi(Build.VERSION_CODES.UPSIDE_DOWN_CAKE)
        fun registerApi34Callback(serviceInfo: NsdServiceInfo) {
            val name = serviceInfo.serviceName ?: return
            val existingToUnregister = synchronized(lock) {
                if (stopped) return
                activeApi34Callbacks.remove(name)
            }
            if (existingToUnregister is NsdManager.ServiceInfoCallback) {
                try {
                    nsdManager.unregisterServiceInfoCallback(existingToUnregister)
                } catch (_: Throwable) {
                }
            }
            val callback = object : NsdManager.ServiceInfoCallback {
                override fun onServiceInfoCallbackRegistrationFailed(errorCode: Int) {
                    synchronized(lock) {
                        if (activeApi34Callbacks[name] === this) {
                            activeApi34Callbacks.remove(name)
                        }
                    }
                }

                override fun onServiceUpdated(updatedInfo: NsdServiceInfo) {
                    val isStopped = synchronized(lock) { stopped }
                    if (isStopped) return
                    val hosts = updatedInfo.hostAddresses.mapNotNull { it.hostAddress }
                    callbacks.onServiceResolved(
                        serviceName = updatedInfo.serviceName,
                        candidateHosts = hosts,
                        port = updatedInfo.port,
                        rawAttributes = updatedInfo.attributes
                    )
                }

                override fun onServiceLost() {
                    val isStopped = synchronized(lock) { stopped }
                    if (!isStopped) {
                        callbacks.onServiceLost(name)
                    }
                }

                override fun onServiceInfoCallbackUnregistered() {
                    synchronized(lock) {
                        if (activeApi34Callbacks[name] === this) {
                            activeApi34Callbacks.remove(name)
                        }
                    }
                }
            }
            synchronized(lock) {
                if (stopped) return
                activeApi34Callbacks[name] = callback
            }
            try {
                nsdManager.registerServiceInfoCallback(serviceInfo, resolveExecutor, callback)
            } catch (_: Throwable) {
                synchronized(lock) {
                    if (activeApi34Callbacks[name] === callback) {
                        activeApi34Callbacks.remove(name)
                    }
                }
            }
        }

        fun stopInternal() {
            val callbacksToUnregister: List<Any>
            synchronized(lock) {
                if (stopped) return
                stopped = true
                legacyResolveQueue.clear()
                legacyResolveInFlight = false
                callbacksToUnregister = activeApi34Callbacks.values.toList()
                activeApi34Callbacks.clear()
            }
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.UPSIDE_DOWN_CAKE) {
                for (cb in callbacksToUnregister) {
                    if (cb is NsdManager.ServiceInfoCallback) {
                        try {
                            nsdManager.unregisterServiceInfoCallback(cb)
                        } catch (_: Throwable) {
                        }
                    }
                }
            }
            try {
                nsdManager.stopServiceDiscovery(discoveryListener)
            } catch (_: IllegalArgumentException) {
            } catch (_: Throwable) {
            }
            try {
                resolveExecutor.shutdownNow()
            } catch (_: Throwable) {
            }
        }

        discoveryListener = object : NsdManager.DiscoveryListener {
            override fun onDiscoveryStarted(regType: String) {}

            override fun onServiceFound(serviceInfo: NsdServiceInfo) {
                if (!ConnectMdnsBridge.isMatchingServiceType(serviceInfo.serviceType)) return
                val isStopped = synchronized(lock) { stopped }
                if (isStopped) return

                if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.UPSIDE_DOWN_CAKE) {
                    registerApi34Callback(serviceInfo)
                } else {
                    synchronized(lock) {
                        if (!stopped && legacyResolveQueue.size < 32) {
                            legacyResolveQueue.addLast(serviceInfo)
                        }
                    }
                    drainLegacyResolveQueue()
                }
            }

            override fun onServiceLost(serviceInfo: NsdServiceInfo) {
                val name = serviceInfo.serviceName
                if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.UPSIDE_DOWN_CAKE && name != null) {
                    val existing = synchronized(lock) { activeApi34Callbacks.remove(name) }
                    if (existing is NsdManager.ServiceInfoCallback) {
                        try {
                            nsdManager.unregisterServiceInfoCallback(existing)
                        } catch (_: Throwable) {
                        }
                    }
                }
                val isStopped = synchronized(lock) { stopped }
                if (!isStopped) {
                    callbacks.onServiceLost(name)
                }
            }

            override fun onDiscoveryStopped(serviceType: String) {}

            override fun onStartDiscoveryFailed(serviceType: String, errorCode: Int) {
                stopInternal()
            }

            override fun onStopDiscoveryFailed(serviceType: String, errorCode: Int) {
                stopInternal()
            }
        }

        return try {
            nsdManager.discoverServices(
                serviceType,
                NsdManager.PROTOCOL_DNS_SD,
                discoveryListener
            )
            object : MdnsDiscoveryHandle {
                override fun stop() = stopInternal()
            }
        } catch (_: Throwable) {
            stopInternal()
            null
        }
    }
}

/**
 * Lightweight zero-dependency Android `NsdManager` MethodChannel bridge for
 * Pawse Connect LAN peer discovery (`_pawse-connect._tcp.`).
 *
 * Privacy & security invariants:
 * - Filters strictly by 11-char base64url `hh` (hub hash) using constant-time equality.
 * - Accepts ONLY literal RFC1918 IPv4 or `127.0.0.0/8` loopback addresses (never hostnames,
 *   public IPs, CGNAT, or IPv6).
 * - Whitelists ONLY frozen public TXT keys (`v`, `hh`, `did`, `plat`, `ver`, `lan`, `hl`)
 *   and drops any unknown/sensitive keys so secrets or raw `hubId` can never propagate.
 * - Never logs raw URIs, secrets, or peer payloads.
 */
internal class ConnectMdnsBridge(
    private val backend: MdnsDiscoveryBackend,
    private val emitPeerFound: (ConnectMdnsPeer) -> Unit,
    private val emitPeerLost: (ConnectMdnsPeer) -> Unit
) {
    constructor(
        appContext: Context,
        channel: MethodChannel,
        mainHandler: Handler = Handler(Looper.getMainLooper())
    ) : this(
        backend = AndroidNsdDiscoveryBackend(appContext),
        emitPeerFound = { peer ->
            val payload = peer.toFoundMap()
            mainHandler.post {
                try {
                    channel.invokeMethod(METHOD_ON_PEER_FOUND, payload)
                } catch (_: Throwable) {
                }
            }
        },
        emitPeerLost = { peer ->
            val payload = peer.toLostMap()
            mainHandler.post {
                try {
                    channel.invokeMethod(METHOD_ON_PEER_LOST, payload)
                } catch (_: Throwable) {
                }
            }
        }
    )

    private val lock = Any()
    private var activeHandle: MdnsDiscoveryHandle? = null
    private var activeHubHash: String? = null
    private var sessionId: Long = 0L
    private val discoveredPeers = LinkedHashMap<String, ConnectMdnsPeer>()

    val isDiscovering: Boolean
        get() = synchronized(lock) { activeHandle != null }

    fun startDiscovery(hubHash: String?): Boolean {
        if (!isValidHubHash(hubHash)) return false
        val targetHubHash = hubHash!!

        stopDiscovery()

        val currentSession: Long = synchronized(lock) {
            sessionId += 1L
            activeHubHash = targetHubHash
            sessionId
        }

        val callbacks = object : MdnsDiscoveryCallbacks {
            override fun onServiceResolved(
                serviceName: String?,
                candidateHosts: List<String>,
                port: Int,
                rawAttributes: Map<String, ByteArray?>?
            ) {
                val expectedHash = synchronized(lock) {
                    if (sessionId != currentSession) return
                    activeHubHash
                } ?: return

                val peer = resolvePeer(
                    serviceName = serviceName,
                    candidateHosts = candidateHosts,
                    port = port,
                    rawAttributes = rawAttributes,
                    expectedHubHash = expectedHash
                ) ?: return

                val shouldEmit = synchronized(lock) {
                    if (sessionId != currentSession) return
                    val previous = discoveredPeers.put(peer.serviceName, peer)
                    previous != peer
                }
                if (shouldEmit) {
                    try {
                        emitPeerFound(peer)
                    } catch (_: Throwable) {
                    }
                }
            }

            override fun onServiceLost(serviceName: String?) {
                if (serviceName.isNullOrBlank()) return
                val lostPeer = synchronized(lock) {
                    if (sessionId != currentSession) return
                    discoveredPeers.remove(serviceName)
                } ?: return

                try {
                    emitPeerLost(lostPeer)
                } catch (_: Throwable) {
                }
            }
        }

        val handle = try {
            backend.start(SERVICE_TYPE, callbacks)
        } catch (_: Throwable) {
            null
        }

        if (handle == null) {
            synchronized(lock) {
                if (sessionId == currentSession) {
                    activeHubHash = null
                    discoveredPeers.clear()
                }
            }
            return false
        }

        var stopImmediately = false
        synchronized(lock) {
            if (sessionId == currentSession) {
                activeHandle = handle
            } else {
                stopImmediately = true
            }
        }
        if (stopImmediately) {
            try {
                handle.stop()
            } catch (_: IllegalArgumentException) {
            } catch (_: Throwable) {
            }
            return false
        }
        return true
    }

    fun stopDiscovery() {
        val handleToStop: MdnsDiscoveryHandle? = synchronized(lock) {
            sessionId += 1L
            activeHubHash = null
            discoveredPeers.clear()
            val handle = activeHandle
            activeHandle = null
            handle
        }
        if (handleToStop != null) {
            try {
                handleToStop.stop()
            } catch (_: IllegalArgumentException) {
            } catch (_: Throwable) {
            }
        }
    }

    companion object {
        const val CHANNEL_NAME = "com.example.paws_music/connect_mdns"
        const val SERVICE_TYPE = "_pawse-connect._tcp."
        const val METHOD_START_DISCOVERY = "startDiscovery"
        const val METHOD_STOP_DISCOVERY = "stopDiscovery"
        const val METHOD_ON_PEER_FOUND = "onPeerFound"
        const val METHOD_ON_PEER_LOST = "onPeerLost"

        internal val ALLOWED_TXT_KEYS = setOf("v", "hh", "did", "port", "proto", "plat", "ver", "lan", "hl")

        private const val MAX_TXT_VALUE_LENGTH = 64
        private const val MAX_SERVICE_NAME_LENGTH = 63
        private const val PROTOCOL_VERSION = "1"
        private val HUB_HASH_REGEX = Regex("^[A-Za-z0-9_-]{11}$")
        private val DEVICE_ID_REGEX = Regex("^[A-Za-z0-9_-]{4,64}$")
        private val PLATFORM_REGEX = Regex("^[a-z0-9_-]{1,32}$")
        private val PROTO_REGEX = Regex("^[A-Za-z0-9._-]{1,16}$")

        fun isValidHubHash(raw: String?): Boolean =
            raw != null && HUB_HASH_REGEX.matches(raw)

        fun isValidDeviceId(raw: String?): Boolean =
            raw != null && DEVICE_ID_REGEX.matches(raw)

        fun isMatchingServiceType(rawType: String?): Boolean {
            if (rawType.isNullOrBlank()) return false
            val normalized = rawType.trim().trimEnd('.').lowercase()
            return normalized == "_pawse-connect._tcp" ||
                normalized == "_pawse-connect._tcp.local"
        }

        /**
         * Parses raw DNS-SD TXT attributes using a strict allowlist of public
         * Phase 3 keys (`v`, `hh`, `did`, `port`, `proto`, `plat`, `ver`, `lan`, `hl`).
         *
         * Any unknown or sensitive key (`secret`, `hubId`, `kMaster`, `token`,
         * `hmac`, `filePath`, etc.) is dropped and never propagated.
         */
        fun parseTxtAttributes(rawAttributes: Map<String, ByteArray?>?): Map<String, String> {
            if (rawAttributes.isNullOrEmpty()) return emptyMap()
            val parsed = LinkedHashMap<String, String>()
            for ((rawKey, rawBytes) in rawAttributes) {
                val key = rawKey.trim().lowercase()
                if (key !in ALLOWED_TXT_KEYS) continue
                if (rawBytes == null || rawBytes.isEmpty()) continue
                val value = String(rawBytes, Charsets.UTF_8).trim()
                if (value.isEmpty() || value.length > MAX_TXT_VALUE_LENGTH) continue
                if (containsControlChar(value)) continue
                parsed[key] = value
            }
            return parsed
        }

        /**
         * Validates that [host] is strictly a literal IPv4 address in RFC1918
         * (`10.0.0.0/8`, `172.16.0.0/12`, `192.168.0.0/16`) or loopback (`127.0.0.0/8`).
         *
         * Rejects hostnames, IPv6, public IPs, CGNAT (`100.64.0.0/10`),
         * link-local (`169.254.0.0/16`), octal-like leading zeros, and ports.
         */
        fun isAllowedLanIpv4(host: String?): Boolean {
            val octets = parseLiteralIpv4Octets(host) ?: return false
            return isRfc1918(octets) || octets[0] == 127
        }

        internal fun selectAllowedLanIpv4(candidates: Iterable<String?>): String? {
            var loopbackFallback: String? = null
            for (candidate in candidates) {
                val octets = parseLiteralIpv4Octets(candidate) ?: continue
                if (isRfc1918(octets)) {
                    return candidate
                }
                if (octets[0] == 127 && loopbackFallback == null) {
                    loopbackFallback = candidate
                }
            }
            return loopbackFallback
        }

        fun matchesHubHash(candidateHash: String?, expectedHubHash: String?): Boolean {
            if (!isValidHubHash(candidateHash) || !isValidHubHash(expectedHubHash)) {
                return false
            }
            return constantTimeAsciiEquals(candidateHash!!, expectedHubHash!!)
        }

        internal fun resolvePeer(
            serviceName: String?,
            candidateHosts: Iterable<String?>,
            port: Int,
            rawAttributes: Map<String, ByteArray?>?,
            expectedHubHash: String
        ): ConnectMdnsPeer? {
            if (!isValidHubHash(expectedHubHash)) return null
            if (port > 65535) return null

            val cleanServiceName = serviceName?.trim() ?: return null
            if (cleanServiceName.isEmpty() ||
                cleanServiceName.length > MAX_SERVICE_NAME_LENGTH ||
                containsControlChar(cleanServiceName)
            ) {
                return null
            }

            val txt = parseTxtAttributes(rawAttributes)
            if (txt["v"] != PROTOCOL_VERSION) return null

            val effectivePort = if (port > 0) {
                port
            } else {
                txt["port"]?.toIntOrNull()?.takeIf { it in 1..65535 } ?: return null
            }

            val hh = txt["hh"] ?: return null
            if (!matchesHubHash(hh, expectedHubHash)) return null

            val did = txt["did"] ?: return null
            if (!isValidDeviceId(did)) return null

            val host = selectAllowedLanIpv4(candidateHosts) ?: return null
            val plat = txt["plat"]?.lowercase()?.takeIf { PLATFORM_REGEX.matches(it) } ?: "unknown"
            val ver = txt["ver"]?.take(32) ?: ""
            val proto = txt["proto"]?.takeIf { PROTO_REGEX.matches(it) } ?: PROTOCOL_VERSION
            val lanEnabled = txt["lan"] != "0"
            val headless = txt["hl"] == "1"

            return ConnectMdnsPeer(
                serviceName = cleanServiceName,
                host = host,
                port = effectivePort,
                hubHash = hh,
                deviceId = did,
                platform = plat,
                version = ver,
                proto = proto,
                lanEnabled = lanEnabled,
                headless = headless
            )
        }

        private fun parseLiteralIpv4Octets(host: String?): IntArray? {
            if (host.isNullOrEmpty() || host.length > 15) return null
            val parts = host.split('.')
            if (parts.size != 4) return null
            val octets = IntArray(4)
            for (i in 0 until 4) {
                val part = parts[i]
                if (part.isEmpty() || part.length > 3) return null
                if (part.length > 1 && part[0] == '0') return null
                var value = 0
                for (j in 0 until part.length) {
                    val ch = part[j]
                    if (ch !in '0'..'9') return null
                    value = value * 10 + (ch - '0')
                }
                if (value !in 0..255) return null
                octets[i] = value
            }
            return octets
        }

        private fun isRfc1918(octets: IntArray): Boolean {
            val o0 = octets[0]
            val o1 = octets[1]
            return o0 == 10 ||
                (o0 == 172 && o1 in 16..31) ||
                (o0 == 192 && o1 == 168)
        }

        private fun containsControlChar(value: String): Boolean {
            for (i in 0 until value.length) {
                val ch = value[i]
                if (ch.code < 0x20 || ch.code == 0x7F || ch.isISOControl()) {
                    return true
                }
            }
            return false
        }

        private fun constantTimeAsciiEquals(a: String, b: String): Boolean {
            if (a.length != b.length) return false
            var diff = 0
            for (i in 0 until a.length) {
                diff = diff or (a[i].code xor b[i].code)
            }
            return diff == 0
        }
    }
}
