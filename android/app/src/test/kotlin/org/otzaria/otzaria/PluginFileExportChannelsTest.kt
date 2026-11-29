package org.otzaria.otzaria

import android.content.Intent
import org.junit.Assert.*
import org.junit.Test

class PluginFileExportChannelsTest {
    private class Export(private val code: Int, pending: Boolean = true) : PluginFileExportResultHandler {
        override var isAwaitingResult = pending
        var cancelled = false
        var results = 0
        var cleanup = false
        var onDispose: () -> Unit = {}

        override fun dispose() { cancelled = true; onDispose() }

        override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?): Boolean {
            if (!isAwaitingResult || requestCode != code) return false
            isAwaitingResult = false
            results++
            cleanup = cancelled
            return true
        }
    }

    @Test fun detachedPickerStillReceivesItsResultAfterAnEngineReconnect() {
        val channels = PluginFileExportChannels()
        val old = Export(101)
        channels.attach { old }
        channels.detach()
        val current = Export(102)
        channels.attach { current }
        assertTrue(channels.onActivityResult(101, -1, null))
        assertEquals(1, old.results)
        assertTrue(old.cleanup)
        assertEquals(0, current.results)
        assertTrue(current.isAwaitingResult)
        assertTrue(channels.onActivityResult(102, -1, null))
        assertFalse(current.cleanup)
        assertFalse(channels.onActivityResult(101, -1, null))
    }

    @Test fun newerExportMayFinishBeforeTheDetachedPickerReturns() {
        val channels = PluginFileExportChannels()
        val old = Export(201)
        val current = Export(202)
        channels.attach { old }
        channels.attach { current }
        assertTrue(channels.onActivityResult(202, -1, null))
        assertEquals(0, old.results)
        assertEquals(1, current.results)
        assertTrue(channels.onActivityResult(201, -1, null))
        assertTrue(old.cleanup)
    }

    @Test fun detachingRegistersTheOldHandlerBeforeDismissalCanReturnAResult() {
        val channels = PluginFileExportChannels()
        val old = Export(301)
        old.onDispose = { assertTrue(channels.onActivityResult(301, 0, null)) }
        channels.attach { old }
        channels.detach()
        assertEquals(1, old.results)
        assertTrue(old.cleanup)
    }

    @Test fun unrelatedActivityResultsAndRepeatedDetachDoNotConsumeAnExport() {
        val channels = PluginFileExportChannels()
        val old = Export(401)
        channels.attach { old }
        channels.detach()
        channels.detach()
        assertFalse(channels.onActivityResult(999, -1, null))
        assertEquals(0, old.results)
        assertTrue(channels.onActivityResult(401, 0, null))
        assertEquals(1, old.results)
        assertFalse(channels.onActivityResult(401, 0, null))
    }
}
