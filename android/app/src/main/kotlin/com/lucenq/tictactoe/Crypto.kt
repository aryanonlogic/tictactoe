package com.lucenq.tictactoe

import java.io.File
import java.io.FilterInputStream
import java.io.IOException
import java.io.InputStream
import java.io.OutputStream
import java.io.RandomAccessFile
import java.security.GeneralSecurityException
import java.security.MessageDigest
import java.security.SecureRandom
import javax.crypto.Cipher
import javax.crypto.SecretKeyFactory
import javax.crypto.spec.GCMParameterSpec
import javax.crypto.spec.PBEKeySpec
import javax.crypto.spec.SecretKeySpec

/** Raised when ciphertext fails authentication (wrong key, modified, truncated, reordered). */
class TamperException(msg: String, cause: Throwable? = null) : IOException(msg, cause)

/**
 * Pure-JVM crypto core (no android.* imports, so it is unit tested on the JVM).
 *
 * Chunked AES-256-GCM file format "TV2":
 *   header (16 bytes): 'T' 'V' '2' 0x01 | chunk size (int32 BE) | 8-byte random nonce prefix
 *   records: ciphertext(<= 64 KiB) || 16-byte tag, one per chunk
 *   nonce(chunk i) = prefix(8) || i (int32 BE); AAD = 1 byte, 1 for the final chunk, else 0.
 * The counter in the nonce and the final-chunk flag in the AAD make reordering, duplicating, dropping,
 * truncating and appending chunks fail authentication. A full last chunk is still flagged final.
 */
object Crypto {
    const val CHUNK = 64 * 1024
    const val TAG = 16
    const val REC = CHUNK + TAG
    const val HEADER = 16
    private val MAGIC = byteArrayOf('T'.code.toByte(), 'V'.code.toByte(), '2'.code.toByte(), 1)
    val rnd = SecureRandom()

    fun randomBytes(n: Int): ByteArray = ByteArray(n).also { rnd.nextBytes(it) }
    fun newId(): String = randomBytes(16).joinToString("") { "%02x".format(it) }
    fun toHex(b: ByteArray): String = b.joinToString("") { "%02x".format(it) }
    fun wipe(b: ByteArray?) { b?.fill(0) }

    fun kdf(secret: String, salt: ByteArray, iter: Int): ByteArray {
        val spec = PBEKeySpec(secret.toCharArray(), salt, iter, 256)
        try {
            return SecretKeyFactory.getInstance("PBKDF2WithHmacSHA256").generateSecret(spec).encoded
        } finally {
            spec.clearPassword()
        }
    }

    private fun gcm(mode: Int, key: ByteArray, nonce: ByteArray, aad: ByteArray): Cipher {
        val c = Cipher.getInstance("AES/GCM/NoPadding")
        c.init(mode, SecretKeySpec(key, "AES"), GCMParameterSpec(128, nonce))
        c.updateAAD(aad)
        return c
    }

    // ---------- small sealed blobs (index, key records, logs): iv(12) || ct || tag ----------
    fun seal(key: ByteArray, plain: ByteArray, aad: String): ByteArray {
        val iv = randomBytes(12)
        return iv + gcm(Cipher.ENCRYPT_MODE, key, iv, aad.toByteArray()).doFinal(plain)
    }

    fun open(key: ByteArray, blob: ByteArray, aad: String): ByteArray {
        if (blob.size < 12 + TAG) throw TamperException("sealed data too short")
        try {
            return gcm(Cipher.DECRYPT_MODE, key, blob.copyOfRange(0, 12), aad.toByteArray())
                .doFinal(blob, 12, blob.size - 12)
        } catch (e: GeneralSecurityException) {
            throw TamperException("sealed data failed authentication", e)
        }
    }

    // ---------- chunked streams ----------
    private fun nonce(prefix: ByteArray, idx: Long): ByteArray {
        val n = ByteArray(12)
        System.arraycopy(prefix, 0, n, 0, 8)
        n[8] = (idx shr 24).toByte(); n[9] = (idx shr 16).toByte(); n[10] = (idx shr 8).toByte(); n[11] = idx.toByte()
        return n
    }

    private val FINAL = byteArrayOf(1)
    private val MORE = byteArrayOf(0)

    /** Writes an encrypted stream. Call [finish] (or close) exactly once; it seals the final chunk. */
    class Writer(private val out: OutputStream, private val key: ByteArray) : OutputStream() {
        private val prefix = randomBytes(8)
        private val buf = ByteArray(CHUNK)
        private var n = 0
        private var idx = 0L
        private var done = false

        init {
            out.write(MAGIC)
            out.write(byteArrayOf((CHUNK shr 24).toByte(), (CHUNK shr 16).toByte(), (CHUNK shr 8).toByte(), CHUNK.toByte()))
            out.write(prefix)
        }

        private fun sealChunk(last: Boolean) {
            val c = gcm(Cipher.ENCRYPT_MODE, key, nonce(prefix, idx), if (last) FINAL else MORE)
            out.write(c.doFinal(buf, 0, n))
            idx++
            n = 0
        }

        override fun write(b: Int) {
            write(byteArrayOf(b.toByte()), 0, 1)
        }

        override fun write(b: ByteArray, off: Int, len: Int) {
            check(!done) { "closed" }
            var o = off
            var l = len
            while (l > 0) {
                if (n == CHUNK) sealChunk(false)
                val k = minOf(l, CHUNK - n)
                System.arraycopy(b, o, buf, n, k)
                n += k; o += k; l -= k
            }
        }

        fun finish() {
            if (done) return
            done = true
            sealChunk(true)
            buf.fill(0)
            out.flush()
        }

        override fun flush() {}
        override fun close() {
            finish()
            out.close()
        }
    }

    /** Sequential authenticated reader over any InputStream (used for backups). */
    class Reader(private val src: InputStream, private val key: ByteArray) : InputStream() {
        private val prefix: ByteArray
        private var cur: ByteArray = ByteArray(0)
        private var pos = 0
        private var next: ByteArray?
        private var idx = 0L
        private var lastLoaded = false

        init {
            val h = readFully(src, HEADER) ?: throw TamperException("not an encrypted file")
            if (h.size < HEADER || !h.copyOfRange(0, 4).contentEquals(MAGIC)) throw TamperException("unknown format")
            prefix = h.copyOfRange(8, 16)
            next = readFully(src, REC) ?: throw TamperException("truncated")
        }

        private fun readFully(i: InputStream, n: Int): ByteArray? {
            val b = ByteArray(n)
            var r = 0
            while (r < n) {
                val k = i.read(b, r, n - r)
                if (k < 0) break
                r += k
            }
            return if (r == 0) null else b.copyOf(r)
        }

        private fun advance() {
            val rec = next!!
            next = readFully(src, REC)
            val last = next == null
            try {
                cur = gcm(Cipher.DECRYPT_MODE, key, nonce(prefix, idx), if (last) FINAL else MORE).doFinal(rec)
            } catch (e: GeneralSecurityException) {
                throw TamperException("chunk $idx failed authentication", e)
            }
            idx++
            pos = 0
            lastLoaded = last
        }

        override fun read(): Int {
            val b = ByteArray(1)
            return if (read(b, 0, 1) < 0) -1 else b[0].toInt() and 0xFF
        }

        override fun read(b: ByteArray, off: Int, len: Int): Int {
            if (len == 0) return 0
            while (pos >= cur.size) {
                if (lastLoaded) return -1
                advance()
            }
            val k = minOf(len, cur.size - pos)
            System.arraycopy(cur, pos, b, off, k)
            pos += k
            return k
        }

        override fun close() = src.close()
    }

    /** Encrypts [input] into [out]; returns SHA-256 (hex) and size of the plaintext. */
    fun encrypt(input: InputStream, out: OutputStream, key: ByteArray): Pair<String, Long> {
        val md = MessageDigest.getInstance("SHA-256")
        var total = 0L
        val w = Writer(out, key)
        val buf = ByteArray(64 * 1024)
        while (true) {
            val n = input.read(buf)
            if (n < 0) break
            md.update(buf, 0, n)
            w.write(buf, 0, n)
            total += n
        }
        w.finish()
        return Pair(toHex(md.digest()), total)
    }

    fun sha256(input: InputStream): String {
        val md = MessageDigest.getInstance("SHA-256")
        val buf = ByteArray(64 * 1024)
        while (true) {
            val n = input.read(buf)
            if (n < 0) break
            md.update(buf, 0, n)
        }
        return toHex(md.digest())
    }

    /** Random-access authenticated decryption of one encrypted file (seekable: video, PDF, sharing). */
    class Blob(private val file: File, private val key: ByteArray) : AutoCloseable {
        private val raf = RandomAccessFile(file, "r")
        private val prefix: ByteArray
        private val records: Long
        val size: Long
        private var cachedIdx = -1L
        private var cached = ByteArray(0)

        init {
            val len = raf.length()
            if (len < HEADER + TAG) throw TamperException("blob truncated")
            val h = ByteArray(HEADER)
            raf.readFully(h)
            if (!h.copyOfRange(0, 4).contentEquals(MAGIC)) throw TamperException("unknown format")
            prefix = h.copyOfRange(8, 16)
            val body = len - HEADER
            records = (body + REC - 1) / REC
            val lastLen = body - (records - 1) * REC
            if (lastLen < TAG) throw TamperException("blob truncated")
            size = (records - 1) * CHUNK + (lastLen - TAG)
        }

        @Synchronized
        private fun chunk(i: Long): ByteArray {
            if (i == cachedIdx) return cached
            raf.seek(HEADER + i * REC)
            val want = if (i == records - 1) (raf.length() - HEADER - i * REC).toInt() else REC
            val rec = ByteArray(want)
            raf.readFully(rec)
            try {
                cached = gcm(Cipher.DECRYPT_MODE, key, nonce(prefix, i), if (i == records - 1) FINAL else MORE).doFinal(rec)
            } catch (e: GeneralSecurityException) {
                throw TamperException("chunk $i failed authentication", e)
            }
            cachedIdx = i
            return cached
        }

        /** Reads up to [len] bytes at plaintext offset [pos]; -1 at end. */
        fun readAt(pos: Long, b: ByteArray, off: Int, len: Int): Int {
            if (pos >= size) return -1
            val i = pos / CHUNK
            val c = chunk(i)
            val o = (pos % CHUNK).toInt()
            val k = minOf(len, c.size - o)
            System.arraycopy(c, o, b, off, k)
            return k
        }

        fun stream(from: Long = 0L): InputStream = object : InputStream() {
            var p = from
            override fun read(): Int {
                val b = ByteArray(1)
                return if (read(b, 0, 1) < 0) -1 else b[0].toInt() and 0xFF
            }

            override fun read(b: ByteArray, off: Int, len: Int): Int {
                if (len == 0) return 0
                val k = readAt(p, b, off, len)
                if (k > 0) p += k
                return k
            }

            override fun close() {}
        }

        /** Verifies every chunk and returns the SHA-256 of the whole plaintext. */
        fun hash(): String = sha256(stream())

        override fun close() {
            cached.fill(0)
            raf.close()
        }
    }

    /** Overwrites a file with zeros, then deletes it. */
    fun secureDelete(f: File) {
        try {
            if (f.isDirectory) {
                f.listFiles()?.forEach { secureDelete(it) }
                f.delete()
                return
            }
            if (!f.exists()) return
            val len = f.length()
            RandomAccessFile(f, "rw").use { r ->
                val z = ByteArray(64 * 1024)
                var left = len
                r.seek(0)
                while (left > 0) {
                    val k = minOf(left, z.size.toLong()).toInt()
                    r.write(z, 0, k)
                    left -= k
                }
                r.fd.sync()
            }
        } catch (_: Exception) {
        } finally {
            f.delete()
        }
    }

    /** Limits an InputStream to [n] bytes (for container records). Never closes the source. */
    class Limited(src: InputStream, private var left: Long) : FilterInputStream(src) {
        override fun read(): Int {
            if (left <= 0) return -1
            val r = super.read()
            if (r >= 0) left--
            return r
        }

        override fun read(b: ByteArray, off: Int, len: Int): Int {
            if (left <= 0) return -1
            val k = super.read(b, off, minOf(len.toLong(), left).toInt())
            if (k > 0) left -= k
            return k
        }

        override fun close() {}
    }
}
