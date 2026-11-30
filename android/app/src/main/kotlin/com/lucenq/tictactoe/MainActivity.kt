package com.lucenq.tictactoe

import android.app.Activity
import android.content.ClipData
import android.content.Context
import android.content.Intent
import android.hardware.Sensor
import android.hardware.SensorEvent
import android.hardware.SensorEventListener
import android.hardware.SensorManager
import android.net.Uri
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.os.ext.SdkExtensions
import android.provider.MediaStore
import android.view.WindowManager
import androidx.core.content.FileProvider
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.util.concurrent.Executors

class MainActivity : FlutterActivity() {
    private lateinit var channel: MethodChannel
    private val pool = Executors.newFixedThreadPool(3)
    private val ui = Handler(Looper.getMainLooper())

    private var pendingShared: List<String> = emptyList()
    private val pending = HashMap<Int, MethodChannel.Result>()
    private var captureFile: File? = null
    private var deleteCount = 0
    private var deleteSkipped = 0
    private var panicOn = false
    private var panicActive = false
    private val detector = PanicDetector()

    companion object {
        const val RC_PICK = 9101
        const val RC_CAPTURE = 9102
        const val RC_VIDEO = 9103
        const val RC_DELETE = 9104
        const val RC_SAF_OUT = 9105
        const val RC_SAF_IN = 9106
    }

    override fun onCreate(savedInstanceState: android.os.Bundle?) {
        Vaults.init(applicationContext)
        // never leave decrypted copies or camera temp files behind from a previous run
        Shares.sweep(applicationContext)
        File(cacheDir, "cap").deleteRecursively()
        File(cacheDir, "share").deleteRecursively()
        // nothing about the vault may be captured (screenshots, recents); the game looks identical
        window.addFlags(WindowManager.LayoutParams.FLAG_SECURE)
        super.onCreate(savedInstanceState)
        if (savedInstanceState == null) handleIntent(intent, false)
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        setIntent(intent)
        handleIntent(intent, true)
    }

    override fun onPause() {
        VideoViewFactory.pauseAll()
        super.onPause()
    }

    override fun onDestroy() {
        stopPanic()
        super.onDestroy()
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        flutterEngine.platformViewsController.registry.registerViewFactory("ttt/video", VideoViewFactory())
        channel = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "com.lucenq.tictactoe/native")
        channel.setMethodCallHandler { call, result -> handle(call, result) }
        Vaults.onLock.add { ui.post { stopPanic() } }
    }

    // ---------------- panic lock (shake / face down) ----------------

    private val sensorListener = object : SensorEventListener {
        override fun onSensorChanged(e: SensorEvent) {
            if (!Vaults.isOpen) return
            if (detector.feed(e.timestamp / 1_000_000L, e.values[0], e.values[1], e.values[2])) {
                Vaults.lock()
                ui.post { channel.invokeMethod("panic", null) }
            }
        }

        override fun onAccuracyChanged(s: Sensor?, a: Int) {}
    }

    private fun startPanic() {
        if (panicActive) return
        val sm = getSystemService(Context.SENSOR_SERVICE) as SensorManager
        val s = sm.getDefaultSensor(Sensor.TYPE_ACCELEROMETER) ?: return
        sm.registerListener(sensorListener, s, SensorManager.SENSOR_DELAY_GAME)
        panicActive = true
    }

    private fun stopPanic() {
        if (!panicActive) return
        (getSystemService(Context.SENSOR_SERVICE) as SensorManager).unregisterListener(sensorListener)
        panicActive = false
    }

    // ---------------- incoming share intents ----------------

    private fun handleIntent(i: Intent?, notify: Boolean) {
        if (i == null) return
        if (i.action != Intent.ACTION_SEND && i.action != Intent.ACTION_SEND_MULTIPLE) return
        val list = LinkedHashSet<String>()
        try {
            if (i.action == Intent.ACTION_SEND) {
                val u: Uri? = if (Build.VERSION.SDK_INT >= 33) i.getParcelableExtra(Intent.EXTRA_STREAM, Uri::class.java)
                else @Suppress("DEPRECATION") i.getParcelableExtra(Intent.EXTRA_STREAM)
                if (u != null) list.add(u.toString())
            } else {
                val us: ArrayList<Uri>? = if (Build.VERSION.SDK_INT >= 33) i.getParcelableArrayListExtra(Intent.EXTRA_STREAM, Uri::class.java)
                else @Suppress("DEPRECATION") i.getParcelableArrayListExtra(Intent.EXTRA_STREAM)
                us?.forEach { list.add(it.toString()) }
            }
            val cd = i.clipData
            if (cd != null) for (k in 0 until cd.itemCount) cd.getItemAt(k).uri?.let { list.add(it.toString()) }
        } catch (e: Exception) {
        }
        if (list.isEmpty()) return
        pendingShared = list.toList()
        i.action = null
        if (notify) channel.invokeMethod("shared", null)
    }

    // ---------------- channel ----------------

    private fun bg(result: MethodChannel.Result, block: () -> Any?) {
        pool.execute {
            try {
                val r = block()
                ui.post { result.success(r) }
            } catch (e: Throwable) {
                val code = if (e is TransferException) e.code else if (e is TamperException) "TAMPER" else "ERR"
                ui.post { result.error(code, e.message ?: e.javaClass.simpleName, null) }
            }
        }
    }

    private fun progress(op: String, done: Int, total: Int) {
        ui.post { channel.invokeMethod("progress", mapOf("op" to op, "done" to done, "total" to total)) }
    }

    @Suppress("UNCHECKED_CAST")
    private fun handle(call: MethodCall, result: MethodChannel.Result) {
        val ctx = applicationContext
        when (call.method) {
            "storageFree" -> result.success(android.os.StatFs(filesDir.path).availableBytes)
            "appVersion" -> result.success(try { packageManager.getPackageInfo(packageName, 0).versionName } catch (e: Exception) { null })
            "hasPin" -> result.success(Vaults.hasPin())
            "setPin" -> bg(result) {
                try { mapOf("ok" to true, "profile" to Vaults.setPin(call.argument<String>("pin")!!)) }
                catch (e: IllegalArgumentException) { mapOf("ok" to false, "error" to (e.message ?: "")) }
            }
            "verifyPin" -> bg(result) { Vaults.verify(call.argument<String>("pin")!!, call.argument<Boolean>("dev") ?: false) }
            "lock" -> { Vaults.lock(); result.success(true) }
            "hasDecoy" -> result.success(Vaults.hasDecoy())
            "setDecoyPin" -> bg(result) {
                try { Vaults.setDecoyPin(call.argument<String>("pin")!!); mapOf("ok" to true) }
                catch (e: IllegalArgumentException) { mapOf("ok" to false, "error" to (e.message ?: "")) }
            }
            "removeDecoy" -> bg(result) { Vaults.removeDecoy(); true }
            "intruderLog" -> bg(result) {
                val (n, t) = Vaults.guard.log()
                mapOf("count" to n, "times" to t)
            }
            "clearIntruderLog" -> bg(result) { Vaults.guard.clearLog(); true }
            "getSettings" -> bg(result) { Vaults.readSettings() }
            "saveSettings" -> bg(result) { Vaults.writeSettings(call.argument<String>("json")!!); true }
            "loadIndex" -> bg(result) { Vaults.profile.readIndex(Vaults.key()) }
            "saveIndex" -> bg(result) { Vaults.profile.writeIndex(Vaults.key(), call.argument<String>("json")!!); true }
            "cleanupOrphans" -> bg(result) { Vaults.profile.sweep(call.argument<List<String>>("ids")!!.toSet() + TransferJob.protectedIds()); true }
            "deleteBlobs" -> bg(result) { call.argument<List<String>>("ids")!!.forEach { Vaults.profile.deleteBlob(it) }; true }
            "wipeAll" -> bg(result) { Vaults.profile.wipeFiles(); true }
            "getThumb" -> bg(result) {
                Ops.thumb(call.argument<String>("id")!!, call.argument<String>("mime") ?: "", call.argument<Int>("px") ?: 256)
            }
            "getPoster" -> bg(result) { Ops.videoPoster(call.argument<String>("id")!!, 1280) }
            "getPhoto" -> bg(result) {
                Ops.photoBytes(call.argument<String>("id")!!, call.argument<String>("mime") ?: "image/jpeg", call.argument<Int>("maxSide") ?: 2048)
            }
            "hashBlob" -> bg(result) { Ops.hashBlob(call.argument<String>("id")!!) }
            "importUris" -> bg(result) { Ops.importAll(ctx, call.argument<List<String>>("uris")!!, call.argument<List<String>>("known")!!) }
            "pick" -> startPick(call.argument<String>("kind") ?: "image", result)
            "capture" -> startCapture(call.argument<String>("kind") ?: "image", result)
            "purgeCapture" -> { File(cacheDir, "cap").deleteRecursively(); result.success(true) }
            "deleteOriginals" -> deleteOriginals(call.argument<List<String>>("uris")!!, result)
            "restore" -> {
                val items = call.argument<List<Map<String, Any?>>>("items")!!
                bg(result) {
                    items.filter { m ->
                        Ops.restore(ctx, m["id"] as String, m["name"] as String, m["mime"] as String, m["hash"] as String)
                    }.map { it["id"] as String }
                }
            }
            "pdfOpen" -> bg(result) { Pdf.open(ctx, call.argument<String>("id")!!) }
            "pdfSize" -> bg(result) { Pdf.size(call.argument<Int>("handle")!!, call.argument<Int>("index")!!) }
            "pdfPage" -> bg(result) { Pdf.page(call.argument<Int>("handle")!!, call.argument<Int>("index")!!, call.argument<Int>("width")!!) }
            "pdfClose" -> { Pdf.close(call.argument<Int>("handle")!!); result.success(true) }
            "share" -> shareItems(call.argument<List<Map<String, Any?>>>("items")!!, call.argument<Boolean>("compat") ?: false, result)
            "endShare" -> { Shares.clear(); result.success(true) }
            "setSecure" -> result.success(true) // FLAG_SECURE is always on
            "takeShared" -> result.success(pendingShared)
            "clearShared" -> { pendingShared = emptyList(); result.success(true) }
            "setPanic" -> {
                panicOn = call.argument<Boolean>("on") == true
                if (panicOn) startPanic() else stopPanic()
                result.success(true)
            }
            // ---- legacy (v1) migration, driven by Dart so the index stays in one place ----
            "legacyIndex" -> bg(result) { Vaults.legacyIndex() }
            "migrateBlob" -> bg(result) { Vaults.migrateBlob(call.argument<String>("id")!!, call.argument<String>("hash")) }
            "finishMigration" -> bg(result) { Vaults.finishMigration(); true }
            // ---- vault export / import (multi-part, foreground service) ----
            "transferPickTree" -> startSaf("tree", result)
            "transferPickFiles" -> startSaf("files", result)
            "transferScan" -> {
                val tree = call.argument<String>("tree")
                val files = call.argument<List<String>>("files")
                bg(result) {
                    val list = if (tree != null) SafFiles.listTree(ctx, Uri.parse(tree))
                    else (files ?: emptyList()).map { SafFiles.Entry(it, SafFiles.name(ctx, Uri.parse(it))) }
                    SafFiles.scan(ctx, list)
                }
            }
            "transferOpen" -> bg(result) { TransferJob.open(ctx, call.argument<List<String>>("parts")!!, call.argument<String>("pass")!!) }
            "exportInfo" -> bg(result) { TransferJob.exportInfo(ctx) }
            "exportDiscard" -> bg(result) { TransferJob.discardExportJournal(ctx); true }
            "exportStart" -> {
                requestNotificationPermission()
                val tree = Uri.parse(call.argument<String>("tree")!!)
                val pass = call.argument<String>("pass")!!
                val folders = call.argument<List<Map<String, Any?>>>("folders")!!
                val items = call.argument<List<Map<String, Any?>>>("items")!!
                val resume = call.argument<Boolean>("resume") == true
                try {
                    TransferJob.startExport(ctx, tree, pass, folders, items, resume)
                    result.success(true)
                } catch (e: Exception) {
                    result.error("BUSY", e.message, null)
                }
            }
            "importStart" -> {
                requestNotificationPermission()
                try {
                    TransferJob.startImport(ctx, call.argument<List<String>>("parts")!!, call.argument<String>("pass")!!, call.argument<List<String>>("ids")!!.toSet())
                    result.success(true)
                } catch (e: Exception) {
                    result.error("BUSY", e.message, null)
                }
            }
            "transferStatus" -> {
                val s = TransferJob.status
                val now = System.currentTimeMillis()
                val el = (now - s.phaseStartedAt).coerceAtLeast(1)
                val eta = if (s.bytes > 0 && s.total > s.bytes) ((s.total - s.bytes) * el / s.bytes / 1000) else 0L
                result.success(mapOf(
                    "phase" to s.phase, "bytes" to s.bytes, "total" to s.total, "part" to s.part + 1, "parts" to s.parts,
                    "file" to s.file, "code" to s.code, "etaSec" to eta, "verified" to s.verified, "kind" to s.kind,
                    "elapsedSec" to (now - s.startedAt) / 1000, "result" to s.result,
                ))
            }
            "transferCancel" -> { TransferJob.cancel(); result.success(true) }
            "transferFinish" -> bg(result) { TransferJob.finishImport(); TransferJob.status.phase = "idle"; true }
            "transferReset" -> { if (!TransferJob.running()) TransferJob.status.phase = "idle"; result.success(true) }
            // old single-file backups (the previous feature) still import
            "backupImport" -> {
                val uri = Uri.parse(call.argument<String>("uri")!!)
                val pass = call.argument<String>("pass")!!
                bg(result) {
                    val r = contentResolver.openInputStream(uri)!!.buffered(1 shl 16).use { inp ->
                        Backup.read(inp, pass, Vaults.profile, Vaults.key()) { d -> progress("backup", d, 0) }
                    }
                    mapOf("index" to r.indexJson, "hashes" to r.hashes, "skipped" to r.skipped)
                }
            }
            else -> result.notImplemented()
        }
    }

    // ---------------- pickers ----------------

    private fun photoPickerAvailable(): Boolean =
        Build.VERSION.SDK_INT >= 33 ||
            (Build.VERSION.SDK_INT >= 30 && SdkExtensions.getExtensionVersion(Build.VERSION_CODES.R) >= 2)

    private fun pickMax(): Int = try { minOf(100, MediaStore.getPickImagesMaxLimit()) } catch (t: Throwable) { 50 }

    @Suppress("DEPRECATION")
    private fun startPick(kind: String, result: MethodChannel.Result) {
        if (pending.containsKey(RC_PICK)) {
            result.error("BUSY", "Another picker is open", null)
            return
        }
        pending[RC_PICK] = result
        try {
            val intent = if (kind == "files") {
                Intent(Intent.ACTION_OPEN_DOCUMENT).apply {
                    addCategory(Intent.CATEGORY_OPENABLE)
                    type = "*/*"
                    putExtra(Intent.EXTRA_ALLOW_MULTIPLE, true)
                }
            } else if (photoPickerAvailable()) {
                Intent(MediaStore.ACTION_PICK_IMAGES).apply {
                    type = if (kind == "video") "video/*" else "image/*"
                    putExtra(MediaStore.EXTRA_PICK_IMAGES_MAX, pickMax())
                }
            } else {
                Intent(Intent.ACTION_OPEN_DOCUMENT).apply {
                    addCategory(Intent.CATEGORY_OPENABLE)
                    type = if (kind == "video") "video/*" else "image/*"
                    putExtra(Intent.EXTRA_ALLOW_MULTIPLE, true)
                }
            }
            startActivityForResult(intent, RC_PICK)
        } catch (e: Exception) {
            pending.remove(RC_PICK)?.error("PICK", e.message, null)
        }
    }

    @Suppress("DEPRECATION")
    private fun startSaf(mode: String, result: MethodChannel.Result) {
        val rc = if (mode == "tree") RC_SAF_OUT else RC_SAF_IN
        if (pending.containsKey(rc)) {
            result.error("BUSY", "Another picker is open", null)
            return
        }
        pending[rc] = result
        try {
            val intent = if (mode == "tree") {
                Intent(Intent.ACTION_OPEN_DOCUMENT_TREE).addFlags(
                    Intent.FLAG_GRANT_READ_URI_PERMISSION or Intent.FLAG_GRANT_WRITE_URI_PERMISSION or Intent.FLAG_GRANT_PERSISTABLE_URI_PERMISSION,
                )
            } else {
                Intent(Intent.ACTION_OPEN_DOCUMENT).apply {
                    addCategory(Intent.CATEGORY_OPENABLE)
                    type = "*/*"
                    putExtra(Intent.EXTRA_ALLOW_MULTIPLE, true)
                }
            }
            startActivityForResult(intent, rc)
        } catch (e: Exception) {
            pending.remove(rc)?.error("SAF", e.message, null)
        }
    }

    private fun requestNotificationPermission() {
        if (Build.VERSION.SDK_INT >= 33 && checkSelfPermission(android.Manifest.permission.POST_NOTIFICATIONS) != android.content.pm.PackageManager.PERMISSION_GRANTED) {
            requestPermissions(arrayOf(android.Manifest.permission.POST_NOTIFICATIONS), 9201)
        }
    }

    @Suppress("DEPRECATION")
    private fun startCapture(kind: String, result: MethodChannel.Result) {
        val video = kind == "video"
        val rc = if (video) RC_VIDEO else RC_CAPTURE
        if (pending.containsKey(rc)) {
            result.error("BUSY", "Camera already open", null)
            return
        }
        try {
            val dir = File(cacheDir, "cap").apply { mkdirs() }
            val f = File(dir, "cap_${System.currentTimeMillis()}." + if (video) "mp4" else "jpg")
            captureFile = f
            val uri = FileProvider.getUriForFile(this, "$packageName.fileprovider", f)
            val intent = Intent(if (video) MediaStore.ACTION_VIDEO_CAPTURE else MediaStore.ACTION_IMAGE_CAPTURE).apply {
                putExtra(MediaStore.EXTRA_OUTPUT, uri)
                clipData = ClipData.newRawUri("", uri)
                addFlags(Intent.FLAG_GRANT_WRITE_URI_PERMISSION or Intent.FLAG_GRANT_READ_URI_PERMISSION)
            }
            pending[rc] = result
            startActivityForResult(intent, rc)
        } catch (e: Exception) {
            pending.remove(rc)
            result.error("CAMERA", e.message ?: "No camera app available", null)
        }
    }

    @Suppress("DEPRECATION")
    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        when (requestCode) {
            RC_PICK -> {
                val r = pending.remove(RC_PICK) ?: return
                val out = ArrayList<String>()
                if (resultCode == Activity.RESULT_OK && data != null) {
                    val cd = data.clipData
                    if (cd != null) {
                        for (i in 0 until cd.itemCount) cd.getItemAt(i).uri?.let { out.add(it.toString()) }
                    } else {
                        data.data?.let { out.add(it.toString()) }
                    }
                }
                r.success(out)
            }
            RC_SAF_OUT -> {
                val r = pending.remove(requestCode) ?: return
                val u = if (resultCode == Activity.RESULT_OK) data?.data else null
                if (u != null) {
                    try {
                        contentResolver.takePersistableUriPermission(u, Intent.FLAG_GRANT_READ_URI_PERMISSION or Intent.FLAG_GRANT_WRITE_URI_PERMISSION)
                    } catch (_: Exception) {
                    }
                }
                r.success(u?.toString())
            }
            RC_SAF_IN -> {
                val r = pending.remove(requestCode) ?: return
                val out = ArrayList<String>()
                if (resultCode == Activity.RESULT_OK && data != null) {
                    val cd = data.clipData
                    if (cd != null) { for (i in 0 until cd.itemCount) cd.getItemAt(i).uri?.let { out.add(it.toString()) } }
                    else data.data?.let { out.add(it.toString()) }
                }
                r.success(out)
            }
            RC_CAPTURE, RC_VIDEO -> {
                val r = pending.remove(requestCode) ?: return
                val f = captureFile
                if (resultCode == Activity.RESULT_OK && f != null && f.exists() && f.length() > 0) {
                    r.success(FileProvider.getUriForFile(this, "$packageName.fileprovider", f).toString())
                } else {
                    f?.delete()
                    r.success(null)
                }
            }
            RC_DELETE -> {
                val r = pending.remove(RC_DELETE) ?: return
                r.success(
                    mapOf(
                        "status" to if (resultCode == Activity.RESULT_OK) "deleted" else "cancelled",
                        "count" to deleteCount, "skipped" to deleteSkipped
                    )
                )
            }
            else -> super.onActivityResult(requestCode, resultCode, data)
        }
    }

    // ---------------- delete originals (system confirmation; silently skipped when impossible) ----------------

    private fun deleteOriginals(uris: List<String>, result: MethodChannel.Result) {
        if (Build.VERSION.SDK_INT < 30) {
            result.success(mapOf("status" to "unsupported"))
            return
        }
        val conv = ArrayList<Uri>()
        var skipped = 0
        for (s in uris) {
            val m = try { Ops.toMediaStoreUri(this, Uri.parse(s)) } catch (e: Exception) { null }
            if (m != null) conv.add(m) else skipped++
        }
        if (conv.isEmpty() || pending.containsKey(RC_DELETE)) {
            result.success(mapOf("status" to "failed"))
            return
        }
        try {
            val pi = MediaStore.createDeleteRequest(contentResolver, conv)
            deleteCount = conv.size
            deleteSkipped = skipped
            pending[RC_DELETE] = result
            startIntentSenderForResult(pi.intentSender, RC_DELETE, null, 0, 0, 0)
        } catch (e: Exception) {
            pending.remove(RC_DELETE)
            result.success(mapOf("status" to "failed"))
        }
    }

    // ---------------- sharing out of the vault ----------------

    private fun shareItems(items: List<Map<String, Any?>>, compat: Boolean, result: MethodChannel.Result) {
        pool.execute {
            try {
                val uris = Shares.prepare(applicationContext, items, compat)
                val mimes = items.map { it["mime"] as String }.toSet()
                ui.post {
                    try {
                        startShare(uris, mimes)
                        result.success(true)
                    } catch (e: Exception) {
                        result.error("SHARE", e.message, null)
                    }
                }
            } catch (e: Throwable) {
                ui.post { result.error("SHARE", e.message ?: "Share failed", null) }
            }
        }
    }

    private fun startShare(uris: List<Uri>, mimes: Set<String>) {
        val type = if (mimes.size == 1) mimes.first()
        else if (mimes.all { it.startsWith("image/") }) "image/*"
        else if (mimes.all { it.startsWith("video/") }) "video/*"
        else "*/*"
        val intent = if (uris.size == 1) {
            Intent(Intent.ACTION_SEND).apply {
                this.type = type
                putExtra(Intent.EXTRA_STREAM, uris[0])
                clipData = ClipData.newRawUri("", uris[0])
            }
        } else {
            Intent(Intent.ACTION_SEND_MULTIPLE).apply {
                this.type = type
                putParcelableArrayListExtra(Intent.EXTRA_STREAM, ArrayList(uris))
                val cd = ClipData.newRawUri("", uris[0])
                for (k in 1 until uris.size) cd.addItem(ClipData.Item(uris[k]))
                clipData = cd
            }
        }
        intent.addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
        startActivity(Intent.createChooser(intent, null).addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION))
    }
}
