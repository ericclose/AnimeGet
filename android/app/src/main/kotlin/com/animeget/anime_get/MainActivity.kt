package com.animeget.anime_get

import android.app.DownloadManager
import android.content.ActivityNotFoundException
import android.content.ContentValues
import android.content.Intent
import android.media.MediaCodec
import android.media.MediaExtractor
import android.media.MediaFormat
import android.media.MediaMuxer
import android.media.MediaScannerConnection
import android.net.Uri
import android.os.Build
import android.os.Environment
import android.os.FileUtils
import android.provider.DocumentsContract
import android.provider.MediaStore
import android.webkit.MimeTypeMap
import androidx.core.content.FileProvider
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.io.FileInputStream
import java.nio.ByteBuffer
import java.util.Locale
import kotlin.concurrent.thread

class MainActivity : FlutterActivity() {
    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        val messenger = flutterEngine.dartExecutor.binaryMessenger

        MethodChannel(messenger, "com.animeget/media_remux").setMethodCallHandler { call, result ->
            if (call.method == "remuxTsToMp4") {
                val input = call.argument<String>("inputPath")
                val output = call.argument<String>("outputPath")
                if (input.isNullOrEmpty() || output.isNullOrEmpty()) {
                    result.success(false)
                } else {
                    thread {
                        val ok = remuxTsToMp4(input, output)
                        runOnUiThread { result.success(ok) }
                    }
                }
            } else {
                result.notImplemented()
            }
        }

        MethodChannel(messenger, "com.animeget/system_files").setMethodCallHandler { call, result ->
            when (call.method) {
                "openFile" -> result.success(openFile(call.argument("path")))
                "showInFolder" -> result.success(showInFolder(call.argument("path")))
                "getDefaultDownloadDirectory" -> result.success(getDefaultDownloadDirectory())
                "deleteContentUri" -> result.success(deleteContentUri(call.argument("uri")))
                "exportToMediaStore" -> {
                    val src = call.argument<String>("sourcePath")
                    val name = call.argument<String>("displayName")
                    val rel = call.argument<String>("relativePath") ?: "Download/AnimeGet"
                    if (src.isNullOrBlank() || name.isNullOrBlank()) {
                        result.success(null)
                    } else {
                        thread {
                            val uri = exportToMediaStoreDownloads(src, name, rel)
                            runOnUiThread { result.success(uri) }
                        }
                    }
                }
                "scanFile" -> {
                    val p = call.argument<String>("path")
                    if (p.isNullOrBlank()) result.success(false)
                    else MediaScannerConnection.scanFile(applicationContext, arrayOf(p), null) { _, u ->
                        runOnUiThread { result.success(u != null) }
                    }
                }
                else -> result.notImplemented()
            }
        }
    }

    @Suppress("DEPRECATION")
    private fun getDefaultDownloadDirectory(): String {
        val pub = runCatching {
            File(Environment.getExternalStoragePublicDirectory(Environment.DIRECTORY_DOWNLOADS), "AnimeGet")
        }.getOrNull()
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
            return pub?.absolutePath ?: "/storage/emulated/0/Download/AnimeGet"
        }
        val candidates = listOfNotNull(
            pub,
            getExternalFilesDir(Environment.DIRECTORY_DOWNLOADS)?.let { File(it, "AnimeGet") },
            File(filesDir, "AnimeGet")
        )
        for (dir in candidates) {
            try {
                if (!dir.exists()) dir.mkdirs()
                if (dir.isDirectory && dir.canWrite()) return dir.absolutePath
            } catch (_: Exception) {}
        }
        return filesDir.absolutePath
    }

    private fun exportToMediaStoreDownloads(srcPath: String, displayName: String, relPath: String): String? {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.Q) return null
        val src = File(srcPath)
        if (!src.isFile) return null
        val safeName = displayName.substringAfterLast('/').substringAfterLast('\\').ifBlank { src.name }
        val cleanRel = relPath.trim('/').ifEmpty { "Download/AnimeGet" }
        val values = ContentValues().apply {
            put(MediaStore.Downloads.DISPLAY_NAME, safeName)
            put(MediaStore.Downloads.MIME_TYPE, inferMimeType(src))
            put(MediaStore.Downloads.RELATIVE_PATH, "$cleanRel/")
            put(MediaStore.Downloads.IS_PENDING, 1)
        }
        val resolver = applicationContext.contentResolver
        var inserted: Uri? = null
        return try {
            inserted = resolver.insert(MediaStore.Downloads.EXTERNAL_CONTENT_URI, values) ?: return null
            resolver.openOutputStream(inserted)?.use { out ->
                FileInputStream(src).use { input -> FileUtils.copy(input, out) }
            } ?: return run { resolver.delete(inserted, null, null); null }
            resolver.update(inserted, ContentValues().apply { put(MediaStore.Downloads.IS_PENDING, 0) }, null, null)
            inserted.toString()
        } catch (_: Exception) {
            inserted?.let { try { resolver.delete(it, null, null) } catch (_: Exception) {} }
            null
        }
    }

    private fun deleteContentUri(uriStr: String?): Boolean =
        if (uriStr.isNullOrBlank() || !uriStr.startsWith("content://")) false
        else try { applicationContext.contentResolver.delete(Uri.parse(uriStr), null, null) > 0 } catch (_: Exception) { false }

    private fun inferMimeType(file: File): String = when (val ext = file.extension.lowercase(Locale.ROOT)) {
        "mp4", "m4v", "mpg4" -> "video/mp4"
        "ts", "m2ts" -> "video/mp2t"
        "mkv" -> "video/x-matroska"
        "webm" -> "video/webm"
        "mov" -> "video/quicktime"
        "flv" -> "video/x-flv"
        "avi" -> "video/x-msvideo"
        "3gp" -> "video/3gpp"
        else -> MimeTypeMap.getSingleton().getMimeTypeFromExtension(ext)
            ?.takeIf { it != "application/octet-stream" } ?: "video/*"
    }

    private fun openFile(path: String?): Boolean {
        if (path.isNullOrBlank()) return false
        return try {
            val (uri, mime, title) = if (path.startsWith("content://")) {
                val u = Uri.parse(path)
                val m = contentResolver.getType(u)?.takeIf { it != "application/octet-stream" } ?: "video/*"
                Triple(u, m, u.lastPathSegment ?: "video")
            } else {
                val f = File(path)
                if (!f.isFile) return false
                Triple(FileProvider.getUriForFile(this, "$packageName.fileprovider", f), inferMimeType(f), f.name)
            }
            val intent = Intent(Intent.ACTION_VIEW).setDataAndType(uri, mime)
                .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_GRANT_READ_URI_PERMISSION)
            try { startActivity(intent) } catch (_: ActivityNotFoundException) {
                startActivity(Intent.createChooser(intent, title).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK))
            }
            true
        } catch (_: Exception) { false }
    }

    private fun tryStartActivity(intent: Intent): Boolean = try {
        startActivity(intent)
        true
    } catch (_: Exception) {
        false
    }

    private fun openDocRelPath(rel: String): Boolean {
        val clean = rel.trim('/')
        val docUri = DocumentsContract.buildDocumentUri(
            "com.android.externalstorage.documents",
            if (clean.isEmpty()) "primary:" else "primary:$clean"
        )
        val intent = Intent(Intent.ACTION_VIEW)
            .setDataAndType(docUri, DocumentsContract.Document.MIME_TYPE_DIR)
            .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_GRANT_READ_URI_PERMISSION)
        return tryStartActivity(intent)
    }

    private fun showInFolder(path: String?): Boolean = try {
        if (!path.isNullOrBlank() && path.startsWith("content://")) {
            var rel: String? = null
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
                try {
                    contentResolver.query(Uri.parse(path), arrayOf(MediaStore.MediaColumns.RELATIVE_PATH), null, null, null)
                        ?.use { if (it.moveToFirst()) rel = it.getString(0) }
                } catch (_: Exception) {}
            }
            if (openDocRelPath(rel ?: "Download/AnimeGet")) true else openDownloadsFallback()
        } else if (!path.isNullOrBlank()) {
            val target = File(path)
            // Keep non-existent directory path intact (fixes Counterexample #4)
            val dir = if (target.isFile) target.parentFile else target
            if (dir != null) {
                val canonical = runCatching { dir.canonicalPath }.getOrDefault(dir.absolutePath)
                @Suppress("DEPRECATION")
                val extRoot = Environment.getExternalStorageDirectory().canonicalPath
                val rel = when {
                    canonical.startsWith("$extRoot/") -> canonical.removePrefix("$extRoot/")
                    canonical == extRoot -> ""
                    canonical.startsWith("/sdcard/") -> canonical.removePrefix("/sdcard/")
                    canonical == "/sdcard" -> ""
                    canonical.startsWith("/storage/emulated/0/") -> canonical.removePrefix("/storage/emulated/0/")
                    else -> null
                }
                if (rel != null && openDocRelPath(rel)) return true
                if (dir.exists()) {
                    val folderIntent = Intent(Intent.ACTION_VIEW)
                        .setDataAndType(FileProvider.getUriForFile(this, "$packageName.fileprovider", dir), "resource/folder")
                        .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_GRANT_READ_URI_PERMISSION)
                    if (tryStartActivity(folderIntent)) return true
                }
            }
            openDownloadsFallback()
        } else {
            openDownloadsFallback()
        }
    } catch (_: Exception) { false }

    private fun openDownloadsFallback(): Boolean =
        tryStartActivity(Intent(DownloadManager.ACTION_VIEW_DOWNLOADS).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK))

    private fun remuxTsToMp4(inputPath: String, outputPath: String): Boolean {
        var extractor: MediaExtractor? = null
        var muxer: MediaMuxer? = null
        return try {
            extractor = MediaExtractor().apply { setDataSource(inputPath) }
            muxer = MediaMuxer(outputPath, MediaMuxer.OutputFormat.MUXER_OUTPUT_MPEG_4)
            val tracks = mutableMapOf<Int, Int>()
            val adtsSplitters = mutableMapOf<Int, AdtsFrameSplitter>()
            for (i in 0 until extractor.trackCount) {
                val fmt = extractor.getTrackFormat(i)
                val mime = fmt.getString(MediaFormat.KEY_MIME) ?: continue
                if (mime.startsWith("video/") || mime.startsWith("audio/")) {
                    if (mime == MediaFormat.MIMETYPE_AUDIO_AAC) {
                        if (fmt.containsKey(MediaFormat.KEY_IS_ADTS)) {
                            fmt.setInteger(MediaFormat.KEY_IS_ADTS, 0)
                        }
                        val sampleRate = if (fmt.containsKey(MediaFormat.KEY_SAMPLE_RATE)) {
                            fmt.getInteger(MediaFormat.KEY_SAMPLE_RATE)
                        } else {
                            48000
                        }
                        adtsSplitters[i] = AdtsFrameSplitter(sampleRate)
                    }
                    extractor.selectTrack(i)
                    tracks[i] = muxer.addTrack(fmt)
                }
            }
            if (tracks.isEmpty()) return false
            muxer.start()
            val buf = ByteBuffer.allocate(1024 * 1024)
            val info = MediaCodec.BufferInfo()
            while (true) {
                val sz = extractor.readSampleData(buf, 0)
                if (sz < 0) break
                val srcTrack = extractor.sampleTrackIndex
                tracks[srcTrack]?.let { t ->
                    val sampleTime = extractor.sampleTime
                    val sampleFlags = extractor.sampleFlags
                    val splitter = adtsSplitters[srcTrack]
                    if (splitter != null) {
                        val frames = splitter.split(buf.array(), 0, sz, sampleTime)
                        for (frame in frames) {
                            info.set(frame.offset, frame.length, frame.presentationTimeUs, sampleFlags)
                            muxer.writeSampleData(t, buf, info)
                        }
                    } else {
                        info.set(0, sz, sampleTime, sampleFlags)
                        muxer.writeSampleData(t, buf, info)
                    }
                }
                extractor.advance()
            }
            muxer.stop()
            true
        } catch (_: Exception) {
            false
        } finally {
            try { extractor?.release() } catch (_: Exception) {}
            try { muxer?.release() } catch (_: Exception) {}
        }
    }
}
