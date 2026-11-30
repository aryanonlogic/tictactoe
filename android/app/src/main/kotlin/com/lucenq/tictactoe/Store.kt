package com.lucenq.tictactoe

import java.io.ByteArrayInputStream
import java.io.ByteArrayOutputStream
import java.io.DataInputStream
import java.io.DataOutputStream
import java.io.File
import java.io.FileInputStream
import java.io.FileOutputStream
import java.io.IOException
import java.io.InputStream
import javax.crypto.Cipher
import javax.crypto.CipherInputStream
import javax.crypto.spec.IvParameterSpec
import javax.crypto.spec.SecretKeySpec

/** Seals small records with a key that never leaves the device (Android Keystore in production). */
interface Wrapper {
    fun seal(plain: ByteArray): ByteArray
    fun open(blob: ByteArray): ByteArray
}

class BlobMeta(val hash: String, val size: Long)

fun atomicWrite(f: File, data: ByteArray) {
    f.parentFile?.mkdirs()
    val tmp = File(f.parentFile, f.name + ".tmp")
    FileOutputStream(tmp).use {
        it.write(data)
        it.fd.sync()
    }
    if (!tmp.renameTo(f)) {
        f.delete()
        if (!tmp.renameTo(f)) throw IOException("write failed")
    }
}

/**
 * One vault ("real" or "decoy"): a directory holding
 *   k.bin   key record sealed by the Keystore: PBKDF2 salt, master key wrapped by the PIN-derived key,
 *           and (real vault only) a Keystore-only recovery copy used by the developer-PIN path
 *   i.bin   encrypted index (AES-256-GCM, master key)
 *   <id>.v  encrypted file (chunked AES-256-GCM, master key), random 128-bit name
 * The 256-bit master key is random and never stored in the clear.
 */
class Profile(val dir: File, private val w: Wrapper) {
    companion object {
        const val ITER = 120_000
        private val idRe = Regex("^[0-9a-f]{32}$")
    }

    fun exists() = File(dir, "k.bin").exists()

    private class Rec(val iter: Int, val salt: ByteArray, val wp: ByteArray, val wk: ByteArray)

    private fun readRec(): Rec {
        val raw = w.open(File(dir, "k.bin").readBytes())
        val d = DataInputStream(ByteArrayInputStream(raw))
        if (d.readInt() != 1) throw TamperException("unknown key record")
        val iter = d.readInt()
        val salt = ByteArray(16).also { d.readFully(it) }
        val wp = ByteArray(d.readInt()).also { d.readFully(it) }
        val wk = ByteArray(d.readInt()).also { d.readFully(it) }
        return Rec(iter, salt, wp, wk)
    }

    private fun writeRec(r: Rec) {
        val b = ByteArrayOutputStream()
        DataOutputStream(b).apply {
            writeInt(1); writeInt(r.iter); write(r.salt)
            writeInt(r.wp.size); write(r.wp); writeInt(r.wk.size); write(r.wk)
        }
        atomicWrite(File(dir, "k.bin"), w.seal(b.toByteArray()))
    }

    /** Creates the vault with a fresh random master key; returns it. */
    fun create(pin: String, recovery: Boolean): ByteArray {
        dir.mkdirs()
        val master = Crypto.randomBytes(32)
        val salt = Crypto.randomBytes(16)
        val k = Crypto.kdf(pin, salt, ITER)
        writeRec(Rec(ITER, salt, Crypto.seal(k, master, "mk"), if (recovery) w.seal(master) else ByteArray(0)))
        Crypto.wipe(k)
        return master
    }

    /** Master key if [pin] is right, else null. Always spends the KDF time. */
    fun unlock(pin: String): ByteArray? {
        val r = readRec()
        val k = Crypto.kdf(pin, r.salt, r.iter)
        return try {
            Crypto.open(k, r.wp, "mk")
        } catch (e: TamperException) {
            null
        } finally {
            Crypto.wipe(k)
        }
    }

    fun unlockRecovery(): ByteArray? {
        val r = readRec()
        return if (r.wk.isEmpty()) null else w.open(r.wk)
    }

    /** Changes the PIN of an unlocked vault (new salt). */
    fun rewrap(master: ByteArray, pin: String) {
        val old = readRec()
        val salt = Crypto.randomBytes(16)
        val k = Crypto.kdf(pin, salt, ITER)
        writeRec(Rec(ITER, salt, Crypto.seal(k, master, "mk"), if (old.wk.isEmpty()) old.wk else w.seal(master)))
        Crypto.wipe(k)
    }

    // ---------- index ----------
    fun readIndex(master: ByteArray): String? {
        val f = File(dir, "i.bin")
        return if (f.exists()) String(Crypto.open(master, f.readBytes(), "idx"), Charsets.UTF_8) else null
    }

    fun writeIndex(master: ByteArray, json: String) =
        atomicWrite(File(dir, "i.bin"), Crypto.seal(master, json.toByteArray(Charsets.UTF_8), "idx"))

    // ---------- files ----------
    fun blob(id: String): File {
        require(idRe.matches(id)) { "bad id" }
        return File(dir, "$id.v")
    }

    fun open(master: ByteArray, id: String) = Crypto.Blob(blob(id), master)

    /** Encrypts [input] into <id>.v, re-reads and verifies it (and [expectHash] if given) before it becomes visible. */
    fun importStream(master: ByteArray, input: InputStream, id: String, expectHash: String? = null): BlobMeta {
        dir.mkdirs()
        val dest = blob(id)
        val tmp = File(dir, "$id.v.tmp")
        try {
            val (hash, size) = FileOutputStream(tmp).use { fos ->
                val r = Crypto.encrypt(input, fos, master)
                fos.fd.sync()
                r
            }
            if (expectHash != null && hash != expectHash) throw IOException("hash mismatch")
            Crypto.Blob(tmp, master).use { b ->
                if (b.size != size || b.hash() != hash) throw IOException("verification of the private copy failed")
            }
            if (!tmp.renameTo(dest)) throw IOException("rename failed")
            return BlobMeta(hash, size)
        } catch (e: Throwable) {
            tmp.delete()
            throw e
        }
    }

    fun deleteBlob(id: String) {
        blob(id).delete()
    }

    /** Removes files not in [valid] and stray temp files. */
    fun sweep(valid: Set<String>) {
        dir.listFiles()?.forEach { f ->
            val n = f.name
            if (n.endsWith(".tmp")) f.delete()
            else if (n.endsWith(".v") && n.removeSuffix(".v") !in valid) f.delete()
        }
    }

    fun wipeFiles() {
        dir.listFiles()?.forEach { f -> if (f.name.endsWith(".v") || f.name.endsWith(".tmp") || f.name == "i.bin") Crypto.secureDelete(f) }
    }

    fun destroy() {
        dir.listFiles()?.forEach { Crypto.secureDelete(it) }
        dir.delete()
    }
}

/** Failed-PIN counter, escalating lockout, and the intruder log (times of wrong PINs). Sealed by the Keystore. */
class Guard(private val file: File, private val w: Wrapper) {
    class State(var fails: Int, var lockUntil: Long, val times: MutableList<Long>)

    private fun load(): State {
        if (!file.exists()) return State(0, 0L, mutableListOf())
        val d = DataInputStream(ByteArrayInputStream(w.open(file.readBytes())))
        val f = d.readInt()
        val l = d.readLong()
        val n = d.readInt()
        val t = MutableList(n) { d.readLong() }
        return State(f, l, t)
    }

    private fun save(s: State) {
        val b = ByteArrayOutputStream()
        DataOutputStream(b).apply {
            writeInt(s.fails); writeLong(s.lockUntil); writeInt(s.times.size); s.times.forEach { writeLong(it) }
        }
        atomicWrite(file, w.seal(b.toByteArray()))
    }

    @Synchronized
    fun lockLeftMs(now: Long): Long = maxOf(0L, load().lockUntil - now)

    @Synchronized
    fun success() {
        val s = load()
        if (s.fails != 0 || s.lockUntil != 0L) {
            s.fails = 0; s.lockUntil = 0L
            save(s)
        }
    }

    /** Records a wrong PIN. Returns (lockMs, triesLeft). */
    @Synchronized
    fun failure(now: Long): Pair<Long, Int> {
        val s = load()
        s.fails++
        s.times.add(now)
        while (s.times.size > 200) s.times.removeAt(0)
        var lock = 0L
        if (s.fails >= 5) {
            lock = minOf(30_000L * (1L shl minOf(s.fails - 5, 7)), 3_600_000L)
            s.lockUntil = now + lock
        }
        save(s)
        return Pair(lock, maxOf(0, 5 - s.fails))
    }

    @Synchronized
    fun log(): Pair<Int, List<Long>> {
        val s = load()
        return Pair(s.times.size, s.times.toList())
    }

    @Synchronized
    fun clearLog() {
        val s = load()
        s.times.clear()
        save(s)
    }
}

/** The previous (v1) on-disk format, read only to migrate: AES-256-CTR blobs, GCM index, Keystore-wrapped key. */
class Legacy(val dir: File, private val w: Wrapper) {
    fun present(): Boolean = File(dir, "idx.bin").exists() || File(dir, "mk.bin").exists()
    fun hasPin(): Boolean = File(dir, "pin.bin").exists()
    fun pinRecord(): ByteArray = w.open(File(dir, "pin.bin").readBytes())

    fun masterKey(): ByteArray = w.open(File(dir, "mk.bin").readBytes())

    fun readIndex(mk: ByteArray): String? {
        val f = File(dir, "idx.bin")
        if (!f.exists()) return null
        val blob = f.readBytes()
        val c = Cipher.getInstance("AES/GCM/NoPadding")
        c.init(Cipher.DECRYPT_MODE, SecretKeySpec(mk, "AES"), javax.crypto.spec.GCMParameterSpec(128, blob, 0, 12))
        return String(c.doFinal(blob, 12, blob.size - 12), Charsets.UTF_8)
    }

    fun blobFile(id: String) = File(dir, "$id.b")

    fun openBlob(mk: ByteArray, id: String): InputStream {
        val fis = FileInputStream(blobFile(id))
        try {
            val iv = ByteArray(16)
            var r = 0
            while (r < 16) {
                val n = fis.read(iv, r, 16 - r)
                if (n < 0) throw IOException("truncated blob")
                r += n
            }
            val c = Cipher.getInstance("AES/CTR/NoPadding")
            c.init(Cipher.DECRYPT_MODE, SecretKeySpec(mk, "AES"), IvParameterSpec(iv))
            return CipherInputStream(fis, c)
        } catch (e: Throwable) {
            fis.close()
            throw e
        }
    }

    /**
     * Copies one legacy file into [p] and verifies the new copy (decrypt + SHA-256, and the legacy hash when known).
     * The old file is NOT touched here: it is removed by [finish], which the caller runs only after the new index is
     * durably saved, so an interruption at any point leaves the old data intact. Idempotent / resumable.
     */
    fun migrateBlob(mk: ByteArray, p: Profile, master: ByteArray, id: String, expectHash: String?): Boolean {
        if (p.blob(id).exists()) return true // already copied and verified (the file only becomes visible after verification)
        if (!blobFile(id).exists()) return false
        return try {
            openBlob(mk, id).use { p.importStream(master, it, id, expectHash?.takeIf { h -> h.length == 64 }) }
            true
        } catch (e: IOException) {
            false
        }
    }

    /** Removes everything left of the old format (after every file was migrated). Keeps cfg.bin (settings). */
    fun finish() {
        dir.listFiles()?.forEach { f ->
            val n = f.name
            if (n.endsWith(".b") || n.endsWith(".t") || n == "idx.bin" || n == "mk.bin" || n == "pin.bin" || n.endsWith(".tmp")) f.delete()
        }
    }
}
