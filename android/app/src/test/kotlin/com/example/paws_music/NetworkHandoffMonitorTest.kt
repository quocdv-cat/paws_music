package com.example.paws_music

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

class NetworkHandoffMonitorTest {

    @Test
    fun trackerSuppressesInitialAvailableAndCapabilitiesBaseline() {
        val events = mutableListOf<NetworkChangeEvent>()
        val tracker = NetworkHandoffTracker { events.add(it) }

        assertFalse(tracker.onAvailable(101L, "wifi"))
        assertFalse(tracker.onCapabilitiesChanged(101L, "wifi"))
        assertTrue(events.isEmpty())
    }

    @Test
    fun trackerPopulatesUnknownInitialTransportWithoutSpuriousEmit() {
        val events = mutableListOf<NetworkChangeEvent>()
        val tracker = NetworkHandoffTracker { events.add(it) }

        // Initial onAvailable has null transport; subsequent capabilities populate baseline silently.
        assertFalse(tracker.onAvailable(200L, null))
        assertFalse(tracker.onCapabilitiesChanged(200L, "wifi"))
        assertTrue(events.isEmpty())

        // Subsequent real transport change on same handle DOES emit.
        assertTrue(tracker.onCapabilitiesChanged(200L, "wifi+vpn"))
        assertEquals(1, events.size)
        assertEquals(200L, events[0].networkHandle)
        assertEquals("wifi+vpn", events[0].transport)
        assertEquals("transport_changed", events[0].reason)
    }

    @Test
    fun trackerEmitsOnNetworkHandleSwitchWifiToCellularAndBack() {
        val events = mutableListOf<NetworkChangeEvent>()
        val tracker = NetworkHandoffTracker { events.add(it) }

        assertFalse(tracker.onAvailable(10L, "wifi"))
        assertTrue(tracker.onAvailable(20L, "cellular"))
        assertTrue(tracker.onAvailable(30L, "wifi"))

        assertEquals(2, events.size)
        assertEquals(NetworkChangeEvent(20L, "cellular", "network_switch"), events[0])
        assertEquals(NetworkChangeEvent(30L, "wifi", "network_switch"), events[1])
    }

    @Test
    fun trackerEmitsOnReconnectAfterOnLostEvenWhenHandleIsReused() {
        val events = mutableListOf<NetworkChangeEvent>()
        val tracker = NetworkHandoffTracker { events.add(it) }

        assertFalse(tracker.onAvailable(55L, "wifi"))
        tracker.onLost(55L)
        assertTrue(tracker.onAvailable(55L, "wifi"))

        assertEquals(1, events.size)
        assertEquals(NetworkChangeEvent(55L, "wifi", "reconnected"), events[0])
    }

    @Test
    fun trackerIgnoresStaleOnLostForPreviouslyReplacedNetworkHandle() {
        val events = mutableListOf<NetworkChangeEvent>()
        val tracker = NetworkHandoffTracker { events.add(it) }

        assertFalse(tracker.onAvailable(1L, "wifi"))
        assertTrue(tracker.onAvailable(2L, "cellular"))
        // Old Wi-Fi network handle reports lost after Cellular is already active.
        tracker.onLost(1L)
        // Unchanged Cellular capabilities update must NOT emit.
        assertFalse(tracker.onCapabilitiesChanged(2L, "cellular"))
        assertEquals(1, events.size)
    }

    @Test
    fun trackerBuildTransportSignatureFormatsDeterministicCombinations() {
        assertEquals(
            "wifi",
            NetworkHandoffTracker.buildTransportSignature(
                hasWifi = true, hasCellular = false, hasEthernet = false, hasVpn = false
            )
        )
        assertEquals(
            "cellular+vpn",
            NetworkHandoffTracker.buildTransportSignature(
                hasWifi = false, hasCellular = true, hasEthernet = false, hasVpn = true
            )
        )
        assertEquals(
            "other",
            NetworkHandoffTracker.buildTransportSignature(
                hasWifi = false, hasCellular = false, hasEthernet = false, hasVpn = false
            )
        )
    }

    @Test
    fun monitorRegistersUnregistersIdempotentlyAndForwardsRealChangesOnly() {
        var registerCalls = 0
        var unregisterCalls = 0
        var capturedTracker: NetworkHandoffTracker? = null
        val emitted = mutableListOf<NetworkChangeEvent>()

        val monitor = NetworkHandoffMonitor(
            registrar = { tracker ->
                registerCalls++
                capturedTracker = tracker
                object : NetworkCallbackRegistrationHandle {
                    override fun unregister() {
                        unregisterCalls++
                    }
                }
            },
            emitEvent = { emitted.add(it) }
        )

        assertTrue(monitor.registerForTesting())
        assertTrue(monitor.isRegistered)
        // Duplicate register is a safe no-op.
        assertTrue(monitor.registerForTesting())
        assertEquals(1, registerCalls)

        // Baseline ignored, switch forwarded.
        capturedTracker!!.onAvailable(1L, "wifi")
        capturedTracker!!.onAvailable(2L, "cellular")
        assertEquals(1, emitted.size)
        assertEquals("cellular", emitted.single().transport)

        // Unregister is idempotent and stops further emissions.
        monitor.unregister()
        assertFalse(monitor.isRegistered)
        assertEquals(1, unregisterCalls)

        capturedTracker!!.onAvailable(3L, "wifi")
        assertEquals(1, emitted.size)

        monitor.unregister()
        assertEquals(1, unregisterCalls)
    }

    @Test
    fun monitorFailsSafeWhenRegistrarOrUnregisterThrows() {
        val throwingRegisterMonitor = NetworkHandoffMonitor(
            registrar = { throw SecurityException("Missing ACCESS_NETWORK_STATE") },
            emitEvent = {}
        )
        assertFalse(throwingRegisterMonitor.registerForTesting())
        assertFalse(throwingRegisterMonitor.isRegistered)
        // Unregister after failed register must not throw.
        throwingRegisterMonitor.unregister()

        var unregisterAttempts = 0
        val throwingUnregisterMonitor = NetworkHandoffMonitor(
            registrar = {
                object : NetworkCallbackRegistrationHandle {
                    override fun unregister() {
                        unregisterAttempts++
                        throw IllegalArgumentException("Callback already unregistered")
                    }
                }
            },
            emitEvent = {}
        )
        assertTrue(throwingUnregisterMonitor.registerForTesting())
        throwingUnregisterMonitor.unregister()
        assertFalse(throwingUnregisterMonitor.isRegistered)
        assertEquals(1, unregisterAttempts)
    }
}
