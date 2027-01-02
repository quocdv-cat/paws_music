package com.example.paws_music

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

class ConnectMdnsBridgeTest {

    private val expectedHubHash = "aB3dE5fG7hI"
    private val otherHubHash = "zY9xW7vU5tS"

    private fun txtMap(vararg entries: Pair<String, String?>): Map<String, ByteArray?> =
        entries.associate { (k, v) -> k to v?.toByteArray(Charsets.UTF_8) }

    @Test
    fun parseTxtAttributesExtractsAllowlistedKeysAndDropsSensitiveKeys() {
        val raw = txtMap(
            "v" to "1",
            "hh" to expectedHubHash,
            "did" to "desktop_win_01",
            "port" to "51234",
            "proto" to "1",
            "plat" to "windows",
            "ver" to "0.3.0",
            "lan" to "1",
            "hl" to "1",
            // Sensitive / unknown keys that MUST NEVER leak into parsed TXT attributes
            "secret" to "SUPER_SECRET_K_MASTER",
            "kMaster" to "ANOTHER_SECRET",
            "hub" to "rawHubIdShouldNeverLeak",
            "hubId" to "rawHubId22CharValue123",
            "token" to "trackToken1234567890",
            "hmac" to "hmacValue",
            "filePath" to "C:\\Users\\Alice\\Music\\song.flac",
            "cookie" to "SAPISID=12345"
        )

        val parsed = ConnectMdnsBridge.parseTxtAttributes(raw)

        assertEquals("1", parsed["v"])
        assertEquals(expectedHubHash, parsed["hh"])
        assertEquals("desktop_win_01", parsed["did"])
        assertEquals("51234", parsed["port"])
        assertEquals("1", parsed["proto"])
        assertEquals("windows", parsed["plat"])
        assertEquals("0.3.0", parsed["ver"])
        assertEquals("1", parsed["lan"])
        assertEquals("1", parsed["hl"])

        assertEquals(ConnectMdnsBridge.ALLOWED_TXT_KEYS, parsed.keys)
        assertFalse(parsed.containsKey("secret"))
        assertFalse(parsed.containsKey("kmaster"))
        assertFalse(parsed.containsKey("hub"))
        assertFalse(parsed.containsKey("hubid"))
        assertFalse(parsed.containsKey("token"))
        assertFalse(parsed.containsKey("hmac"))
        assertFalse(parsed.containsKey("filepath"))
        assertFalse(parsed.containsKey("cookie"))
        assertFalse(parsed.values.any { it.contains("SECRET") || it.contains("Music") || it.contains("SAPISID") })
    }

    @Test
    fun parseTxtAttributesRejectsControlCharsEmptyAndOversizedValues() {
        val raw = txtMap(
            "v" to "1",
            "hh" to expectedHubHash,
            "did" to "bad\r\ndevice",
            "plat" to "",
            "ver" to "x".repeat(65),
            "hl" to null
        )

        val parsed = ConnectMdnsBridge.parseTxtAttributes(raw)
        assertEquals("1", parsed["v"])
        assertEquals(expectedHubHash, parsed["hh"])
        assertNull(parsed["did"])
        assertNull(parsed["plat"])
        assertNull(parsed["ver"])
        assertNull(parsed["hl"])
    }

    @Test
    fun isAllowedLanIpv4AcceptsRfc1918AndLoopbackAndRejectsPublicCgnatAndHostnames() {
        // Accepted RFC1918 + loopback
        assertTrue(ConnectMdnsBridge.isAllowedLanIpv4("10.0.0.1"))
        assertTrue(ConnectMdnsBridge.isAllowedLanIpv4("10.255.255.254"))
        assertTrue(ConnectMdnsBridge.isAllowedLanIpv4("172.16.0.1"))
        assertTrue(ConnectMdnsBridge.isAllowedLanIpv4("172.24.10.5"))
        assertTrue(ConnectMdnsBridge.isAllowedLanIpv4("172.31.255.254"))
        assertTrue(ConnectMdnsBridge.isAllowedLanIpv4("192.168.0.1"))
        assertTrue(ConnectMdnsBridge.isAllowedLanIpv4("192.168.1.42"))
        assertTrue(ConnectMdnsBridge.isAllowedLanIpv4("127.0.0.1"))

        // Rejected public, CGNAT, boundary outside 172.16/12, link-local, hostnames, IPv6, malformed
        assertFalse(ConnectMdnsBridge.isAllowedLanIpv4("8.8.8.8"))
        assertFalse(ConnectMdnsBridge.isAllowedLanIpv4("1.1.1.1"))
        assertFalse(ConnectMdnsBridge.isAllowedLanIpv4("100.64.0.1"))
        assertFalse(ConnectMdnsBridge.isAllowedLanIpv4("100.127.255.254"))
        assertFalse(ConnectMdnsBridge.isAllowedLanIpv4("172.15.0.1"))
        assertFalse(ConnectMdnsBridge.isAllowedLanIpv4("172.32.0.1"))
        assertFalse(ConnectMdnsBridge.isAllowedLanIpv4("169.254.1.1"))
        assertFalse(ConnectMdnsBridge.isAllowedLanIpv4("0.0.0.0"))
        assertFalse(ConnectMdnsBridge.isAllowedLanIpv4("224.0.0.251"))
        assertFalse(ConnectMdnsBridge.isAllowedLanIpv4("localhost"))
        assertFalse(ConnectMdnsBridge.isAllowedLanIpv4("pawse-desktop.local"))
        assertFalse(ConnectMdnsBridge.isAllowedLanIpv4("192.168.1.1.nip.io"))
        assertFalse(ConnectMdnsBridge.isAllowedLanIpv4("::1"))
        assertFalse(ConnectMdnsBridge.isAllowedLanIpv4("fe80::1"))
        assertFalse(ConnectMdnsBridge.isAllowedLanIpv4("010.0.0.1"))
        assertFalse(ConnectMdnsBridge.isAllowedLanIpv4("192.168.1.256"))
        assertFalse(ConnectMdnsBridge.isAllowedLanIpv4("192.168.1.1:8080"))
        assertFalse(ConnectMdnsBridge.isAllowedLanIpv4(""))
        assertFalse(ConnectMdnsBridge.isAllowedLanIpv4(null))
    }

    @Test
    fun resolvePeerPrefersRfc1918OverLoopbackAndFiltersByHubHash() {
        val validTxt = txtMap(
            "v" to "1",
            "hh" to expectedHubHash,
            "did" to "win_desktop_01",
            "plat" to "windows",
            "ver" to "0.3.0",
            "lan" to "1",
            "hl" to "1",
            "secret" to "MUST_NOT_LEAK"
        )

        val peer = ConnectMdnsBridge.resolvePeer(
            serviceName = "pawse-win_desktop_01",
            candidateHosts = listOf("fe80::1", "8.8.8.8", "127.0.0.1", "192.168.1.55"),
            port = 51234,
            rawAttributes = validTxt,
            expectedHubHash = expectedHubHash
        )
        assertNotNull(peer)
        assertEquals("192.168.1.55", peer!!.host)
        assertEquals(51234, peer.port)
        assertEquals("win_desktop_01", peer.deviceId)
        assertEquals("windows", peer.platform)
        assertEquals(true, peer.lanEnabled)
        assertEquals(true, peer.headless)

        // Payload map contains ZERO sensitive keys or values.
        val payload = peer.toFoundMap()
        assertFalse(payload.containsKey("secret"))
        assertFalse(payload.values.any { it.toString().contains("MUST_NOT_LEAK") })

        // Mismatched hubHash is strictly filtered out.
        assertNull(
            ConnectMdnsBridge.resolvePeer(
                serviceName = "pawse-win_desktop_01",
                candidateHosts = listOf("192.168.1.55"),
                port = 51234,
                rawAttributes = validTxt,
                expectedHubHash = otherHubHash
            )
        )

        // Non-RFC1918 host only -> rejected.
        assertNull(
            ConnectMdnsBridge.resolvePeer(
                serviceName = "pawse-win_desktop_01",
                candidateHosts = listOf("8.8.8.8", "100.64.0.1", "desktop.local"),
                port = 51234,
                rawAttributes = validTxt,
                expectedHubHash = expectedHubHash
            )
        )

        // Invalid port -> rejected.
        assertNull(
            ConnectMdnsBridge.resolvePeer(
                serviceName = "pawse-win_desktop_01",
                candidateHosts = listOf("192.168.1.55"),
                port = 0,
                rawAttributes = validTxt,
                expectedHubHash = expectedHubHash
            )
        )
    }

    @Test
    fun bridgeTracksMatchingPeersSuppressesForeignPeersAndHandlesStopSafely() {
        var capturedCallbacks: MdnsDiscoveryCallbacks? = null
        var startCalls = 0
        var stopCalls = 0
        val found = mutableListOf<ConnectMdnsPeer>()
        val lost = mutableListOf<ConnectMdnsPeer>()

        val bridge = ConnectMdnsBridge(
            backend = { _, callbacks ->
                startCalls++
                capturedCallbacks = callbacks
                object : MdnsDiscoveryHandle {
                    override fun stop() {
                        stopCalls++
                        throw IllegalArgumentException("Listener already stopped")
                    }
                }
            },
            emitPeerFound = { found.add(it) },
            emitPeerLost = { lost.add(it) }
        )

        // Invalid hubHash rejected before starting backend.
        assertFalse(bridge.startDiscovery("short"))
        assertFalse(bridge.startDiscovery("bad+chars=="))
        assertEquals(0, startCalls)
        assertFalse(bridge.isDiscovering)

        assertTrue(bridge.startDiscovery(expectedHubHash))
        assertTrue(bridge.isDiscovering)
        assertEquals(1, startCalls)

        // Foreign hub peer is ignored on both resolve and lost.
        val activeCallbacks = capturedCallbacks!!
        activeCallbacks.onServiceResolved(
            serviceName = "pawse-foreign",
            candidateHosts = listOf("192.168.1.99"),
            port = 50000,
            rawAttributes = txtMap("v" to "1", "hh" to otherHubHash, "did" to "foreign_pc", "plat" to "linux")
        )
        activeCallbacks.onServiceLost("pawse-foreign")
        assertTrue(found.isEmpty())
        assertTrue(lost.isEmpty())

        // Matching peer is emitted once (deduplicated) and lost emits with did.
        val matchingAttrs = txtMap(
            "v" to "1",
            "hh" to expectedHubHash,
            "did" to "my_desktop",
            "plat" to "windows",
            "hl" to "0"
        )
        activeCallbacks.onServiceResolved("pawse-my_desktop", listOf("10.0.0.12"), 52000, matchingAttrs)
        activeCallbacks.onServiceResolved("pawse-my_desktop", listOf("10.0.0.12"), 52000, matchingAttrs)
        assertEquals(1, found.size)
        assertEquals("10.0.0.12", found[0].host)
        assertEquals(false, found[0].headless)

        activeCallbacks.onServiceLost("pawse-my_desktop")
        assertEquals(1, lost.size)
        assertEquals("my_desktop", lost[0].deviceId)

        // Stop swallows IllegalArgumentException cleanly and blocks stale callbacks.
        bridge.stopDiscovery()
        assertFalse(bridge.isDiscovering)
        assertEquals(1, stopCalls)

        activeCallbacks.onServiceResolved("pawse-late", listOf("10.0.0.13"), 52001, matchingAttrs)
        assertEquals(1, found.size)

        // Repeated stopDiscovery is a safe no-op.
        bridge.stopDiscovery()
        assertEquals(1, stopCalls)
    }

    @Test
    fun resolvePeerForwardsProtoAndFallsBackToTxtPortOnlyWhenSrvPortNonPositive() {
        val parityHubHash = "zmoSUa5k5tQ"
        val desktopTxt = txtMap(
            "v" to "1",
            "hh" to parityHubHash,
            "did" to "desktop_win_01",
            "port" to "54321",
            "proto" to "1",
            "plat" to "windows",
            "hl" to "1",
            "secret" to "NEVER_LEAK"
        )

        // When SRV port is valid (> 0), SRV port takes precedence over TXT port.
        val withSrvPort = ConnectMdnsBridge.resolvePeer(
            serviceName = "pawse-desktop_win_01",
            candidateHosts = listOf("192.168.1.42"),
            port = 51234,
            rawAttributes = desktopTxt,
            expectedHubHash = parityHubHash
        )
        assertNotNull(withSrvPort)
        assertEquals(51234, withSrvPort!!.port)
        assertEquals("1", withSrvPort.proto)
        assertEquals("1", withSrvPort.toFoundMap()["proto"])
        assertFalse(withSrvPort.toFoundMap().containsKey("secret"))

        // When SRV port <= 0, falls back cleanly to valid TXT port.
        val fallbackFromZero = ConnectMdnsBridge.resolvePeer(
            serviceName = "pawse-desktop_win_01",
            candidateHosts = listOf("192.168.1.42"),
            port = 0,
            rawAttributes = desktopTxt,
            expectedHubHash = parityHubHash
        )
        assertNotNull(fallbackFromZero)
        assertEquals(54321, fallbackFromZero!!.port)
        assertEquals("1", fallbackFromZero.proto)
        assertEquals(54321, fallbackFromZero.toFoundMap()["port"])
        assertEquals("1", fallbackFromZero.toFoundMap()["proto"])

        // Out-of-range SRV port (> 65535) or invalid TXT fallback port are rejected.
        assertNull(
            ConnectMdnsBridge.resolvePeer(
                serviceName = "pawse-desktop_win_01",
                candidateHosts = listOf("192.168.1.42"),
                port = 70000,
                rawAttributes = desktopTxt,
                expectedHubHash = parityHubHash
            )
        )
        assertNull(
            ConnectMdnsBridge.resolvePeer(
                serviceName = "pawse-desktop_win_01",
                candidateHosts = listOf("192.168.1.42"),
                port = -1,
                rawAttributes = txtMap(
                    "v" to "1",
                    "hh" to parityHubHash,
                    "did" to "desktop_win_01",
                    "port" to "99999",
                    "proto" to "1",
                    "plat" to "windows"
                ),
                expectedHubHash = parityHubHash
            )
        )
    }

    @Test
    fun matchesServiceTypeWithOrWithoutTrailingDotAndLocalSuffix() {
        assertTrue(ConnectMdnsBridge.isMatchingServiceType("_pawse-connect._tcp."))
        assertTrue(ConnectMdnsBridge.isMatchingServiceType("_pawse-connect._tcp"))
        assertTrue(ConnectMdnsBridge.isMatchingServiceType("_pawse-connect._tcp.local."))
        assertFalse(ConnectMdnsBridge.isMatchingServiceType("_http._tcp."))
        assertFalse(ConnectMdnsBridge.isMatchingServiceType(null))
    }
}
