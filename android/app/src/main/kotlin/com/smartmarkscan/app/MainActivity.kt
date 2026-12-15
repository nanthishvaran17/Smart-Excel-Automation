package com.smartmarkscan.app

import android.content.Intent
import android.net.Uri
import android.os.Build
import android.os.Bundle
import android.provider.OpenableColumns
import io.flutter.embedding.android.FlutterFragmentActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.io.FileOutputStream

class MainActivity : FlutterFragmentActivity() {
    private val channelName = "smart_excel/incoming_files"
    private var methodChannel: MethodChannel? = null
    private var pendingIncomingPath: String? = null
    private var pendingIncomingLink: String? = null

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        val channel = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, channelName)
        methodChannel = channel
        channel.setMethodCallHandler { call, result ->
            when (call.method) {
                "getInitialIncomingFile" -> {
                    val path = pendingIncomingPath
                    pendingIncomingPath = null
                    result.success(path)
                }
                "getInitialIncomingLink" -> {
                    val link = pendingIncomingLink
                    pendingIncomingLink = null
                    result.success(link)
                }
                else -> result.notImplemented()
            }
        }
    }

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        extractIncomingUri(intent)?.let { uri ->
            if (uri.scheme.equals("smartexcel", ignoreCase = true)) {
                pendingIncomingLink = uri.toString()
            } else {
                pendingIncomingPath = copyUriToCache(uri)
            }
        }
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        setIntent(intent)
        extractIncomingUri(intent)?.let { uri ->
            if (uri.scheme.equals("smartexcel", ignoreCase = true)) {
                val link = uri.toString()
                val ch = methodChannel
                if (ch != null) {
                    ch.invokeMethod("onIncomingLink", link)
                } else {
                    pendingIncomingLink = link
                }
            } else {
                val copied = copyUriToCache(uri)
                if (copied != null) {
                    val ch = methodChannel
                    if (ch != null) {
                        ch.invokeMethod("onIncomingFile", copied)
                    } else {
                        pendingIncomingPath = copied
                    }
                }
            }
        }
    }

    private fun extractIncomingUri(intent: Intent?): Uri? {
        if (intent == null) return null
        return when (intent.action) {
            Intent.ACTION_VIEW -> intent.data
            Intent.ACTION_SEND -> {
                if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
                    intent.getParcelableExtra(Intent.EXTRA_STREAM, Uri::class.java)
                } else {
                    @Suppress("DEPRECATION")
                    intent.getParcelableExtra(Intent.EXTRA_STREAM)
                }
            }
            else -> null
        }
    }

    private fun copyUriToCache(uri: Uri): String? {
        return try {
            val fileName = resolveFileName(uri) ?: "shared_file_${System.currentTimeMillis()}"
            val outDir = File(cacheDir, "incoming")
            if (!outDir.exists()) outDir.mkdirs()
            val safeName = fileName.replace(Regex("[^a-zA-Z0-9._-]"), "_")
            val outFile = File(outDir, safeName)
            contentResolver.openInputStream(uri)?.use { input ->
                FileOutputStream(outFile).use { output ->
                    input.copyTo(output)
                }
            } ?: return null
            outFile.absolutePath
        } catch (_: Exception) {
            null
        }
    }

    private fun resolveFileName(uri: Uri): String? {
        if (uri.scheme == "content") {
            contentResolver.query(uri, arrayOf(OpenableColumns.DISPLAY_NAME), null, null, null)
                ?.use { cursor ->
                    if (cursor.moveToFirst()) {
                        val idx = cursor.getColumnIndex(OpenableColumns.DISPLAY_NAME)
                        if (idx >= 0) return cursor.getString(idx)
                    }
                }
        }
        return uri.lastPathSegment
    }
}
