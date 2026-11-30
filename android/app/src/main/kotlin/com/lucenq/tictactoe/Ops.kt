package com.lucenq.tictactoe

import android.content.ContentProvider
import android.content.ContentUris
import android.content.ContentValues
import android.content.Context
import android.database.Cursor
import android.database.MatrixCursor
import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.graphics.Color
import android.graphics.Matrix
import android.graphics.pdf.PdfRenderer
import android.media.ExifInterface
import android.media.MediaDataSource
import android.media.MediaMetadataRetriever
import android.media.ThumbnailUtils
import android.net.Uri
import android.os.Handler
import android.os.HandlerThread
import android.os.ParcelFileDescriptor
import android.os.ProxyFileDescriptorCallback
import android.os.storage.StorageManager
import android.provider.DocumentsContract
import android.provider.MediaStore
import android.provider.OpenableColumns
import android.system.ErrnoException
import android.system.OsConstants
import android.webkit.MimeTypeMap
import java.io.ByteArrayOutputStream
import java.io.File
import java.io.InputStream
import java.util.concurrent.ConcurrentHashMap

/** Seekable, in-memory decrypting file descriptor (PdfRenderer, share targets). Nothing touches the disk. */
object ProxyFd {
    private val thread by lazy { HandlerThread("vault-fd").also { it.start() } }
    private val handler by lazy { Handler(thread.looper) }

    fun open(ctx: Context, blob: Crypto.Blob): ParcelFileDescriptor {
        val sm = ctx.getSystemService(Context.STORAGE_SERVICE) as StorageManager
        val cb = object : ProxyFileDescriptorCallback() {
            override fun onGetSize(): Long = blob.size
            override fun onRead(offset: Long, size: Int, data: ByteArray): Int {
                try {
                    var got = 0
                    while (got < size) {
                        val k = blob.readAt(offset + got, data, got, size - got)
                        if (k <= 0) break
                        got += k
                    }
                    return got
                } catch (e: Exception) {
                    throw ErrnoException("onRead", OsConstants.EIO)
                }
            }

            override fun onRelease() {
                blob.close()
            }
        }
        return sm.openProxyFileDescriptor(ParcelFileDescriptor.MODE_READ_ONLY, cb, handler)
    }
}

object Ops {
    // ---------------- import ----------------

    fun kindOf(mime: String, name: String): String = when {
        mime.startsWith("video/") -> "video"
        mime.startsWith("image/") -> "photo"
        else -> "file"
    }

    fun importAll(ctx: Context, uris: List<String>, known: List<String>): List<Map<String, Any?>> {
        val seen = HashSet(known)
        return uris.map { importOne(ctx, it, seen) }
    }

    private fun importOne(ctx: Context, s: String, seen: HashSet<String>): Map<String, Any?> {
        val uri = Uri.parse(s)
        val name = queryName(ctx, uri) ?: "file"
        fun fail(msg: String): Map<String, Any?> = mapOf("uri" to s, "name" to name, "ok" to false, "error" to msg)
        val cr = ctx.contentResolver
        var mime = cr.getType(uri) ?: guessMime(name)
        if (mime == "application/octet-stream") mime = guessMime(name)
        val kind = kindOf(mime, name)
        val id = Crypto.newId()
        val p = Vaults.profile
        val key = Vaults.key()
        try {
            val input = cr.openInputStream(uri) ?: return fail("Cannot open file")
            val meta = input.use { p.importStream(key, it, id) }
            if (meta.size <= 0L) {
                p.deleteBlob(id)
                return fail("File is empty")
            }
            if (meta.hash in seen) {
                p.deleteBlob(id)
                return mapOf("uri" to s, "name" to name, "ok" to false, "dup" to true)
            }
            val dur = if (kind == "video") try { videoDuration(ctx, uri) } catch (e: Exception) { 0L } else 0L
            seen.add(meta.hash)
            return mapOf(
                "uri" to s, "name" to name, "ok" to true, "id" to id, "mime" to mime,
                "type" to kind, "size" to meta.size, "hash" to meta.hash, "dur" to dur
            )
        } catch (e: Exception) {
            p.deleteBlob(id)
            return fail(e.message ?: "Import failed")
        }
    }

    fun queryName(ctx: Context, uri: Uri): String? {
        if (uri.scheme == "content") {
            try {
                ctx.contentResolver.query(uri, arrayOf(OpenableColumns.DISPLAY_NAME), null, null, null)?.use { c ->
                    if (c.moveToFirst()) {
                        val i = c.getColumnIndex(OpenableColumns.DISPLAY_NAME)
                        if (i >= 0) return c.getString(i)
                    }
                }
            } catch (e: Exception) {
            }
        }
        return uri.lastPathSegment
    }

    fun guessMime(name: String): String {
        val ext = name.substringAfterLast('.', "").lowercase()
        return MimeTypeMap.getSingleton().getMimeTypeFromExtension(ext) ?: "application/octet-stream"
    }

    private fun videoDuration(ctx: Context, uri: Uri): Long {
        val r = MediaMetadataRetriever()
        try {
            r.setDataSource(ctx, uri)
            return r.extractMetadata(MediaMetadataRetriever.METADATA_KEY_DURATION)?.toLongOrNull() ?: 0L
        } finally {
            r.release()
        }
    }

    // ---------------- images / thumbnails (decrypted in memory only) ----------------

    fun decodeSampled(open: () -> InputStream, maxSide: Int): Bitmap? {
        val bounds = BitmapFactory.Options().apply { inJustDecodeBounds = true }
        open().use { BitmapFactory.decodeStream(it, null, bounds) }
        if (bounds.outWidth <= 0 || bounds.outHeight <= 0) return null
        var sample = 1
        while (maxOf(bounds.outWidth, bounds.outHeight) / (sample * 2) >= maxSide) sample *= 2
        val opts = BitmapFactory.Options().apply { inSampleSize = sample }
        val bmp = open().use { BitmapFactory.decodeStream(it, null, opts) } ?: return null
        val orientation = try {
            open().use { ExifInterface(it).getAttributeInt(ExifInterface.TAG_ORIENTATION, ExifInterface.ORIENTATION_NORMAL) }
        } catch (e: Exception) {
            ExifInterface.ORIENTATION_NORMAL
        }
        val m = Matrix()
        when (orientation) {
            ExifInterface.ORIENTATION_FLIP_HORIZONTAL -> m.postScale(-1f, 1f)
            ExifInterface.ORIENTATION_ROTATE_180 -> m.postRotate(180f)
            ExifInterface.ORIENTATION_FLIP_VERTICAL -> m.postScale(1f, -1f)
            ExifInterface.ORIENTATION_TRANSPOSE -> { m.postRotate(90f); m.postScale(-1f, 1f) }
            ExifInterface.ORIENTATION_ROTATE_90 -> m.postRotate(90f)
            ExifInterface.ORIENTATION_TRANSVERSE -> { m.postRotate(270f); m.postScale(-1f, 1f) }
            ExifInterface.ORIENTATION_ROTATE_270 -> m.postRotate(270f)
        }
        return if (m.isIdentity) bmp else Bitmap.createBitmap(bmp, 0, 0, bmp.width, bmp.height, m, true)
    }

    private fun jpeg(b: Bitmap, q: Int): ByteArray {
        val o = ByteArrayOutputStream()
        b.compress(Bitmap.CompressFormat.JPEG, q, o)
        return o.toByteArray()
    }

    private class BlobSource(private val b: Crypto.Blob) : MediaDataSource() {
        override fun readAt(position: Long, buffer: ByteArray, offset: Int, size: Int): Int =
            try { b.readAt(position, buffer, offset, size) } catch (e: Exception) { -1 }
        override fun getSize(): Long = b.size
        override fun close() {}
    }

    /** Square JPEG thumbnail of a vault file, or null for types that have none. Never cached on disk. */
    fun thumb(id: String, mime: String, px: Int): ByteArray? {
        val blob = Vaults.profile.open(Vaults.key(), id)
        blob.use { b ->
            if (mime.startsWith("image/")) {
                val bmp = decodeSampled({ b.stream() }, px * 2) ?: return null
                val t = ThumbnailUtils.extractThumbnail(bmp, px, px)
                return jpeg(t, 80)
            }
            if (mime.startsWith("video/")) {
                val r = MediaMetadataRetriever()
                try {
                    r.setDataSource(BlobSource(b))
                    val frame = r.getFrameAtTime(1_000_000L, MediaMetadataRetriever.OPTION_CLOSEST_SYNC)
                        ?: r.getFrameAtTime(0L) ?: return null
                    return jpeg(ThumbnailUtils.extractThumbnail(frame, px, px), 80)
                } finally {
                    r.release()
                }
            }
            return null
        }
    }

    fun videoPoster(id: String, maxSide: Int): ByteArray? = Vaults.profile.open(Vaults.key(), id).use { b ->
        val r = MediaMetadataRetriever()
        try {
            r.setDataSource(BlobSource(b))
            val f = r.getFrameAtTime(0L) ?: return null
            jpeg(f, 85)
        } finally {
            r.release()
        }
    }

    /** Full-screen photo: decrypt, downsample, apply EXIF rotation. GIFs are returned raw so they animate. */
    fun photoBytes(id: String, mime: String, maxSide: Int): ByteArray? {
        Vaults.profile.open(Vaults.key(), id).use { b ->
            if (mime == "image/gif") return b.stream().readBytes()
            val bmp = decodeSampled({ b.stream() }, maxSide) ?: return null
            val o = ByteArrayOutputStream()
            val lossless = mime == "image/png" || mime == "image/webp"
            if (lossless) bmp.compress(Bitmap.CompressFormat.PNG, 100, o) else bmp.compress(Bitmap.CompressFormat.JPEG, 92, o)
            return o.toByteArray()
        }
    }

    fun hashBlob(id: String): String = Vaults.profile.open(Vaults.key(), id).use { it.hash() }

    // ---------------- restore to the public gallery ----------------

    fun restore(ctx: Context, id: String, name: String, mime: String, hash: String): Boolean {
        val isVideo = mime.startsWith("video/")
        val isImage = mime.startsWith("image/")
        val collection = when {
            isVideo -> MediaStore.Video.Media.getContentUri(MediaStore.VOLUME_EXTERNAL_PRIMARY)
            isImage -> MediaStore.Images.Media.getContentUri(MediaStore.VOLUME_EXTERNAL_PRIMARY)
            else -> MediaStore.Downloads.getContentUri(MediaStore.VOLUME_EXTERNAL_PRIMARY)
        }
        val path = when {
            isVideo -> "Movies/Restored"
            isImage -> "Pictures/Restored"
            else -> "Download/Restored"
        }
        val values = ContentValues().apply {
            put(MediaStore.MediaColumns.DISPLAY_NAME, name)
            put(MediaStore.MediaColumns.MIME_TYPE, mime)
            put(MediaStore.MediaColumns.RELATIVE_PATH, path)
            put(MediaStore.MediaColumns.IS_PENDING, 1)
        }
        val cr = ctx.contentResolver
        val uri = cr.insert(collection, values) ?: return false
        try {
            Vaults.profile.open(Vaults.key(), id).use { b ->
                cr.openOutputStream(uri)!!.use { out -> b.stream().copyTo(out) }
            }
            // verify what actually landed in the gallery before the caller removes the vault copy
            val written = cr.openInputStream(uri)!!.use { Crypto.sha256(it) }
            if (written != hash) {
                cr.delete(uri, null, null)
                return false
            }
            cr.update(uri, ContentValues().apply { put(MediaStore.MediaColumns.IS_PENDING, 0) }, null, null)
            return true
        } catch (e: Exception) {
            try { cr.delete(uri, null, null) } catch (_: Exception) {}
            return false
        }
    }

    // ---------------- deleting originals ----------------

    fun toMediaStoreUri(ctx: Context, uri: Uri): Uri? {
        if (uri.scheme != "content") return null
        val auth = uri.authority ?: return null
        val segs = uri.pathSegments
        if (auth == "media") {
            if (segs.firstOrNull() == "picker") {
                if (!uri.toString().contains("com.android.providers.media.photopicker")) return null
                val id = uri.lastPathSegment?.toLongOrNull() ?: return null
                val mime = ctx.contentResolver.getType(uri) ?: return null
                val base = if (mime.startsWith("video/")) MediaStore.Video.Media.EXTERNAL_CONTENT_URI
                else MediaStore.Images.Media.EXTERNAL_CONTENT_URI
                return ContentUris.withAppendedId(base, id)
            }
            return uri
        }
        if (auth == "com.android.providers.media.documents") {
            val parts = DocumentsContract.getDocumentId(uri).split(":")
            if (parts.size != 2) return null
            val id = parts[1].toLongOrNull() ?: return null
            return when (parts[0]) {
                "image" -> ContentUris.withAppendedId(MediaStore.Images.Media.EXTERNAL_CONTENT_URI, id)
                "video" -> ContentUris.withAppendedId(MediaStore.Video.Media.EXTERNAL_CONTENT_URI, id)
                else -> null
            }
        }
        return null
    }
}

/** PDF pages rendered natively from the decrypted-in-memory stream (PdfRenderer over a proxy file descriptor). */
object Pdf {
    private class H(val r: PdfRenderer, val fd: ParcelFileDescriptor)
    private val handles = ConcurrentHashMap<Int, H>()
    private var next = 1
    private val lock = Any()

    init {
        Vaults.onLock.add { closeAll() }
    }

    fun open(ctx: Context, id: String): Map<String, Any?> {
        val blob = Vaults.profile.open(Vaults.key(), id)
        val fd = ProxyFd.open(ctx, blob)
        try {
            val r = PdfRenderer(fd)
            synchronized(lock) {
                val h = next++
                handles[h] = H(r, fd)
                return mapOf("handle" to h, "pages" to r.pageCount)
            }
        } catch (e: Throwable) {
            fd.close()
            throw e
        }
    }

    fun size(handle: Int, index: Int): List<Double> {
        val h = handles[handle] ?: throw IllegalStateException("closed")
        synchronized(h) {
            h.r.openPage(index).use { return listOf(it.width.toDouble(), it.height.toDouble()) }
        }
    }

    fun page(handle: Int, index: Int, widthPx: Int): ByteArray {
        val h = handles[handle] ?: throw IllegalStateException("closed")
        synchronized(h) {
            h.r.openPage(index).use { p ->
                val w = minOf(maxOf(widthPx, 200), 1800)
                val hh = (w.toLong() * p.height / p.width).toInt().coerceIn(1, 4000)
                val bmp = Bitmap.createBitmap(w, hh, Bitmap.Config.ARGB_8888)
                bmp.eraseColor(Color.WHITE)
                p.render(bmp, null, null, PdfRenderer.Page.RENDER_MODE_FOR_DISPLAY)
                val o = ByteArrayOutputStream()
                bmp.compress(Bitmap.CompressFormat.JPEG, 90, o)
                bmp.recycle()
                return o.toByteArray()
            }
        }
    }

    fun close(handle: Int) {
        handles.remove(handle)?.let { h ->
            synchronized(h) {
                try { h.r.close() } catch (_: Exception) {}
                try { h.fd.close() } catch (_: Exception) {}
            }
        }
    }

    fun closeAll() {
        handles.keys.toList().forEach { close(it) }
    }
}

/**
 * Share out of the vault. Default: the in-app ContentProvider streams the file, decrypting in memory through a
 * seekable proxy file descriptor with correct name, size and MIME. Compatibility mode (setting) writes a short-lived
 * decrypted copy under noBackupFiles/share that is zero-overwritten and deleted when the share ends, on lock, after
 * ten minutes, and at app start.
 */
object Shares {
    class Entry(val id: String, val name: String, val mime: String, val size: Long, val temp: File?, val profile: String)

    private val map = ConcurrentHashMap<String, Entry>()
    private val ui = Handler(android.os.Looper.getMainLooper())
    private val expire = Runnable { clear() }

    init {
        Vaults.onLock.add { clear() }
    }

    private fun tempRoot(ctx: Context) = File(ctx.noBackupFilesDir, "share")

    fun sweep(ctx: Context) = Crypto.secureDelete(tempRoot(ctx))

    fun safeName(n: String) = n.replace(Regex("[\\\\/:*?\"<>|\\u0000]"), "_").ifBlank { "file" }

    fun prepare(ctx: Context, items: List<Map<String, Any?>>, compat: Boolean): List<Uri> {
        clear()
        val p = Vaults.profile
        val key = Vaults.key()
        val out = ArrayList<Uri>()
        for (m in items) {
            val id = m["id"] as String
            val name = safeName(m["name"] as String)
            val mime = m["mime"] as String
            val token = Crypto.newId()
            val size = p.open(key, id).use { it.size }
            var temp: File? = null
            if (compat) {
                temp = File(tempRoot(ctx), "$token/$name")
                temp.parentFile!!.mkdirs()
                p.open(key, id).use { b -> temp.outputStream().use { b.stream().copyTo(it) } }
            }
            map[token] = Entry(id, name, mime, size, temp, Vaults.name ?: "real")
            out.add(Uri.Builder().scheme("content").authority(authority(ctx)).appendPath(token).appendPath(name).build())
        }
        ui.removeCallbacks(expire)
        ui.postDelayed(expire, 10 * 60 * 1000L)
        return out
    }

    fun authority(ctx: Context) = "${ctx.packageName}.share"

    fun entry(uri: Uri): Entry? = uri.pathSegments.firstOrNull()?.let { map[it] }

    fun clear() {
        ui.removeCallbacks(expire)
        val l = map.values.toList()
        map.clear()
        l.forEach { e -> e.temp?.parentFile?.let { Crypto.secureDelete(it) } }
    }
}

class ShareProvider : ContentProvider() {
    override fun onCreate() = true

    override fun query(uri: Uri, projection: Array<out String>?, selection: String?, args: Array<out String>?, order: String?): Cursor? {
        val e = Shares.entry(uri) ?: return null
        val cols = projection ?: arrayOf(OpenableColumns.DISPLAY_NAME, OpenableColumns.SIZE)
        val c = MatrixCursor(cols)
        c.addRow(Array<Any?>(cols.size) { i ->
            when (cols[i]) {
                OpenableColumns.DISPLAY_NAME -> e.name
                OpenableColumns.SIZE -> e.size
                else -> null
            }
        })
        return c
    }

    override fun getType(uri: Uri): String? = Shares.entry(uri)?.mime

    override fun openFile(uri: Uri, mode: String): ParcelFileDescriptor {
        val e = Shares.entry(uri) ?: throw java.io.FileNotFoundException("expired")
        if (!mode.startsWith("r")) throw SecurityException("read only")
        e.temp?.let { return ParcelFileDescriptor.open(it, ParcelFileDescriptor.MODE_READ_ONLY) }
        if (!Vaults.isOpen || Vaults.name != e.profile) throw java.io.FileNotFoundException("vault locked")
        return ProxyFd.open(context!!, Vaults.profile.open(Vaults.key(), e.id))
    }

    override fun insert(uri: Uri, values: ContentValues?): Uri? = null
    override fun delete(uri: Uri, selection: String?, args: Array<out String>?) = 0
    override fun update(uri: Uri, values: ContentValues?, selection: String?, args: Array<out String>?) = 0
}
