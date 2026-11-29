package org.otzaria.otzaria

import android.app.Activity
import android.content.Intent
import android.net.Uri
import android.os.Handler
import android.os.Looper
import android.provider.DocumentsContract
import android.util.Log
import android.webkit.MimeTypeMap
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.io.FileInputStream
import java.io.OutputStream
import java.util.Locale
import java.util.concurrent.Executors
import java.util.concurrent.atomic.AtomicInteger

internal class PluginFileExportChannel(activity: Activity, messenger: BinaryMessenger) {
    private var activity: Activity? = activity
    private val cache = activity.applicationContext.cacheDir
    private val resolver = activity.applicationContext.contentResolver
    private val channel = MethodChannel(messenger, "otzaria/plugin_file_export")
    private val worker = Executors.newSingleThreadExecutor()
    private val main = Handler(Looper.getMainLooper())
    private var pending: Pending? = null

    private data class Pending(
        val operation: PdfFileExportOperation,
        val code: Int,
        val path: String,
        val fileName: String,
        val blockedExtensions: Set<String>,
        val reply: MethodChannel.Result,
        var picking: Boolean = true,
    )

    init {
        channel.setMethodCallHandler { call, reply ->
            when (call.method) {
                "exportFile" -> start(call, reply)
                "cancelExport" -> cancel(call, reply)
                else -> reply.notImplemented()
            }
        }
    }

    private fun operationId(call: MethodCall): String? =
        call.argument<String>("operationId")?.takeIf {
            call.argument<Int>("version") == 1 && it.matches(Regex("[0-9a-f]{64}"))
        }

    private fun start(call: MethodCall, reply: MethodChannel.Result) {
        val id = operationId(call)
        val path = call.argument<String>("sourcePath")
        val name = call.argument<String>("fileName")
        val blocked = call.argument<List<String>>("blockedExtensions")
        if (id == null || path == null || name == null || blocked.isNullOrEmpty() ||
            name.isBlank() || name.any { it == '/' || it == '\\' || it.code < 32 }) {
            reply.error("invalid_request", "Invalid plugin file export", null)
            return
        }
        if (pending != null || activity == null) {
            reply.success(PdfFileExportTerminal(id, "failed", errorCode = "export_busy").toMap())
            return
        }
        val code = nextRequestCode.getAndIncrement()
        if (code < FIRST_REQUEST_CODE || code > LAST_REQUEST_CODE) {
            reply.success(PdfFileExportTerminal(id, "failed", errorCode = "request_codes_exhausted").toMap())
            return
        }
        val current = Pending(PdfFileExportOperation(id), code, path, name, blocked.toSet(), reply)
        pending = current
        try {
            // ACTION_CREATE_DOCUMENT יכול להחזיר קובץ קיים שאסור לנו למחוק.
            activity!!.startActivityForResult(Intent(Intent.ACTION_OPEN_DOCUMENT_TREE).apply {
                addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION or Intent.FLAG_GRANT_WRITE_URI_PERMISSION)
            }, code)
        } catch (error: Exception) {
            complete(current, PdfFileExportTerminal(id, current.operation.finishUnsuccessful(),
                errorCode = "picker_failed", errorMessage = error.message))
        }
    }

    private fun cancel(call: MethodCall, reply: MethodChannel.Result) {
        val id = operationId(call)
        if (id == null) {
            reply.error("invalid_request", "Invalid plugin export cancellation", null)
            return
        }
        val current = pending?.takeIf { it.operation.id == id }
        val accepted = current?.operation?.cancel() == true
        reply.success(mapOf("operationId" to id, "accepted" to accepted))
        if (accepted && current.picking) cancelPicker(current)
    }

    fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?): Boolean {
        val current = pending ?: return false
        if (requestCode != current.code || !current.picking) return false
        current.picking = false
        val tree = data?.data
        if (resultCode == Activity.RESULT_CANCELED) {
            current.operation.cancel()
            complete(current, PdfFileExportTerminal(current.operation.id, current.operation.finishUnsuccessful()))
        } else if (resultCode != Activity.RESULT_OK || tree == null ||
            tree.scheme != "content" || !DocumentsContract.isTreeUri(tree)) {
            complete(current, PdfFileExportTerminal(current.operation.id, current.operation.finishUnsuccessful(),
                errorCode = "invalid_tree"))
        } else {
            worker.execute {
                val result = PdfFileExportWorker.export(
                    current.operation,
                    { openSource(current) },
                    documentStore(tree, current),
                )
                main.post { complete(current, result) }
            }
        }
        return true
    }

    private fun openSource(current: Pending): PdfFileExportSource {
        val file = File(current.path)
        val expected = File(cache, "otzaria_plugin_uploads/${current.operation.id}.part")
        if (file.canonicalFile != expected.canonicalFile || !file.isFile) {
            throw PdfFileExportFailure("invalid_source", "The plugin upload is unavailable")
        }
        val input = FileInputStream(file)
        return try { PdfFileExportSource(input, input.channel.size()) }
        catch (error: Exception) { input.close(); throw error }
    }

    fun dispose() {
        channel.setMethodCallHandler(null)
        pending?.let { current ->
            current.operation.cancel()
            if (current.picking) cancelPicker(current)
        }
        activity = null
        if (pending == null) worker.shutdown()
    }

    private fun complete(current: Pending, result: PdfFileExportTerminal) {
        if (pending !== current) return
        pending = null
        if (activity == null) worker.shutdown()
        try { current.reply.success(result.toMap()) } catch (error: RuntimeException) {
            Log.w("PluginFileExport", "Export completed after the engine detached", error)
        }
    }

    private fun cancelPicker(current: Pending) {
        complete(current, PdfFileExportTerminal(current.operation.id, current.operation.finishUnsuccessful()))
        try { activity?.finishActivity(current.code) } catch (error: RuntimeException) {
            Log.w("PluginFileExport", "Could not close the document picker", error)
        }
    }

    private fun documentStore(tree: Uri, current: Pending): PdfFileExportStore {
        val mimeType = MimeTypeMap.getSingleton()
            .getMimeTypeFromExtension(current.fileName.substringAfterLast('.', "").lowercase(Locale.ROOT))
            ?: "application/octet-stream"
        val store = PdfFileExportChannel.AndroidDocumentStore(resolver, tree, current.fileName, mimeType)
        return object : PdfFileExportStore by store {
            override fun openOutput(document: String): OutputStream {
                val name = store.displayName(document)?.takeIf { it.isNotBlank() }
                    ?: throw PdfFileExportFailure("invalid_name", "The provider did not return a document name")
                val extension = name.replace('\\', '/').substringAfterLast('/').trimEnd('.', ' ')
                    .substringAfterLast('.', "").lowercase(Locale.ROOT)
                if (extension in current.blockedExtensions) {
                    throw PdfFileExportFailure("forbidden", "Executable export is blocked")
                }
                return store.openOutput(document)
            }
        }
    }

    companion object {
        private const val FIRST_REQUEST_CODE = 0x50450000
        private const val LAST_REQUEST_CODE = 0x5045ffff
        private val nextRequestCode = AtomicInteger(FIRST_REQUEST_CODE)
    }
}
