package com.lucenq.tictactoe

import java.io.DataInputStream
import java.io.DataOutputStream
import java.io.EOFException
import java.io.IOException
import java.io.InputStream
import java.io.OutputStream

/**
 * One-file encrypted backup (.vault). Layout: "TVB1" | iter(int32) | salt(16) | chunked AES-256-GCM stream (Crypto.Writer,
 * key = PBKDF2(passphrase)) carrying records [type(1) | id (UTF) | length(8) | bytes]:
 *   1 = index JSON, 2 = file contents (plaintext inside the encrypted stream, re-encrypted with the target master key on import), 0 = end.
 */
object Backup {
    private val MAGIC = byteArrayOf('T'.code.toByte(), 'V'.code.toByte(), 'B'.code.toByte(), '1'.code.toByte())
    private const val ITER = 150_000

    fun write(
        out: OutputStream, pass: String, p: Profile, master: ByteArray, indexJson: String,
        ids: List<String>, progress: (Int, Int) -> Unit = { _, _ -> },
    ) {
        val salt = Crypto.randomBytes(16)
        out.write(MAGIC)
        DataOutputStream(out).apply { writeInt(ITER); write(salt); flush() }
        val key = Crypto.kdf(pass, salt, ITER)
        try {
            val w = Crypto.Writer(out, key)
            val d = DataOutputStream(w)
            val idx = indexJson.toByteArray(Charsets.UTF_8)
            d.writeByte(1); d.writeUTF("idx"); d.writeLong(idx.size.toLong()); d.write(idx)
            var n = 0
            for (id in ids) {
                p.open(master, id).use { b ->
                    d.writeByte(2); d.writeUTF(id); d.writeLong(b.size)
                    b.stream().copyTo(d)
                }
                progress(++n, ids.size)
            }
            d.writeByte(0)
            w.finish()
            out.flush()
        } finally {
            Crypto.wipe(key)
        }
    }

    class Result(val indexJson: String, val hashes: Map<String, String>, val skipped: List<String>)

    private fun drain(i: InputStream, n: Long) {
        val buf = ByteArray(64 * 1024)
        var left = n
        while (left > 0) {
            val k = i.read(buf, 0, minOf(left, buf.size.toLong()).toInt())
            if (k < 0) throw EOFException()
            left -= k
        }
    }

    /** Imports every file of the backup that is not already in [p]. Throws TamperException on a wrong passphrase or damage. */
    fun read(
        src: InputStream, pass: String, p: Profile, master: ByteArray,
        progress: (Int) -> Unit = {},
    ): Result {
        val m = ByteArray(4)
        val d0 = DataInputStream(src)
        try {
            d0.readFully(m)
            if (!m.contentEquals(MAGIC)) throw TamperException("not a vault backup")
            val iter = d0.readInt()
            if (iter < 1000 || iter > 5_000_000) throw TamperException("bad backup header")
            val salt = ByteArray(16).also { d0.readFully(it) }
            val key = Crypto.kdf(pass, salt, iter)
            try {
                val d = DataInputStream(Crypto.Reader(src, key))
                var index: String? = null
                val hashes = HashMap<String, String>()
                val skipped = ArrayList<String>()
                var n = 0
                while (true) {
                    when (d.readByte().toInt()) {
                        0 -> break
                        1 -> {
                            d.readUTF()
                            val len = d.readLong()
                            if (len > 256L * 1024 * 1024) throw TamperException("index too large")
                            index = String(ByteArray(len.toInt()).also { d.readFully(it) }, Charsets.UTF_8)
                        }
                        2 -> {
                            val id = d.readUTF()
                            val len = d.readLong()
                            if (p.blob(id).exists()) {
                                drain(d, len); skipped.add(id)
                            } else {
                                val meta = p.importStream(master, Crypto.Limited(d, len), id)
                                if (meta.size != len) {
                                    p.deleteBlob(id)
                                    throw TamperException("short file in backup")
                                }
                                hashes[id] = meta.hash
                            }
                            progress(++n)
                        }
                        else -> throw TamperException("unknown record")
                    }
                }
                return Result(index ?: throw TamperException("backup has no index"), hashes, skipped)
            } finally {
                Crypto.wipe(key)
            }
        } catch (e: EOFException) {
            throw TamperException("backup is truncated", e)
        }
    }
}

/** Shake / face-down detector, fed raw accelerometer samples (m/s^2). Pure so it can be unit tested. */
class PanicDetector {
    private var shakes = ArrayList<Long>()
    private var downSince = 0L
    private var cooldownUntil = 0L

    /** @return true when the vault should lock now. [tMs] is a monotonic clock in milliseconds. */
    fun feed(tMs: Long, x: Float, y: Float, z: Float): Boolean {
        if (tMs < cooldownUntil) return false
        val g = Math.sqrt((x * x + y * y + z * z).toDouble()) / 9.81
        if (g > 2.6) {
            shakes.removeAll { tMs - it > 1000 }
            if (shakes.isEmpty() || tMs - shakes.last() > 120) shakes.add(tMs)
            if (shakes.size >= 3) return fire(tMs)
        }
        // screen facing the floor: gravity is along -z, phone otherwise flat and still
        if (z < -8.8f && Math.abs(x) < 2.5f && Math.abs(y) < 2.5f) {
            if (downSince == 0L) downSince = tMs
            if (tMs - downSince >= 600) return fire(tMs)
        } else {
            downSince = 0L
        }
        return false
    }

    private fun fire(t: Long): Boolean {
        cooldownUntil = t + 2000
        shakes.clear()
        downSince = 0L
        return true
    }
}
