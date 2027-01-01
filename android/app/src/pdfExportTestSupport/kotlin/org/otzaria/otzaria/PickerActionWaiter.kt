package org.otzaria.otzaria

/**
 * Accessibility trees can be replaced between observing a node and acting on
 * it. Acquire a fresh target for every rejected attempt, and never retry an
 * accepted action. Unexpected exceptions still fail the instrumentation.
 *
 * This source is shared only by JVM tests and the opt-in instrumentation APK.
 */
internal fun <T : Any> awaitPickerAction(
    description: String,
    acquire: () -> T?,
    act: (T) -> Boolean,
    nowMillis: () -> Long,
    pauseMillis: (Long) -> Unit,
    timeoutMillis: Long = 15_000,
    pollMillis: Long = 25,
    describeOnTimeout: () -> String? = { null },
): T {
    require(timeoutMillis > 0 && pollMillis > 0)
    val deadline = nowMillis() + timeoutMillis
    while (nowMillis() < deadline) {
        val target = acquire()
        if (nowMillis() >= deadline) break
        if (target != null && act(target)) return target
        val remaining = deadline - nowMillis()
        if (remaining > 0) pauseMillis(minOf(pollMillis, remaining))
    }
    // A broken diagnostic must not replace the timeout it is meant to explain.
    val details = runCatching(describeOnTimeout).getOrElse { "Diagnostics failed: $it" }
    val suffix = if (details == null) "" else "\n$details"
    error("Timed out: $description (no accepted accessibility action)$suffix")
}
