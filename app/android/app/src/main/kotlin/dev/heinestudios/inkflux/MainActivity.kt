// SPDX-FileCopyrightText: 2026 Lukas Heine (Heine Studios) and InkFlux contributors
// SPDX-License-Identifier: AGPL-3.0-or-later
package dev.heinestudios.inkflux

import android.app.Activity
import android.content.Intent
import android.net.Uri
import android.provider.OpenableColumns
import androidx.core.content.FileProvider
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.util.UUID
import java.util.concurrent.Executors

/**
 * Hands single files between InkFlux and other apps:
 *
 * - "Open with": an ACTION_VIEW intent for a `.onf` file is copied into the
 *   cache and its name and path are given to Dart (`initialIncoming` for the
 *   intent that started the app, `incoming` for later ones).
 * - Picking: `pickFile` opens the system document picker and copies the chosen
 *   file into the cache on a background thread. Providers such as Nextcloud
 *   download the file when it is opened, which is not allowed on the main
 *   thread (the file_selector plugin did that and crashed the app).
 * - Export: `shareFile` writes the bytes to the cache and opens the system
 *   share sheet. This is a temporary stand-in for a "Save as" dialog
 *   (see docs/android-storage.md and the milestone 5a report).
 */
class MainActivity : FlutterActivity() {
    private var channel: MethodChannel? = null
    private var pending: Map<String, String>? = null
    private var pickResult: MethodChannel.Result? = null
    private val worker = Executors.newSingleThreadExecutor()

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        pending = readIncoming(intent)
        val ch = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, CHANNEL)
        ch.setMethodCallHandler { call, result ->
            when (call.method) {
                "initialIncoming" -> {
                    val file = pending
                    pending = null
                    result.success(file)
                }
                "pickFile" -> startPick(call.argument<List<String>>("mimeTypes"), result)
                "shareFile" -> {
                    val name = call.argument<String>("name")
                    val bytes = call.argument<ByteArray>("bytes")
                    if (name == null || bytes == null) {
                        result.error("bad_arguments", "name and bytes are required", null)
                    } else {
                        try {
                            share(name, bytes)
                            result.success(null)
                        } catch (e: Exception) {
                            result.error("share_failed", e.message, null)
                        }
                    }
                }
                else -> result.notImplemented()
            }
        }
        channel = ch
    }

    private fun startPick(mimeTypes: List<String>?, result: MethodChannel.Result) {
        if (pickResult != null) {
            result.error("busy", "A file is being picked already", null)
            return
        }
        val types = mimeTypes?.filter { it.isNotBlank() }.orEmpty()
        val intent = Intent(Intent.ACTION_OPEN_DOCUMENT).apply {
            addCategory(Intent.CATEGORY_OPENABLE)
            type = if (types.size == 1) types[0] else "*/*"
            if (types.size > 1) putExtra(Intent.EXTRA_MIME_TYPES, types.toTypedArray())
        }
        pickResult = result
        try {
            startActivityForResult(intent, PICK_REQUEST)
        } catch (e: Exception) {
            pickResult = null
            result.error("pick_failed", e.message, null)
        }
    }

    @Deprecated("Deprecated in Java")
    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        if (requestCode != PICK_REQUEST) {
            super.onActivityResult(requestCode, resultCode, data)
            return
        }
        val result = pickResult ?: return
        pickResult = null
        val uri = data?.data
        if (resultCode != Activity.RESULT_OK || uri == null) {
            result.success(null)
            return
        }
        // Reading a content URI may mean a download (Nextcloud), so it must
        // not happen on the main thread. Any failure goes back to Dart as an
        // error; nothing may escape and end the app.
        worker.execute {
            try {
                val name = displayName(uri) ?: "file"
                val dir = File(cacheDir, "incoming/" + UUID.randomUUID())
                dir.mkdirs()
                val target = File(dir, safeName(name))
                val input = contentResolver.openInputStream(uri)
                    ?: throw java.io.IOException("The provider gave no data")
                input.use { it -> target.outputStream().use { out -> it.copyTo(out) } }
                val map = mapOf("name" to name, "path" to target.absolutePath)
                runOnUiThread { result.success(map) }
            } catch (e: Throwable) {
                runOnUiThread { result.error("read_failed", e.message, null) }
            }
        }
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        val file = readIncoming(intent) ?: return
        channel?.invokeMethod("incoming", file)
    }

    /** Copies the file of an ACTION_VIEW intent into the cache. */
    private fun readIncoming(intent: Intent?): Map<String, String>? {
        if (intent == null || intent.action != Intent.ACTION_VIEW) return null
        val uri: Uri = intent.data ?: return null
        // The same intent must not be handled twice (for example after the
        // activity is recreated).
        intent.action = null
        val name = displayName(uri) ?: "note.onf"
        return try {
            val dir = File(cacheDir, "incoming/" + UUID.randomUUID())
            dir.mkdirs()
            val target = File(dir, safeName(name))
            contentResolver.openInputStream(uri)?.use { input ->
                target.outputStream().use { output -> input.copyTo(output) }
            } ?: return null
            mapOf("name" to name, "path" to target.absolutePath)
        } catch (e: Exception) {
            null
        }
    }

    private fun displayName(uri: Uri): String? {
        if (uri.scheme == "content") {
            contentResolver.query(uri, arrayOf(OpenableColumns.DISPLAY_NAME), null, null, null)
                ?.use { c ->
                    if (c.moveToFirst()) {
                        val i = c.getColumnIndex(OpenableColumns.DISPLAY_NAME)
                        if (i >= 0) return c.getString(i)
                    }
                }
        }
        return uri.lastPathSegment?.substringAfterLast('/')
    }

    /** A name that is safe as a single file name in the cache. */
    private fun safeName(name: String): String =
        name.replace(Regex("[/\\\\\u0000]"), "_").ifBlank { "note.onf" }

    private fun share(name: String, bytes: ByteArray) {
        val dir = File(cacheDir, "export")
        dir.mkdirs()
        // Copies older than a day are not needed any more.
        val limit = System.currentTimeMillis() - 24L * 60 * 60 * 1000
        dir.listFiles()?.filter { it.lastModified() < limit }?.forEach { it.delete() }
        val file = File(dir, safeName(name))
        file.writeBytes(bytes)
        val uri = FileProvider.getUriForFile(this, "$packageName.fileprovider", file)
        val send = Intent(Intent.ACTION_SEND).apply {
            type = "application/octet-stream"
            putExtra(Intent.EXTRA_STREAM, uri)
            addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
        }
        startActivity(Intent.createChooser(send, name))
    }

    companion object {
        private const val CHANNEL = "dev.heinestudios.inkflux/exchange"
        private const val PICK_REQUEST = 7421
    }
}
