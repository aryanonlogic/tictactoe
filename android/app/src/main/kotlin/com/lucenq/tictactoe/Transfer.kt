package com.lucenq.tictactoe

import java.io.ByteArrayInputStream
import java.io.ByteArrayOutputStream
import java.io.DataInputStream
import java.io.DataOutputStream
import java.io.EOFException
import java.io.File
import java.io.IOException
import java.io.InputStream
import java.io.OutputStream
import java.nio.ByteBuffer
import java.security.GeneralSecurityException
import java.security.MessageDigest
import javax.crypto.Cipher
import javax.crypto.spec.GCMParameterSpec
import javax.crypto.spec.SecretKeySpec

/**
 * Vault export / import for moving to a new phone (pure JVM core: no android.* imports, unit tested).
 *
 * Logical stream = [manifest length int64][manifest][file 0][file 1]... (plaintext, never stored anywhere).
 * It is cut into parts of exactly `partPlain` plaintext bytes (the last one shorter), each part is one file:
 *   header (61 B): "TVX2" | ver | backupId(16) | partIndex | partTotal | pbkdf2 iterations | salt(16) | chunk | partPlain
 *   data records: AES-256-GCM(64 KiB chunk) + 16 B tag, nonce = partIndex(4) || chunkIndex(8),
 *                 AAD = backupId || partIndex || partTotal || chunkIndex || kind(0 data, 1 trailer)
 *   trailer record (fixed size): GCM of [partIndex, chunkCount, plainBytes, SHA-256(part plaintext), isLast,
 *                 partTotal, logicalTotal, wholeHash] where wholeHash = SHA-256(all part hashes in order) on the last part.
 * Key = PBKDF2-HMAC-SHA256(passphrase, salt, iterations). Reordering, dropping, truncating, appending, mixing parts of
 * other backups or flipping any bit fails authentication.
 */
class TransferException(val code: String, msg: String = code) : IOException(msg)

object Tx {
    const val CHUNK = Crypto.CHUNK
    const val REC = Crypto.REC
    const val HEADER = 61
    const val TRAILER_PLAIN = 4 + 8 + 8 + 32 + 1 + 4 + 8 + 32
    const val TRAILER = TRAILER_PLAIN + Crypto.TAG
    const val ITERATIONS = 600_000
    /** 15000 chunks = 983,040,000 plaintext bytes: every part file stays below 1 GB (FAT32 safe). */
    const val PART_PLAIN = 15000L * CHUNK
    private val MAGIC = byteArrayOf('T'.code.toByte(), 'V'.code.toByte(), 'X'.code.toByte(), '2'.code.toByte())
    const val VERSION = 2

    fun partName(id: ByteArray, index: Int) = "vault-${Crypto.toHex(id).substring(0, 12)}-${"%04d".format(index + 1)}.vault"

    class Info(val id: ByteArray, val index: Int, val total: Int, val iter: Int, val salt: ByteArray, val chunk: Int, val partPlain: Long) {
        fun sameBackup(o: Info) = id.contentEquals(o.id) && total == o.total && iter == o.iter && salt.contentEquals(o.salt) &&
            chunk == o.chunk && partPlain == o.partPlain
    }

    fun writeHeader(out: OutputStream, i: Info) {
        val b = ByteBuffer.allocate(HEADER)
        b.put(MAGIC).put(VERSION.toByte()).put(i.id).putInt(i.index).putInt(i.total).putInt(i.iter).put(i.salt).putInt(i.chunk).putLong(i.partPlain)
        out.write(b.array())
    }

    fun readHeader(src: InputStream): Info {
        val h = ByteArray(HEADER)
        var r = 0
        while (r < HEADER) {
            val k = src.read(h, r, HEADER - r)
            if (k < 0) throw TransferException("FORMAT")
            r += k
        }
        val b = ByteBuffer.wrap(h)
        val m = ByteArray(4).also { b.get(it) }
        if (!m.contentEquals(MAGIC)) throw TransferException("FORMAT")
        if (b.get().toInt() != VERSION) throw TransferException("FORMAT")
        val id = ByteArray(16).also { b.get(it) }
        val index = b.getInt()
        val total = b.getInt()
        val iter = b.getInt()
        val salt = ByteArray(16).also { b.get(it) }
        val chunk = b.getInt()
        val plain = b.getLong()
        if (index < 0 || total < 1 || index >= total || iter < 1000 || iter > 10_000_000 || chunk != CHUNK || plain <= 0 || plain % chunk != 0L) {
            throw TransferException("FORMAT")
        }
        return Info(id, index, total, iter, salt, chunk, plain)
    }

    fun aad(info: Info, chunkIndex: Long, kind: Int): ByteArray =
        ByteBuffer.allocate(16 + 4 + 4 + 8 + 1).put(info.id).putInt(info.index).putInt(info.total).putLong(chunkIndex).put(kind.toByte()).array()

    fun nonce(index: Int, chunkIndex: Long): ByteArray = ByteBuffer.allocate(12).putInt(index).putLong(chunkIndex).array()

    fun cipher(mode: Int, key: ByteArray, info: Info, chunkIndex: Long, kind: Int): Cipher {
        val c = Cipher.getInstance("AES/GCM/NoPadding")
        c.init(mode, SecretKeySpec(key, "AES"), GCMParameterSpec(128, nonce(info.index, chunkIndex)))
        c.updateAAD(aad(info, chunkIndex, kind))
        return c
    }

    fun key(pass: String, salt: ByteArray, iter: Int): ByteArray = Crypto.kdf(pass, salt, iter)

    fun passStrength(p: String): Int {
        // 0..4, mirrored by the Dart indicator
        var s = 0
        if (p.length >= 8) s++
        if (p.length >= 12) s++
        if (p.any { it.isDigit() } && p.any { it.isLetter() }) s++
        if (p.any { !it.isLetterOrDigit() } || (p.any { it.isUpperCase() } && p.any { it.isLowerCase() })) s++
        return s
    }
}

// ------------------------------------------------------------------------ manifest

class MFolder(val id: String, val name: String, val created: Long)
class MItem(
    val id: String, val folderId: String, val name: String, val mime: String, val size: Long,
    val added: Long, val dur: Long, val video: Boolean, val hash: String,
)

class Manifest(val folders: List<MFolder>, val items: List<MItem>) {
    fun encode(): ByteArray {
        val b = ByteArrayOutputStream()
        DataOutputStream(b).apply {
            writeInt(1)
            writeInt(folders.size)
            for (f in folders) { writeUTF(f.id); writeUTF(f.name); writeLong(f.created) }
            writeInt(items.size)
            for (i in items) {
                writeUTF(i.id); writeUTF(i.folderId); writeUTF(i.name); writeUTF(i.mime)
                writeLong(i.size); writeLong(i.added); writeLong(i.dur); writeBoolean(i.video); writeUTF(i.hash)
            }
        }
        return b.toByteArray()
    }

    companion object {
        fun decode(raw: ByteArray): Manifest {
            try {
                val d = DataInputStream(ByteArrayInputStream(raw))
                if (d.readInt() != 1) throw TransferException("FORMAT")
                val fs = List(d.readInt().also { if (it < 0 || it > 1_000_000) throw TransferException("FORMAT") }) { MFolder(d.readUTF(), d.readUTF(), d.readLong()) }
                val its = List(d.readInt().also { if (it < 0 || it > 10_000_000) throw TransferException("FORMAT") }) {
                    MItem(d.readUTF(), d.readUTF(), d.readUTF(), d.readUTF(), d.readLong(), d.readLong(), d.readLong(), d.readBoolean(), d.readUTF())
                }
                return Manifest(fs, its)
            } catch (e: EOFException) {
                throw TransferException("FORMAT")
            }
        }
    }
}

/** Layout of the logical stream for a manifest. */
class Layout(val manifestBytes: ByteArray, val items: List<MItem>) {
    val headLen = 8L + manifestBytes.size
    val offsets = LongArray(items.size)
    val total: Long

    init {
        var o = headLen
        for ((i, it) in items.withIndex()) { offsets[i] = o; o += it.size }
        total = o
    }

    fun parts(partPlain: Long): Int = maxOf(1L, (total + partPlain - 1) / partPlain).toInt()
    fun head(): ByteArray = ByteBuffer.allocate(8 + manifestBytes.size).putLong(manifestBytes.size.toLong()).put(manifestBytes).array()
}

// ------------------------------------------------------------------------ export

fun interface ItemSource { fun open(item: MItem, from: Long): InputStream }

interface PartSink {
    /** Called once the backup id is known (names of part files contain it). */
    fun setBackup(id: ByteArray) {}
    fun exists(index: Int): Boolean
    fun size(index: Int): Long
    fun begin(index: Int): OutputStream
    fun commit(index: Int)
    fun abort(index: Int)
    fun openExisting(index: Int): InputStream
}

class Progress(val phase: String, val bytes: Long, val total: Long, val part: Int, val parts: Int, val file: String)

/** Streams the logical stream; verifies each file's SHA-256 against the manifest while it passes through. */
private class LogicalStream(private val layout: Layout, private val src: ItemSource, from: Long) : InputStream() {
    private val head = layout.head()
    var pos = from
    var current = ""
    private var idx = 0
    private var cur: InputStream? = null
    private var md: MessageDigest? = null
    private var curEnd = 0L

    init {
        while (idx < layout.items.size && layout.offsets[idx] + layout.items[idx].size <= pos) idx++
    }

    override fun read(): Int = throw UnsupportedOperationException()

    override fun read(b: ByteArray, off: Int, len: Int): Int {
        if (len == 0) return 0
        if (pos >= layout.total) return -1
        if (pos < head.size) {
            val k = minOf(len.toLong(), head.size - pos).toInt()
            System.arraycopy(head, pos.toInt(), b, off, k)
            pos += k
            return k
        }
        while (idx < layout.items.size && layout.offsets[idx] + layout.items[idx].size <= pos) idx++
        if (idx >= layout.items.size) return -1
        val item = layout.items[idx]
        val start = layout.offsets[idx]
        if (cur == null) {
            cur = src.open(item, pos - start)
            md = if (pos == start) MessageDigest.getInstance("SHA-256") else null
            curEnd = start + item.size
            current = item.name
        }
        val k = cur!!.read(b, off, minOf(len.toLong(), curEnd - pos).toInt())
        if (k < 0) throw TransferException("SOURCE")
        md?.update(b, off, k)
        pos += k
        if (pos == curEnd) {
            cur!!.close(); cur = null
            val m = md
            if (m != null && item.hash.length == 64 && Crypto.toHex(m.digest()) != item.hash) throw TransferException("SOURCE")
            md = null
            idx++
        }
        return k
    }

    override fun close() {
        cur?.close(); cur = null
    }
}

/** Journal of a running export (app-private, sealed): lets an interrupted export continue from the last finished part. */
class ExportJournal(private val file: File, private val w: Wrapper) {
    var id = ByteArray(0); var salt = ByteArray(0); var iter = 0; var partPlain = 0L; var parts = 0
    var manifest = ByteArray(0)
    val hashes = ArrayList<ByteArray>()
    val sizes = ArrayList<Long>()

    fun exists() = file.exists()
    fun delete() { file.delete() }

    fun save() {
        val b = ByteArrayOutputStream()
        DataOutputStream(b).apply {
            writeInt(1); write(id); write(salt); writeInt(iter); writeLong(partPlain); writeInt(parts)
            writeInt(manifest.size); write(manifest)
            writeInt(hashes.size)
            for (i in hashes.indices) { write(hashes[i]); writeLong(sizes[i]) }
        }
        atomicWrite(file, w.seal(b.toByteArray()))
    }

    fun load(): Boolean {
        if (!file.exists()) return false
        return try {
            val d = DataInputStream(ByteArrayInputStream(w.open(file.readBytes())))
            if (d.readInt() != 1) return false
            id = ByteArray(16).also { d.readFully(it) }; salt = ByteArray(16).also { d.readFully(it) }
            iter = d.readInt(); partPlain = d.readLong(); parts = d.readInt()
            manifest = ByteArray(d.readInt()).also { d.readFully(it) }
            hashes.clear(); sizes.clear()
            repeat(d.readInt()) { hashes.add(ByteArray(32).also { h -> d.readFully(h) }); sizes.add(d.readLong()) }
            true
        } catch (e: Exception) {
            false
        }
    }
}

class ExportResult(val id: ByteArray, val parts: Int, val bytes: Long, val resumedFrom: Int)

class Exporter(
    private val manifestIn: Manifest?,
    private val source: ItemSource,
    private val sink: PartSink,
    private val pass: String,
    private val journal: ExportJournal,
    private val partPlain: Long = Tx.PART_PLAIN,
    private val iterations: Int = Tx.ITERATIONS,
) {
    /** @param resume continue the journal's export (same passphrase required) instead of starting a new one */
    fun run(resume: Boolean, progress: (Progress) -> Unit = {}, cancelled: () -> Boolean = { false }): ExportResult {
        var startPart = 0
        if (resume && journal.load()) {
            // keep going with the SAME backup id, salt and manifest
        } else {
            journal.delete()
            val m = manifestIn ?: throw IllegalArgumentException("no manifest")
            journal.id = Crypto.randomBytes(16); journal.salt = Crypto.randomBytes(16); journal.iter = iterations
            journal.partPlain = partPlain; journal.manifest = m.encode()
            journal.hashes.clear(); journal.sizes.clear()
        }
        sink.setBackup(journal.id)
        val layout = Layout(journal.manifest, Manifest.decode(journal.manifest).items)
        val pp = journal.partPlain
        val total = layout.parts(pp)
        journal.parts = total
        val key = Tx.key(pass, journal.salt, journal.iter)
        try {
            // trust only parts that really are on the destination with the recorded size
            var good = 0
            while (good < journal.hashes.size && sink.exists(good) && sink.size(good) == journal.sizes[good]) good++
            while (journal.hashes.size > good) { journal.hashes.removeAt(good); journal.sizes.removeAt(good) }
            if (good > 0) verifyLastTrailer(key, good - 1, total)
            startPart = good
            journal.save()
            val digestsAll = journal.hashes.map { it.copyOf() }.toMutableList()
            var done = minOf(layout.total, startPart * pp)
            for (part in startPart until total) {
                if (cancelled()) throw TransferException("CANCELLED")
                val from = part * pp
                val limit = minOf(pp, layout.total - from)
                val info = Tx.Info(journal.id, part, total, journal.iter, journal.salt, Tx.CHUNK, pp)
                val ls = LogicalStream(layout, source, from)
                val out = sink.begin(part)
                var cipherBytes = 0L
                try {
                    val sha = MessageDigest.getInstance("SHA-256")
                    Tx.writeHeader(out, info)
                    cipherBytes += Tx.HEADER
                    val buf = ByteArray(Tx.CHUNK)
                    var chunk = 0L
                    var left = limit
                    while (left > 0) {
                        if (cancelled()) throw TransferException("CANCELLED")
                        val want = minOf(left, Tx.CHUNK.toLong()).toInt()
                        var n = 0
                        while (n < want) {
                            val k = ls.read(buf, n, want - n)
                            if (k < 0) throw TransferException("SOURCE")
                            n += k
                        }
                        sha.update(buf, 0, n)
                        val ct = Tx.cipher(Cipher.ENCRYPT_MODE, key, info, chunk, 0).doFinal(buf, 0, n)
                        out.write(ct)
                        cipherBytes += ct.size
                        left -= n; chunk++
                        done += n
                        progress(Progress("export", done, layout.total, part, total, ls.current))
                    }
                    val partHash = sha.digest()
                    digestsAll.add(partHash)
                    val last = part == total - 1
                    val whole = if (last) MessageDigest.getInstance("SHA-256").also { m -> digestsAll.forEach { m.update(it) } }.digest() else ByteArray(32)
                    val tp = ByteBuffer.allocate(Tx.TRAILER_PLAIN).putInt(part).putLong(chunk).putLong(limit).put(partHash)
                        .put((if (last) 1 else 0).toByte()).putInt(total).putLong(layout.total).put(whole).array()
                    out.write(Tx.cipher(Cipher.ENCRYPT_MODE, key, info, chunk, 1).doFinal(tp))
                    cipherBytes += Tx.TRAILER
                    out.flush()
                    out.close()
                    sink.commit(part)
                    journal.hashes.add(partHash); journal.sizes.add(cipherBytes)
                    journal.save()
                } catch (e: Throwable) {
                    try { out.close() } catch (_: Exception) {}
                    try { sink.abort(part) } catch (_: Exception) {}
                    throw e
                } finally {
                    ls.close()
                }
            }
            return ExportResult(journal.id, total, layout.total, startPart)
        } finally {
            Crypto.wipe(key)
        }
    }

    /** Resuming needs the same passphrase: the last finished part's trailer must authenticate with the key. */
    private fun verifyLastTrailer(key: ByteArray, part: Int, total: Int) {
        val size = sink.size(part)
        val info = Tx.Info(journal.id, part, total, journal.iter, journal.salt, Tx.CHUNK, journal.partPlain)
        sink.openExisting(part).use { s ->
            var skip = size - Tx.TRAILER
            while (skip > 0) { val k = s.skip(skip); if (k <= 0) throw TransferException("AUTH"); skip -= k }
            val t = ByteArray(Tx.TRAILER)
            var r = 0
            while (r < t.size) { val k = s.read(t, r, t.size - r); if (k < 0) throw TransferException("AUTH"); r += k }
            val count = (size - Tx.HEADER - Tx.TRAILER + Tx.REC - 1) / Tx.REC
            try {
                Tx.cipher(Cipher.DECRYPT_MODE, key, info, count, 1).doFinal(t)
            } catch (e: GeneralSecurityException) {
                throw TransferException("AUTH")
            }
        }
    }
}

// ------------------------------------------------------------------------ reading parts

fun interface PartSource { fun open(index: Int): InputStream }

/** Holds back the last [hold] bytes of a stream (they are the trailer). */
private class HoldBack(private val src: InputStream, private val hold: Int) {
    private val buf = ByteArray(hold + 2 * 65536)
    private var len = 0
    private var eof = false

    fun read(out: ByteArray, off: Int, n: Int): Int {
        while (true) {
            if (len - hold > 0) {
                val k = minOf(n, len - hold)
                System.arraycopy(buf, 0, out, off, k)
                System.arraycopy(buf, k, buf, 0, len - k)
                len -= k
                return k
            }
            if (eof) return -1
            val r = src.read(buf, len, buf.size - len)
            if (r < 0) eof = true else len += r
        }
    }

    fun tail(): ByteArray = buf.copyOf(len)
}

class PartTrailer(val index: Int, val chunks: Long, val plain: Long, val partHash: ByteArray, val last: Boolean, val total: Int, val logicalTotal: Long, val whole: ByteArray)

/** Authenticated plaintext of one part, optionally starting at a chunk boundary. */
class PartStream(src: InputStream, expect: Tx.Info?, index: Int, private val key: ByteArray, startChunk: Long = 0) : InputStream() {
    val info: Tx.Info
    private val hb: HoldBack
    private val sha = MessageDigest.getInstance("SHA-256")
    private val fromStart = startChunk == 0L
    private var chunk = startChunk
    private var cur = ByteArray(0)
    private var pos = 0
    private var finished = false
    var trailer: PartTrailer? = null
        private set
    private val rec = ByteArray(Tx.REC)

    init {
        info = Tx.readHeader(src)
        if (expect != null) {
            if (!info.id.contentEquals(expect.id)) throw TransferException("FOREIGN")
            if (!info.sameBackup(expect)) throw TransferException("FORMAT")
        }
        if (info.index != index) throw TransferException("ORDER")
        var skip = startChunk * Tx.REC
        while (skip > 0) {
            val k = src.skip(skip)
            if (k <= 0) throw TransferException("AUTH")
            skip -= k
        }
        hb = HoldBack(src, Tx.TRAILER)
    }

    private fun readRec(): Int {
        var n = 0
        while (n < Tx.REC) {
            val k = hb.read(rec, n, Tx.REC - n)
            if (k < 0) break
            n += k
        }
        return n
    }

    private fun fill(): Boolean {
        if (finished) return false
        val n = readRec()
        if (n == 0) {
            finishPart()
            return false
        }
        if (n < Crypto.TAG + 1) throw TransferException("AUTH")
        try {
            cur = Tx.cipher(Cipher.DECRYPT_MODE, key, info, chunk, 0).doFinal(rec, 0, n)
        } catch (e: GeneralSecurityException) {
            throw TransferException("AUTH")
        }
        if (fromStart) sha.update(cur)
        chunk++
        pos = 0
        return true
    }

    private fun finishPart() {
        finished = true
        val t = hb.tail()
        if (t.size != Tx.TRAILER) throw TransferException("AUTH")
        val p = try {
            Tx.cipher(Cipher.DECRYPT_MODE, key, info, chunk, 1).doFinal(t)
        } catch (e: GeneralSecurityException) {
            throw TransferException("AUTH")
        }
        val b = ByteBuffer.wrap(p)
        val idx = b.getInt(); val chunks = b.getLong(); val plain = b.getLong()
        val ph = ByteArray(32).also { b.get(it) }
        val last = b.get().toInt() == 1
        val total = b.getInt(); val lt = b.getLong()
        val whole = ByteArray(32).also { b.get(it) }
        if (idx != info.index || chunks != chunk || total != info.total) throw TransferException("AUTH")
        if (fromStart && (!sha.digest().contentEquals(ph))) throw TransferException("AUTH")
        if (last != (info.index == info.total - 1)) throw TransferException("AUTH")
        trailer = PartTrailer(idx, chunks, plain, ph, last, total, lt, whole)
    }

    override fun read(): Int = throw UnsupportedOperationException()

    override fun read(b: ByteArray, off: Int, len: Int): Int {
        if (len == 0) return 0
        while (pos >= cur.size) if (!fill()) return -1
        val k = minOf(len, cur.size - pos)
        System.arraycopy(cur, pos, b, off, k)
        pos += k
        return k
    }

    override fun close() {
        cur.fill(0)
    }
}

/** Sequential, seekable (chunk-granular) plaintext of the whole backup, joined across parts. */
class BackupReader(private val parts: PartSource, pass: String) {
    val first: Tx.Info
    private val key: ByteArray
    val partHashes = ArrayList<ByteArray>()
    var lastTrailer: PartTrailer? = null
        private set
    private var cur: PartStream? = null
    private var raw: InputStream? = null
    private var curPart = -1
    var pos = 0L
        private set
    private val partPlain: Long
    private val tmp = ByteArray(Tx.CHUNK)

    init {
        val s = parts.open(0)
        try {
            first = Tx.readHeader(s)
        } finally {
            s.close()
        }
        if (first.index != 0) throw TransferException("ORDER")
        partPlain = first.partPlain
        key = Tx.key(pass, first.salt, first.iter)
    }

    val total get() = first.total

    private fun openPart(i: Int, startChunk: Long) {
        closeCur()
        if (i >= first.total) return
        val s = parts.open(i)
        raw = s
        cur = PartStream(s, first, i, key, startChunk)
        curPart = i
    }

    private fun closeCur() {
        cur?.close(); raw?.close(); cur = null; raw = null
    }

    fun seek(target: Long) {
        val part = (target / partPlain).toInt()
        val inPart = target % partPlain
        if (cur != null && part == curPart && target >= pos && target - pos < 8L * Tx.CHUNK) {
            skipTo(target)
            return
        }
        openPart(part, inPart / Tx.CHUNK)
        pos = part * partPlain + (inPart / Tx.CHUNK) * Tx.CHUNK
        skipTo(target)
    }

    private fun skipTo(target: Long) {
        while (pos < target) {
            val k = read(tmp, 0, minOf(tmp.size.toLong(), target - pos).toInt())
            if (k < 0) throw TransferException("AUTH")
        }
    }

    /** Reads up to [len] plaintext bytes at the current position; -1 at the end of the backup. */
    fun read(b: ByteArray, off: Int, len: Int): Int {
        if (len == 0) return 0
        while (true) {
            if (cur == null) {
                val part = (pos / partPlain).toInt()
                if (part >= first.total) return -1
                openPart(part, (pos % partPlain) / Tx.CHUNK)
            }
            val k = cur!!.read(b, off, len)
            if (k > 0) {
                pos += k
                return k
            }
            // part finished: its trailer has been authenticated
            val t = cur!!.trailer ?: throw TransferException("AUTH")
            val whole = curPart
            if (t.plain != minOf(partPlain, if (t.last) t.logicalTotal - curPart * partPlain else partPlain)) throw TransferException("AUTH")
            if (partHashes.size == whole) partHashes.add(t.partHash)
            if (t.last) lastTrailer = t
            closeCur()
            if (whole + 1 >= first.total) return -1
            curPart = -1
            pos = (whole + 1) * partPlain
        }
    }

    fun readFully(b: ByteArray, off: Int, len: Int) {
        var n = 0
        while (n < len) {
            val k = read(b, off + n, len - n)
            if (k < 0) throw TransferException("AUTH")
            n += k
        }
    }

    fun inputStream(limit: Long): InputStream = object : InputStream() {
        var left = limit
        override fun read(): Int = throw UnsupportedOperationException()
        override fun read(b: ByteArray, off: Int, len: Int): Int {
            if (left <= 0) return -1
            val k = this@BackupReader.read(b, off, minOf(len.toLong(), left).toInt())
            if (k < 0) throw TransferException("AUTH")
            left -= k
            return k
        }
    }

    fun manifest(): Pair<Manifest, Layout> {
        seek(0)
        val l = ByteArray(8)
        readFully(l, 0, 8)
        val n = ByteBuffer.wrap(l).getLong()
        if (n < 0 || n > 512L * 1024 * 1024) throw TransferException("FORMAT")
        val mb = ByteArray(n.toInt())
        readFully(mb, 0, mb.size)
        val m = Manifest.decode(mb)
        return Pair(m, Layout(mb, m.items))
    }

    /** Checks the whole-backup hash after every part has been read to its end. */
    fun checkWhole(layout: Layout) {
        val t = lastTrailer ?: throw TransferException("AUTH")
        if (partHashes.size != first.total || t.logicalTotal != layout.total) throw TransferException("AUTH")
        val md = MessageDigest.getInstance("SHA-256")
        partHashes.forEach { md.update(it) }
        if (!md.digest().contentEquals(t.whole)) throw TransferException("AUTH")
    }

    fun close() {
        closeCur()
        Crypto.wipe(key)
    }

    /** Full verify: every tag, part hash, the whole-backup hash, the manifest and every file's SHA-256. Writes nothing. */
    fun verifyAll(progress: (Progress) -> Unit = {}, cancelled: () -> Boolean = { false }): Manifest {
        val (m, layout) = manifest()
        val buf = ByteArray(Tx.CHUNK)
        var done = layout.headLen
        for ((i, it) in m.items.withIndex()) {
            if (cancelled()) throw TransferException("CANCELLED")
            if (layout.offsets[i] != pos) throw TransferException("AUTH")
            val md = MessageDigest.getInstance("SHA-256")
            var left = it.size
            while (left > 0) {
                val k = read(buf, 0, minOf(left, buf.size.toLong()).toInt())
                if (k < 0) throw TransferException("AUTH")
                md.update(buf, 0, k)
                left -= k
                done += k
                progress(Progress("verify", done, layout.total, (pos / partPlain).toInt().coerceAtMost(first.total - 1), first.total, it.name))
            }
            if (it.hash.length == 64 && Crypto.toHex(md.digest()) != it.hash) throw TransferException("AUTH")
        }
        // read to the very end so the last part's trailer is authenticated
        if (read(buf, 0, 1) != -1) throw TransferException("AUTH")
        checkWhole(layout)
        return m
    }
}

// ------------------------------------------------------------------------ import

class ImportedItem(val vaultId: String, val size: Long, val hash: String)

fun interface ItemSink { fun accept(item: MItem, data: InputStream): ImportedItem }

/** Append-only journal of finished items (manifest id -> vault id) so an interrupted import resumes. Sealed with the vault key. */
class ImportJournal(private val file: File, private val key: ByteArray) {
    val done = LinkedHashMap<String, ImportedItem>()

    fun load() {
        done.clear()
        if (!file.exists()) return
        val d = DataInputStream(ByteArrayInputStream(file.readBytes()))
        try {
            while (true) {
                val n = d.readInt()
                val blob = ByteArray(n).also { d.readFully(it) }
                val r = DataInputStream(ByteArrayInputStream(Crypto.open(key, blob, "xj")))
                done[r.readUTF()] = ImportedItem(r.readUTF(), r.readLong(), r.readUTF())
            }
        } catch (_: EOFException) {
        } catch (_: TamperException) {
        }
    }

    fun add(mid: String, it: ImportedItem) {
        val b = ByteArrayOutputStream()
        DataOutputStream(b).apply { writeUTF(mid); writeUTF(it.vaultId); writeLong(it.size); writeUTF(it.hash) }
        val blob = Crypto.seal(key, b.toByteArray(), "xj")
        file.parentFile?.mkdirs()
        java.io.FileOutputStream(file, true).use {
            DataOutputStream(it).apply { writeInt(blob.size); write(blob) }
            it.fd.sync()
        }
        done[mid] = it
    }

    fun delete() { file.delete() }
}

class Importer(
    private val reader: BackupReader,
    private val manifest: Manifest,
    private val layout: Layout,
    private val sink: ItemSink,
    private val journal: ImportJournal?,
    private val isDone: (ImportedItem) -> Boolean = { true },
) {
    /** Imports the selected items; returns manifest id -> imported item (including those finished in an earlier run). */
    fun run(selected: Set<String>, progress: (Progress) -> Unit = {}, cancelled: () -> Boolean = { false }): Map<String, ImportedItem> {
        journal?.load()
        val result = LinkedHashMap<String, ImportedItem>()
        val totalBytes = manifest.items.filter { it.id in selected }.sumOf { it.size }
        var bytes = 0L
        for ((i, it) in manifest.items.withIndex()) {
            if (it.id !in selected) continue
            if (cancelled()) throw TransferException("CANCELLED")
            val prev = journal?.done?.get(it.id)
            if (prev != null && isDone(prev)) {
                result[it.id] = prev
                bytes += it.size
                continue
            }
            reader.seek(layout.offsets[i])
            val counting = object : InputStream() {
                val s = reader.inputStream(it.size)
                override fun read(): Int = throw UnsupportedOperationException()
                override fun read(b: ByteArray, off: Int, len: Int): Int {
                    if (cancelled()) throw TransferException("CANCELLED")
                    val k = s.read(b, off, len)
                    if (k > 0) {
                        bytes += k
                        progress(Progress("import", bytes, totalBytes, 0, reader.total, it.name))
                    }
                    return k
                }
            }
            val imp = sink.accept(it, counting)
            journal?.add(it.id, imp)
            result[it.id] = imp
        }
        return result
    }
}

// ------------------------------------------------------------------------ scanning a folder of parts

class ScanReport(
    val id: ByteArray?, val total: Int, val found: Map<Int, String>, val missing: List<Int>,
    val foreign: List<String>, val duplicates: List<String>, val unreadable: List<String>,
)

object Scan {
    /** Groups candidate files by backup id and reports exactly which part numbers are missing or from another backup. */
    fun report(files: List<Pair<String, Tx.Info?>>): ScanReport {
        val groups = LinkedHashMap<String, MutableList<Pair<String, Tx.Info>>>()
        val unreadable = ArrayList<String>()
        for ((name, info) in files) {
            if (info == null) unreadable.add(name) else groups.getOrPut(Crypto.toHex(info.id)) { ArrayList() }.add(Pair(name, info))
        }
        if (groups.isEmpty()) return ScanReport(null, 0, emptyMap(), emptyList(), emptyList(), emptyList(), unreadable)
        val main = groups.values.maxByOrNull { it.size }!!
        val total = main.first().second.total
        val found = LinkedHashMap<Int, String>()
        val dups = ArrayList<String>()
        val foreign = ArrayList<String>()
        for ((name, info) in main) {
            if (!info.sameBackup(main.first().second)) foreign.add(name)
            else if (found.containsKey(info.index)) dups.add(name) else found[info.index] = name
        }
        for (g in groups.values) if (g !== main) g.forEach { foreign.add(it.first) }
        val missing = (0 until total).filter { !found.containsKey(it) }
        return ScanReport(main.first().second.id, total, found, missing, foreign, dups, unreadable)
    }
}
