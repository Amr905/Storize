package com.amr905.storize.platform

import android.app.Activity
import android.content.ActivityNotFoundException
import android.content.Context
import android.content.Intent
import android.net.Uri
import android.provider.DocumentsContract
import android.provider.OpenableColumns
import androidx.core.content.FileProvider
import io.flutter.embedding.engine.plugins.activity.ActivityPluginBinding
import io.flutter.plugin.common.MethodChannel
import io.flutter.plugin.common.PluginRegistry
import java.io.ByteArrayOutputStream
import java.io.File
import java.io.IOException
import java.io.InputStream

/** Pure rules for backup files (FR-86). Unit-tested. */
object BackupPolicy {
    /** The largest backup file, in bytes. Mirrors `BackupCodec.maxBytes` in Dart. */
    const val MAX_BYTES = 2 * 1024 * 1024
    const val MIME = "application/json"
    private const val MAX_NAME = 64
    private const val FALLBACK_NAME = "storize-backup.json"

    /** A safe `.json` file name: letters, digits, `.`, `_` and `-` only, no path parts. */
    fun sanitizeName(raw: String?): String {
        val cleaned = (raw ?: "").substringAfterLast('/').substringAfterLast('\\').filter {
            it in 'a'..'z' || it in 'A'..'Z' || it in '0'..'9' || it == '.' || it == '_' || it == '-'
        }.trimStart('.')
        val base = cleaned.removeSuffix(".json").removeSuffix(".JSON").trimEnd('.')
        if (base.isEmpty()) return FALLBACK_NAME
        return base.take(MAX_NAME - ".json".length) + ".json"
    }

    /** Throws INVALID_ARGUMENT when [size] is over the cap. */
    fun requireWithinCap(size: Long) {
        if (size > MAX_BYTES) throw PluginException(ErrorCodes.INVALID_ARGUMENT, "File is too large")
    }

    /** Reads at most [MAX_BYTES]; refuses a longer stream without reading it all. */
    fun readCapped(input: InputStream): ByteArray {
        val out = ByteArrayOutputStream()
        val buffer = ByteArray(8192)
        var total = 0
        while (true) {
            val n = input.read(buffer)
            if (n < 0) break
            total += n
            requireWithinCap(total.toLong())
            out.write(buffer, 0, n)
        }
        return out.toByteArray()
    }
}

/**
 * Save, pick and share of the backup file (FR-86). Uses the Storage Access Framework, so no
 * storage permission is needed. One request at a time. Call on the main thread. Never logs file
 * contents or names.
 */
class BackupFileOps(
    private val context: Context,
    private val share: ShareOps,
) : PluginRegistry.ActivityResultListener {
    private var binding: ActivityPluginBinding? = null
    private var pending: MethodChannel.Result? = null
    private var pendingRequest = 0
    private var pendingBytes: ByteArray? = null

    fun attach(binding: ActivityPluginBinding) {
        this.binding = binding
        binding.addActivityResultListener(this)
    }

    fun detach() {
        binding?.removeActivityResultListener(this)
        binding = null
        finishCancelled()
    }

    /** Answers `true` when saved, `false` when the user cancelled. */
    fun save(
        name: String?,
        bytes: ByteArray?,
        result: MethodChannel.Result,
    ) {
        if (bytes == null) throw PluginException(ErrorCodes.INVALID_ARGUMENT, "bytes are required")
        BackupPolicy.requireWithinCap(bytes.size.toLong())
        val intent =
            Intent(Intent.ACTION_CREATE_DOCUMENT).apply {
                addCategory(Intent.CATEGORY_OPENABLE)
                type = BackupPolicy.MIME
                putExtra(Intent.EXTRA_TITLE, BackupPolicy.sanitizeName(name))
                if (android.os.Build.VERSION.SDK_INT >= 26) {
                    putExtra(
                        DocumentsContract.EXTRA_INITIAL_URI,
                        Uri.parse("content://com.android.externalstorage.documents/document/primary%3ADownload"),
                    )
                }
            }
        start(intent, REQUEST_SAVE, result, bytes)
    }

    /** Answers the file bytes (at most [BackupPolicy.MAX_BYTES]) or null when cancelled. */
    fun pick(result: MethodChannel.Result) {
        val intent =
            Intent(Intent.ACTION_OPEN_DOCUMENT).apply {
                addCategory(Intent.CATEGORY_OPENABLE)
                type = "*/*"
                putExtra(Intent.EXTRA_MIME_TYPES, arrayOf(BackupPolicy.MIME, "text/plain", "application/octet-stream"))
            }
        start(intent, REQUEST_PICK, result, null)
    }

    /** Writes the file to the cache and opens the share sheet. Returns true. */
    fun shareFile(
        name: String?,
        bytes: ByteArray?,
    ): Boolean {
        if (bytes == null) throw PluginException(ErrorCodes.INVALID_ARGUMENT, "bytes are required")
        BackupPolicy.requireWithinCap(bytes.size.toLong())
        val dir = File(context.cacheDir, "backup").apply { mkdirs() }
        dir.listFiles()?.forEach { it.delete() }
        val file = File(dir, BackupPolicy.sanitizeName(name))
        file.writeBytes(bytes)
        val uri =
            try {
                FileProvider.getUriForFile(context, context.packageName + ".storize.files", file)
            } catch (e: IllegalArgumentException) {
                throw PluginException(ErrorCodes.PERMISSION_DENIED, "Path is not shareable")
            }
        return share.shareUri(uri, BackupPolicy.MIME)
    }

    private fun start(
        intent: Intent,
        request: Int,
        result: MethodChannel.Result,
        bytes: ByteArray?,
    ) {
        val activity = binding?.activity ?: throw PluginException(ErrorCodes.UNAVAILABLE, "No screen is available")
        if (pending != null) throw PluginException(ErrorCodes.UNAVAILABLE, "Another file request is running")
        pending = result
        pendingRequest = request
        pendingBytes = bytes
        try {
            activity.startActivityForResult(intent, request)
        } catch (e: ActivityNotFoundException) {
            clear()
            throw PluginException(ErrorCodes.UNAVAILABLE, "No app can handle the file request")
        }
    }

    override fun onActivityResult(
        requestCode: Int,
        resultCode: Int,
        data: Intent?,
    ): Boolean {
        if (requestCode != REQUEST_SAVE && requestCode != REQUEST_PICK) return false
        val result = pending ?: return false
        if (requestCode != pendingRequest) return false
        val bytes = pendingBytes
        clear()
        val uri = data?.data
        if (resultCode != Activity.RESULT_OK || uri == null) {
            result.success(if (requestCode == REQUEST_SAVE) false else null)
            return true
        }
        try {
            if (requestCode == REQUEST_SAVE) {
                val out =
                    context.contentResolver.openOutputStream(uri, "wt")
                        ?: throw PluginException(ErrorCodes.IO_ERROR, "Could not open the file")
                out.use { it.write(bytes ?: ByteArray(0)) }
                result.success(true)
            } else {
                result.success(read(uri))
            }
        } catch (e: Throwable) {
            val (code, message) = mapThrowable(e)
            result.error(code, message, null)
        }
        return true
    }

    private fun read(uri: Uri): ByteArray {
        context.contentResolver.query(uri, arrayOf(OpenableColumns.SIZE), null, null, null)?.use { c ->
            if (c.moveToFirst() && !c.isNull(0)) BackupPolicy.requireWithinCap(c.getLong(0))
        }
        val input =
            context.contentResolver.openInputStream(uri)
                ?: throw PluginException(ErrorCodes.SOURCE_NOT_FOUND, "File is missing")
        try {
            return input.use { BackupPolicy.readCapped(it) }
        } catch (e: IOException) {
            throw PluginException(ErrorCodes.IO_ERROR, "Could not read the file")
        }
    }

    private fun finishCancelled() {
        val result = pending
        val request = pendingRequest
        clear()
        result?.success(if (request == REQUEST_SAVE) false else null)
    }

    private fun clear() {
        pending = null
        pendingBytes = null
        pendingRequest = 0
    }

    companion object {
        const val REQUEST_SAVE = 0x5711
        const val REQUEST_PICK = 0x5712
    }
}
