package org.otzaria.otzaria

import org.junit.Assert.assertEquals
import org.junit.Assert.assertSame
import org.junit.Assert.assertTrue
import org.junit.Assert.fail
import org.junit.Test

class PickerActionWaiterTest {
    private class Clock {
        var now = 0L
        val pauses = mutableListOf<Long>()
        fun pause(duration: Long) {
            pauses += duration
            now += duration
        }
    }

    @Test
    fun missingAndStaleSnapshotsAreReacquiredBeforeClicking() {
        val clock = Clock()
        val snapshots = listOf(null, "stale", "fresh")
        var acquisitions = 0
        val clicked = mutableListOf<String>()

        val accepted = awaitPickerAction(
            description = "fixture root",
            acquire = { snapshots[acquisitions++] },
            act = { node -> clicked += node; node == "fresh" },
            nowMillis = { clock.now },
            pauseMillis = clock::pause,
        )

        assertEquals("fresh", accepted)
        assertEquals(3, acquisitions)
        assertEquals(listOf("stale", "fresh"), clicked)
        assertEquals(listOf(25L, 25L), clock.pauses)
    }

    @Test
    fun acceptedActionStopsWithoutAnotherAcquisitionOrClick() {
        val clock = Clock()
        var acquisitions = 0
        var clicks = 0
        val target = Any()

        assertSame(target, awaitPickerAction(
            description = "Allow",
            acquire = { check(++acquisitions == 1); target },
            act = { check(++clicks == 1); true },
            nowMillis = { clock.now },
            pauseMillis = clock::pause,
        ))

        assertEquals(1, acquisitions)
        assertEquals(1, clicks)
        assertTrue(clock.pauses.isEmpty())
    }

    @Test
    fun missingTargetCannotPassAndHasABoundedTimeout() {
        val clock = Clock()
        var acquisitions = 0
        val error = expectTimeout {
            awaitPickerAction<Any>(
                description = "fixture root",
                acquire = { acquisitions++; null },
                act = { fail("Cannot act without an acquired target"); true },
                nowMillis = { clock.now },
                pauseMillis = clock::pause,
                timeoutMillis = 60,
            )
        }
        assertTrue(error.message!!.contains("fixture root"))
        assertEquals(3, acquisitions)
        assertEquals(60L, clock.now)
        assertEquals(listOf(25L, 25L, 10L), clock.pauses)
    }

    @Test
    fun rejectedActionsCannotPassAndEachAttemptGetsANewSnapshot() {
        val clock = Clock()
        var acquisitions = 0
        val clicked = mutableListOf<Int>()
        expectTimeout {
            awaitPickerAction<Int>(
                description = "Use this folder",
                acquire = { ++acquisitions },
                act = { node -> clicked += node; false },
                nowMillis = { clock.now },
                pauseMillis = clock::pause,
                timeoutMillis = 60,
            )
        }
        assertEquals(listOf(1, 2, 3), clicked)
        assertEquals(60L, clock.now)
    }

    @Test
    fun slowAcquisitionCannotClickAfterTheDeadline() {
        val clock = Clock()
        expectTimeout {
            awaitPickerAction<Any>(
                description = "fixture root",
                acquire = { clock.now = 15_000; Any() },
                act = { fail("Deadline expired during acquisition"); true },
                nowMillis = { clock.now },
                pauseMillis = clock::pause,
            )
        }
        assertTrue(clock.pauses.isEmpty())
    }

    @Test
    fun unexpectedActionErrorsAreNotRetriedOrHidden() {
        val clock = Clock()
        val original = IllegalArgumentException("unexpected failure")
        var acquisitions = 0
        try {
            awaitPickerAction(
                description = "fixture root",
                acquire = { acquisitions++; Any() },
                act = { throw original },
                nowMillis = { clock.now },
                pauseMillis = clock::pause,
            )
            fail("Expected the original failure")
        } catch (error: IllegalArgumentException) {
            assertSame(original, error)
        }
        assertEquals(1, acquisitions)
        assertTrue(clock.pauses.isEmpty())
    }

    @Test
    fun timeoutMessageCarriesTheDiagnosticsTakenAtTheDeadline() {
        val clock = Clock()
        var takenAt = -1L
        val error = expectTimeout {
            awaitPickerAction<Any>(
                description = "fixture root",
                acquire = { null },
                act = { true },
                nowMillis = { clock.now },
                pauseMillis = clock::pause,
                timeoutMillis = 60,
                describeOnTimeout = { takenAt = clock.now; "Active window: launcher" },
            )
        }
        assertEquals(60L, takenAt)
        assertTrue(error.message!!.endsWith("\nActive window: launcher"))
    }

    @Test
    fun acceptedActionDoesNotTakeDiagnostics() {
        val clock = Clock()
        awaitPickerAction(
            description = "fixture root",
            acquire = { Any() },
            act = { true },
            nowMillis = { clock.now },
            pauseMillis = clock::pause,
            describeOnTimeout = { throw AssertionError("Diagnostics are for timeouts only") },
        )
    }

    @Test
    fun failingDiagnosticsDoNotHideTheTimeout() {
        val clock = Clock()
        val error = expectTimeout {
            awaitPickerAction<Any>(
                description = "fixture root",
                acquire = { null },
                act = { true },
                nowMillis = { clock.now },
                pauseMillis = clock::pause,
                timeoutMillis = 60,
                describeOnTimeout = { throw IllegalStateException("tree is gone") },
            )
        }
        assertTrue(error.message!!.contains("fixture root"))
        assertTrue(error.message!!.contains("tree is gone"))
    }

    private fun expectTimeout(action: () -> Unit): IllegalStateException {
        try {
            action()
        } catch (error: IllegalStateException) {
            assertTrue(error.message!!.startsWith("Timed out:"))
            return error
        }
        throw AssertionError("An absent or rejected picker action must fail")
    }
}
