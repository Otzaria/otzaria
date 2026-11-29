package org.otzaria.otzaria

import android.content.Intent

internal interface PluginFileExportResultHandler {
    val isAwaitingResult: Boolean
    fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?): Boolean
    fun dispose()
}

internal class PluginFileExportChannels {
    private var active: PluginFileExportResultHandler? = null
    private val detached = mutableListOf<PluginFileExportResultHandler>()

    fun attach(create: () -> PluginFileExportResultHandler) {
        detach()
        active = create()
    }

    fun detach() {
        val previous = active ?: return
        active = null
        // ACTION_CREATE_DOCUMENT יכול להחזיר מסמך חדש גם אחרי ניתוק ה-engine.
        if (previous.isAwaitingResult) detached.add(previous)
        previous.dispose()
    }

    fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?): Boolean {
        if (active?.onActivityResult(requestCode, resultCode, data) == true) return true
        for (previous in detached.toList()) {
            if (previous.onActivityResult(requestCode, resultCode, data)) {
                detached.remove(previous)
                return true
            }
        }
        return false
    }
}
