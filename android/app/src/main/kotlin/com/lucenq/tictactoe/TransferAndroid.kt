package com.lucenq.tictactoe

import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.app.Service
import android.content.Context
import android.content.Intent
import android.content.pm.ServiceInfo
import android.net.Uri
import android.os.Build
import android.os.Handler
import android.os.IBinder
import android.os.Looper
import android.os.PowerManager
import android.os.StatFs
import android.provider.DocumentsContract
import android.system.ErrnoException
import android.system.OsConstants
import java.io.BufferedOutputStream
import java.io.File
import java.io.FileOutputStream
import java.io.IOException
import java.io.InputStream
import java.io.OutputStream

/** Part files in a folder chosen with the Storage Access Framework. A part is written under a temp name and renamed when complete. */
class SafSink(private val ctx: Context, private val tree: Uri) : PartSink {
    private val cr = ctx.contentResolver
    private val parent = DocumentsContract.buildDocumentUriUsingTree(tree, DocumentsContract.getTreeDocumentId(tree))
    private var id: ByteArray = ByteArray(16)

    override fun setBackup(id: ByteArray) { this.id = id }

    private fun fin(i: Int) = Tx.partName(id, i)
    private fun tmpName(i: Int) = fin(i) + ".part"

    private fun find(name: String): Pair<Uri, Long>? {
        val kids = DocumentsContract.buildChildDocumentsUriUsingTree(tree, DocumentsContract.getTreeDocumentId(tree))
        cr.query(
            kids, arrayOf(DocumentsContract.Document.COLUMN_DOCUMENT_ID, DocumentsContract.Document.COLUMN_DISPLAY_NAME, DocumentsContract.Document.COLUMN_SIZE),
            null, null, null,
        )?.use { c ->
            while (c.moveToNext()) {
                if (c.getString(1) == name) return Pair(DocumentsContract.buildDocumentUriUsingTree(tree, c.getString(0)), if (c.isNull(2)) -1L else c.getLong(2))
            }
        }
        return null
    }

    override fun exists(index: Int) = find(fin(index)) != null

    override fun size(index: Int): Long {
        val (uri, s) = find(fin(index)) ?: throw IOException("missing part")
        if (s >= 0) return s
        return cr.openFileDescriptor(uri, "r")!!.use { it.statSize }
    }

    override fun begin(index: Int): OutputStream {
        find(tmpName(index))?.let { DocumentsContract.deleteDocument(cr, it.first) }
        val uri = DocumentsContract.createDocument(cr, parent, "application/octet-stream", tmpName(index)) ?: throw IOException("cannot create file")
        val pfd = cr.openFileDescriptor(uri, "wt") ?: throw IOException("cannot open file")
        val fos = FileOutputStream(pfd.fileDescriptor)
        return object : BufferedOutputStream(fos, 1 shl 20) {
            override fun close() {
                try {
                    flush()
                    try { fos.fd.sync() } catch (_: Exception) {}
                } finally {
                    fos.close(); pfd.close()
                }
            }
        }
    }

    override fun commit(index: Int) {
        val (tmp, _) = find(tmpName(index)) ?: throw IOException("temp part vanished")
        find(fin(index))?.let { DocumentsContract.deleteDocument(cr, it.first) }
        DocumentsContract.renameDocument(cr, tmp, fin(index)) ?: throw IOException("cannot finalize part")
    }

    override fun abort(index: Int) {
        find(tmpName(index))?.let { try { DocumentsContract.deleteDocument(cr, it.first) } catch (_: Exception) {} }
    }

    override fun openExisting(index: Int): InputStream {
        val (uri, _) = find(fin(index)) ?: throw TransferException("MISSING")
        return cr.openInputStream(uri) ?: throw IOException("cannot open part")
    }
}

object SafFiles {
    class Entry(val uri: String, val name: String)

    fun listTree(ctx: Context, tree: Uri): List<Entry> {
        val out = ArrayList<Entry>()
        val kids = DocumentsContract.buildChildDocumentsUriUsingTree(tree, DocumentsContract.getTreeDocumentId(tree))
        ctx.contentResolver.query(
            kids, arrayOf(DocumentsContract.Document.COLUMN_DOCUMENT_ID, DocumentsContract.Document.COLUMN_DISPLAY_NAME), null, null, null,
        )?.use { c ->
            while (c.moveToNext()) {
                val n = c.getString(1) ?: continue
                if (n.endsWith(".vault", ignoreCase = true)) out.add(Entry(DocumentsContract.buildDocumentUriUsingTree(tree, c.getString(0)).toString(), n))
            }
        }
        return out
    }

    fun name(ctx: Context, uri: Uri): String = Ops.queryName(ctx, uri) ?: "file"

    /** Inspects candidate files: new multi-part parts are grouped by backup id; old single-file backups are listed separately. */
    fun scan(ctx: Context, files: List<Entry>): Map<String, Any?> {
        val infos = ArrayList<Pair<String, Tx.Info?>>()
        val uriByName = HashMap<String, String>()
        val legacy = ArrayList<Map<String, String>>()
        for (f in files) {
            uriByName[f.name] = f.uri
            try {
                ctx.contentResolver.openInputStream(Uri.parse(f.uri))!!.use { s ->
                    val head = ByteArray(Tx.HEADER)
                    var r = 0
                    while (r < 4) { val k = s.read(head, r, 4 - r); if (k < 0) break; r += k }
                    if (r == 4 && head[0] == 'T'.code.toByte() && head[1] == 'V'.code.toByte() && head[2] == 'B'.code.toByte() && head[3] == '1'.code.toByte()) {
                        legacy.add(mapOf("uri" to f.uri, "name" to f.name))
                        return@use
                    }
                    ctx.contentResolver.openInputStream(Uri.parse(f.uri))!!.use { s2 ->
                        infos.add(Pair(f.name, try { Tx.readHeader(s2) } catch (e: Exception) { null }))
                    }
                }
            } catch (e: Exception) {
                infos.add(Pair(f.name, null))
            }
        }
        val rep = Scan.report(infos)
        val parts = (0 until rep.total).map { rep.found[it]?.let { n -> uriByName[n] } ?: "" }
        return mapOf(
            "legacy" to legacy,
            "found" to (rep.id != null),
            "id" to (rep.id?.let { Crypto.toHex(it) } ?: ""),
            "total" to rep.total,
            "parts" to parts,
            "missing" to rep.missing.map { it + 1 },
            "foreign" to rep.foreign,
            "duplicates" to rep.duplicates,
            "unreadable" to rep.unreadable,
        )
    }
}

/** One running export / import at a time. Runs on its own thread inside a foreground service. */
object TransferJob {
    class Status {
        @Volatile var phase = "idle" // idle | export | verify | import | done | error | cancelled | paused
        @Volatile var bytes = 0L
        @Volatile var total = 0L
        @Volatile var part = 0
        @Volatile var parts = 0
        @Volatile var file = ""
        @Volatile var code = ""
        @Volatile var kind = ""
        @Volatile var startedAt = 0L
        @Volatile var phaseStartedAt = 0L
        @Volatile var verified = false
        @Volatile var result: Map<String, Any?> = emptyMap()
    }

    val status = Status()
    @Volatile private var cancelFlag = false
    private var thread: Thread? = null

    init {
        Vaults.onLock.add { cancel() }
    }

    fun running() = thread?.isAlive == true
    fun cancel() { cancelFlag = true }

    private fun dir(ctx: Context) = File(ctx.noBackupFilesDir, "xfer").also { it.mkdirs() }
    private fun exportJournal(ctx: Context) = ExportJournal(File(dir(ctx), "export-${Vaults.name}.j"), KeystoreWrapper)

    fun exportInfo(ctx: Context): Map<String, Any?> {
        val j = exportJournal(ctx)
        if (!j.load()) return mapOf("resumable" to false)
        return mapOf("resumable" to true, "done" to j.hashes.size, "total" to j.parts, "id" to Crypto.toHex(j.id).substring(0, 12))
    }

    fun discardExportJournal(ctx: Context) = exportJournal(ctx).delete()

    private fun begin(ctx: Context, kind: String, body: () -> Unit) {
        if (running()) throw IllegalStateException("A transfer is already running")
        cancelFlag = false
        status.apply { phase = kind; this.kind = kind; bytes = 0; total = 0; part = 0; parts = 0; file = ""; code = ""; verified = false; result = emptyMap(); startedAt = System.currentTimeMillis(); phaseStartedAt = startedAt }
        ctx.startForegroundService(Intent(ctx, TransferService::class.java))
        thread = Thread {
            val pm = ctx.getSystemService(Context.POWER_SERVICE) as PowerManager
            val wl = pm.newWakeLock(PowerManager.PARTIAL_WAKE_LOCK, "tictactoe:transfer")
            wl.acquire(12 * 60 * 60 * 1000L)
            try {
                body()
            } catch (e: TransferException) {
                fail(if (e.code == "CANCELLED") "cancelled" else "error", e.code)
            } catch (e: IOException) {
                val full = e.message?.contains("space", true) == true || (e.cause as? ErrnoException)?.errno == OsConstants.ENOSPC
                fail("paused", if (full) "DEST_FULL" else "WRITE")
            } catch (e: Throwable) {
                fail("error", "IO")
            } finally {
                if (wl.isHeld) wl.release()
            }
        }.also { it.name = "vault-transfer"; it.start() }
    }

    private fun fail(phase: String, code: String) {
        status.code = code
        status.phase = phase
    }

    private fun progress(p: Progress) {
        status.bytes = p.bytes; status.total = p.total; status.part = p.part; status.parts = p.parts; status.file = p.file
    }

    fun startExport(ctx: Context, tree: Uri, pass: String, folders: List<Map<String, Any?>>, items: List<Map<String, Any?>>, resume: Boolean) {
        val profile = Vaults.profile
        val master = Vaults.key().copyOf()
        val manifest = Manifest(
            folders.map { MFolder(it["id"] as String, it["name"] as String, (it["created"] as Number).toLong()) },
            items.map {
                MItem(
                    it["id"] as String, it["folder"] as String, it["name"] as String, it["mime"] as String, (it["size"] as Number).toLong(),
                    (it["added"] as Number).toLong(), (it["dur"] as Number).toLong(), it["video"] == true, (it["hash"] as String),
                )
            },
        )
        val appCtx = ctx.applicationContext
        begin(appCtx, "export") {
            try {
                val sink = SafSink(appCtx, tree)
                val source = ItemSource { item, from ->
                    val blob = profile.open(master, item.id)
                    val s = blob.stream(from)
                    object : InputStream() {
                        override fun read(): Int = throw UnsupportedOperationException()
                        override fun read(b: ByteArray, off: Int, len: Int) = s.read(b, off, len)
                        override fun close() { blob.close() }
                    }
                }
                val journal = exportJournal(appCtx)
                val res = Exporter(manifest, source, sink, pass, journal).run(resume, ::progress) { cancelFlag }
                // automatic verify pass over every part written to the destination
                status.phase = "verify"; status.phaseStartedAt = System.currentTimeMillis(); status.bytes = 0
                val reader = BackupReader({ i -> sink.openExisting(i) }, pass)
                try { reader.verifyAll(::progress) { cancelFlag } } finally { reader.close() }
                status.verified = true
                journal.delete()
                status.result = mapOf("parts" to res.parts, "bytes" to res.bytes, "id" to Crypto.toHex(res.id).substring(0, 12))
                status.phase = "done"
            } finally {
                Crypto.wipe(master)
            }
        }
    }

    /** Reads and verifies the manifest of a backup (wrong passphrase / damaged parts raise a TransferException). */
    fun open(ctx: Context, parts: List<String>, pass: String): Map<String, Any?> {
        val reader = BackupReader({ i -> ctx.contentResolver.openInputStream(Uri.parse(parts[i])) ?: throw TransferException("MISSING") }, pass)
        try {
            val (m, l) = reader.manifest()
            val avail = StatFs(Vaults.profile.dir.apply { mkdirs() }.path).availableBytes
            return mapOf(
                "folders" to m.folders.map { mapOf("id" to it.id, "name" to it.name, "created" to it.created) },
                "items" to m.items.map {
                    mapOf("id" to it.id, "folder" to it.folderId, "name" to it.name, "mime" to it.mime, "size" to it.size,
                        "added" to it.added, "dur" to it.dur, "video" to it.video, "hash" to it.hash)
                },
                "total" to l.total, "available" to avail, "parts" to reader.total,
            )
        } finally {
            reader.close()
        }
    }

    fun startImport(ctx: Context, parts: List<String>, pass: String, selected: Set<String>) {
        val profile = Vaults.profile
        val master = Vaults.key().copyOf()
        val appCtx = ctx.applicationContext
        begin(appCtx, "verify") {
            try {
                val src = PartSource { i -> appCtx.contentResolver.openInputStream(Uri.parse(parts[i])) ?: throw TransferException("MISSING") }
                // 1) verify everything first: nothing is written to the vault unless the whole backup is intact
                val v = BackupReader(src, pass)
                val manifest: Manifest
                try {
                    manifest = v.verifyAll(::progress) { cancelFlag }
                } finally { v.close() }
                // 2) free space
                val need = manifest.items.filter { it.id in selected }.sumOf { it.size }
                val avail = StatFs(profile.dir.apply { mkdirs() }.path).availableBytes
                if (avail < need + need / 32 + 64L * 1024 * 1024) throw TransferException("SPACE")
                // 3) restore, re-encrypted with this device's vault key
                status.phase = "import"; status.phaseStartedAt = System.currentTimeMillis(); status.bytes = 0
                val r = BackupReader(src, pass)
                try {
                    val (m, l) = r.manifest()
                    val jf = File(profile.dir, "xfer/import-${Crypto.toHex(r.first.id)}.j")
                    val journal = ImportJournal(jf, master)
                    val sink = ItemSink { item, s ->
                        val id = Crypto.newId()
                        val meta = profile.importStream(master, s, id, item.hash.takeIf { h -> h.length == 64 })
                        ImportedItem(id, meta.size, meta.hash)
                    }
                    val got = Importer(r, m, l, sink, journal) { profile.blob(it.vaultId).exists() }.run(selected, ::progress) { cancelFlag }
                    status.result = mapOf("items" to got.map { (k, v2) -> mapOf("mid" to k, "id" to v2.vaultId, "size" to v2.size, "hash" to v2.hash) },
                        "backup" to Crypto.toHex(r.first.id))
                } finally { r.close() }
                status.phase = "done"
            } finally {
                Crypto.wipe(master)
            }
        }
    }

    /** Vault file ids that a finished-but-not-yet-indexed import owns; the orphan sweep must keep them. */
    fun protectedIds(): Set<String> {
        if (!Vaults.isOpen) return emptySet()
        val out = HashSet<String>()
        File(Vaults.profile.dir, "xfer").listFiles()?.filter { it.name.startsWith("import-") }?.forEach {
            val j = ImportJournal(it, Vaults.key())
            j.load()
            j.done.values.forEach { d -> out.add(d.vaultId) }
        }
        return out
    }

    fun finishImport() {
        File(Vaults.profile.dir, "xfer").listFiles()?.filter { it.name.startsWith("import-") }?.forEach { it.delete() }
    }
}

class TransferService : Service() {
    private val ui = Handler(Looper.getMainLooper())
    private val tick = object : Runnable {
        override fun run() {
            val s = TransferJob.status
            val nm = getSystemService(NotificationManager::class.java)
            nm.notify(ID, build(s))
            if (s.phase in setOf("done", "error", "cancelled", "paused", "idle")) {
                stopForeground(STOP_FOREGROUND_DETACH)
                nm.cancel(ID)
                stopSelf()
            } else ui.postDelayed(this, 1000)
        }
    }

    override fun onBind(i: Intent?): IBinder? = null

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        if (intent?.action == "cancel") TransferJob.cancel()
        val nm = getSystemService(NotificationManager::class.java)
        nm.createNotificationChannel(NotificationChannel(CH, "Vault transfer", NotificationManager.IMPORTANCE_LOW))
        val n = build(TransferJob.status)
        if (Build.VERSION.SDK_INT >= 29) startForeground(ID, n, ServiceInfo.FOREGROUND_SERVICE_TYPE_DATA_SYNC) else startForeground(ID, n)
        ui.removeCallbacks(tick)
        ui.post(tick)
        return START_NOT_STICKY
    }

    private fun build(s: TransferJob.Status): Notification {
        val pct = if (s.total > 0) (s.bytes * 100 / s.total).toInt() else 0
        val title = when (s.phase) { "verify" -> "Verifying"; "import" -> "Importing vault"; else -> "Exporting vault" }
        val cancel = PendingIntent.getService(this, 1, Intent(this, TransferService::class.java).setAction("cancel"), PendingIntent.FLAG_IMMUTABLE)
        val open = PendingIntent.getActivity(this, 0, Intent(this, MainActivity::class.java), PendingIntent.FLAG_IMMUTABLE)
        return Notification.Builder(this, CH)
            .setSmallIcon(applicationInfo.icon)
            .setContentTitle(title)
            .setContentText("$pct%")
            .setProgress(100, pct, s.total <= 0)
            .setOngoing(true)
            .setOnlyAlertOnce(true)
            .setContentIntent(open)
            .addAction(Notification.Action.Builder(null, "Cancel", cancel).build())
            .build()
    }

    override fun onDestroy() {
        ui.removeCallbacks(tick)
        super.onDestroy()
    }

    companion object {
        const val CH = "transfer"
        const val ID = 4711
    }
}
