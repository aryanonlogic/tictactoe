package com.lucenq.tictactoe

import org.junit.Assert.assertArrayEquals
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Assert.fail
import org.junit.Rule
import org.junit.Test
import org.junit.rules.TemporaryFolder
import java.io.ByteArrayInputStream
import java.io.ByteArrayOutputStream
import java.io.File
import java.security.SecureRandom
import javax.crypto.Cipher
import javax.crypto.spec.IvParameterSpec
import javax.crypto.spec.SecretKeySpec

/** Software stand-in for the Android Keystore wrapper. */
class FakeWrapper : Wrapper {
    private val k = ByteArray(32) { 7 }
    override fun seal(plain: ByteArray) = Crypto.seal(k, plain, "ks")
    override fun open(blob: ByteArray) = Crypto.open(k, blob, "ks")
}

class VaultCoreTest {
    @get:Rule val tmp = TemporaryFolder()
    private val key = ByteArray(32) { it.toByte() }
    private val rnd = SecureRandom()

    private fun data(n: Int) = ByteArray(n).also { rnd.nextBytes(it) }

    private fun enc(plain: ByteArray, k: ByteArray = key): ByteArray {
        val o = ByteArrayOutputStream()
        Crypto.encrypt(ByteArrayInputStream(plain), o, k)
        return o.toByteArray()
    }

    private fun fileOf(b: ByteArray): File = tmp.newFile().also { it.writeBytes(b) }

    // ---------------- crypto round trip ----------------

    @Test fun roundTripAllBoundarySizes() {
        for (n in listOf(0, 1, 15, 16, 17, Crypto.CHUNK - 1, Crypto.CHUNK, Crypto.CHUNK + 1, 3 * Crypto.CHUNK, 3 * Crypto.CHUNK + 5)) {
            val p = data(n)
            val c = enc(p)
            val chunks = maxOf(1, (n + Crypto.CHUNK - 1) / Crypto.CHUNK)
            assertEquals("ciphertext length for $n", Crypto.HEADER + chunks * Crypto.TAG + n, c.size)
            // sequential reader
            assertArrayEquals("reader $n", p, Crypto.Reader(ByteArrayInputStream(c), key).readBytes())
            // random access blob
            Crypto.Blob(fileOf(c), key).use { b ->
                assertEquals(n.toLong(), b.size)
                assertArrayEquals("blob $n", p, b.stream().readBytes())
                if (n > 40) {
                    assertArrayEquals(p.copyOfRange(n - 20, n), b.stream(n - 20L).readNBytes(20))
                    assertEquals(Crypto.sha256(ByteArrayInputStream(p)), b.hash())
                }
            }
        }
    }

    @Test fun randomAccessAcrossChunkBoundary() {
        val p = data(Crypto.CHUNK * 2 + 1000)
        Crypto.Blob(fileOf(enc(p)), key).use { b ->
            val got = b.stream(Crypto.CHUNK - 10L).readNBytes(50)
            assertArrayEquals(p.copyOfRange(Crypto.CHUNK - 10, Crypto.CHUNK + 40), got)
        }
    }

    @Test fun twoEncryptionsOfSameDataDiffer() {
        val p = data(1000)
        assertFalse(enc(p).contentEquals(enc(p)))
    }

    // ---------------- tamper rejection ----------------

    private fun assertRejected(c: ByteArray, k: ByteArray = key) {
        try {
            Crypto.Reader(ByteArrayInputStream(c), k).readBytes()
            fail("reader accepted tampered data")
        } catch (e: TamperException) {
        }
        try {
            Crypto.Blob(fileOf(c), k).use { it.stream().readBytes() }
            fail("blob accepted tampered data")
        } catch (e: TamperException) {
        }
    }

    @Test fun flippedBitIsRejected() {
        val c = enc(data(Crypto.CHUNK * 2 + 10))
        for (pos in listOf(Crypto.HEADER + 3, Crypto.HEADER + Crypto.REC + 9, c.size - 1)) {
            val t = c.copyOf(); t[pos] = (t[pos].toInt() xor 1).toByte()
            assertRejected(t)
        }
    }

    @Test fun wrongKeyIsRejected() = assertRejected(enc(data(5000)), ByteArray(32) { 9 })

    @Test fun truncationIsRejected() {
        val c = enc(data(Crypto.CHUNK * 3))
        assertRejected(c.copyOf(c.size - Crypto.REC))        // whole last chunk dropped
        assertRejected(c.copyOf(c.size - 5))                  // partial chunk
    }

    @Test fun reorderedAndDuplicatedChunksAreRejected() {
        val c = enc(data(Crypto.CHUNK * 3 + 7))
        fun rec(i: Int) = c.copyOfRange(Crypto.HEADER + i * Crypto.REC, minOf(c.size, Crypto.HEADER + (i + 1) * Crypto.REC))
        val h = c.copyOf(Crypto.HEADER)
        assertRejected(h + rec(1) + rec(0) + rec(2) + rec(3))
        assertRejected(h + rec(0) + rec(0) + rec(1) + rec(2) + rec(3))
        assertRejected(c + rec(0))                            // appended chunk
    }

    @Test fun sealedRecordsRejectTamperAndWrongAad() {
        val s = Crypto.seal(key, "hello".toByteArray(), "idx")
        assertArrayEquals("hello".toByteArray(), Crypto.open(key, s, "idx"))
        try { Crypto.open(key, s, "other"); fail() } catch (e: TamperException) {}
        val t = s.copyOf(); t[20] = (t[20].toInt() xor 1).toByte()
        try { Crypto.open(key, t, "idx"); fail() } catch (e: TamperException) {}
    }

    // ---------------- profile: keys, index, no plaintext on disk ----------------

    @Test fun pinUnlocksAndWrongPinDoesNot() {
        val p = Profile(tmp.newFolder("real"), FakeWrapper())
        val m = p.create("481516", true)
        assertArrayEquals(m, p.unlock("481516"))
        assertNull(p.unlock("000000"))
        assertArrayEquals(m, p.unlockRecovery())
        p.rewrap(m, "246810")
        assertNull(p.unlock("481516"))
        assertArrayEquals(m, p.unlock("246810"))
        assertArrayEquals("recovery slot survives a PIN change", m, p.unlockRecovery())
    }

    @Test fun masterKeyIsNeverOnDiskInTheClear() {
        val dir = tmp.newFolder("real")
        val p = Profile(dir, FakeWrapper())
        val m = p.create("481516", true)
        p.writeIndex(m, """{"items":[{"name":"SECRET-NAME.jpg"}]}""")
        val all = dir.listFiles()!!.map { it.readBytes() }
        for (b in all) {
            assertFalse(indexOf(b, m) >= 0)
            assertFalse(indexOf(b, "SECRET-NAME".toByteArray()) >= 0)
        }
    }

    @Test fun decoyHasItsOwnKeyAndNoRecoverySlot() {
        val w = FakeWrapper()
        val real = Profile(tmp.newFolder("real"), w)
        val decoy = Profile(tmp.newFolder("decoy"), w)
        val rm = real.create("111222", true)
        val dm = decoy.create("333444", false)
        assertFalse(rm.contentEquals(dm))
        assertNull(real.unlock("333444"))
        assertNull(decoy.unlock("111222"))
        assertNull(decoy.unlockRecovery())
        real.writeIndex(rm, "real-index")
        decoy.writeIndex(dm, "decoy-index")
        assertEquals("decoy-index", decoy.readIndex(dm))
        try { decoy.readIndex(rm); fail("decoy opened with the real key") } catch (e: TamperException) {}
    }

    @Test fun tamperedIndexAndKeyRecordAreDetected() {
        val dir = tmp.newFolder("real")
        val p = Profile(dir, FakeWrapper())
        val m = p.create("481516", true)
        p.writeIndex(m, "{}")
        val i = File(dir, "i.bin"); val b = i.readBytes(); b[b.size - 3] = (b[b.size - 3].toInt() xor 1).toByte(); i.writeBytes(b)
        try { p.readIndex(m); fail() } catch (e: TamperException) {}
        val k = File(dir, "k.bin"); val kb = k.readBytes(); kb[kb.size - 2] = (kb[kb.size - 2].toInt() xor 1).toByte(); k.writeBytes(kb)
        try { p.unlock("481516"); fail() } catch (e: TamperException) {}
    }

    @Test fun importedFilesLeaveNoPlaintextAndTempIsGone() {
        val dir = tmp.newFolder("real")
        val p = Profile(dir, FakeWrapper())
        val m = p.create("481516", true)
        val marker = "TOP-SECRET-PLAINTEXT-MARKER-0123456789".toByteArray()
        val plain = marker + data(100_000) + marker
        val meta = p.importStream(m, ByteArrayInputStream(plain), "a".repeat(32))
        assertEquals(plain.size.toLong(), meta.size)
        assertEquals(Crypto.sha256(ByteArrayInputStream(plain)), meta.hash)
        assertFalse(File(dir, "a".repeat(32) + ".v.tmp").exists())
        for (f in dir.listFiles()!!) assertFalse("plaintext found in ${f.name}", indexOf(f.readBytes(), marker) >= 0)
        p.open(m, "a".repeat(32)).use { assertArrayEquals(plain, it.stream().readBytes()) }
        // a hash mismatch must leave nothing behind
        try { p.importStream(m, ByteArrayInputStream(plain), "b".repeat(32), "0".repeat(64)); fail() } catch (e: java.io.IOException) {}
        assertFalse(File(dir, "b".repeat(32) + ".v").exists())
        assertFalse(File(dir, "b".repeat(32) + ".v.tmp").exists())
    }

    @Test fun secureDeleteOverwritesAndRemoves() {
        val f = tmp.newFile()
        f.writeBytes(ByteArray(200_000) { 0x55 })
        val keep = RandomAccessFileProbe(f)
        Crypto.secureDelete(f)
        assertFalse(f.exists())
        assertTrue(keep.wasZeroed)
    }

    /** Opens the file before deletion; on Linux the data stays readable through the handle until closed. */
    private class RandomAccessFileProbe(f: File) {
        private val raf = java.io.RandomAccessFile(f, "r")
        val wasZeroed: Boolean get() {
            raf.seek(0)
            val b = ByteArray(200_000); raf.readFully(b); raf.close()
            return b.all { it == 0.toByte() }
        }
    }

    @Test fun sweepRemovesOrphansAndTempFiles() {
        val dir = tmp.newFolder("real")
        val p = Profile(dir, FakeWrapper())
        val m = p.create("481516", true)
        p.importStream(m, ByteArrayInputStream(data(10)), "1".repeat(32))
        p.importStream(m, ByteArrayInputStream(data(10)), "2".repeat(32))
        File(dir, "x.v.tmp").writeText("t")
        p.sweep(setOf("1".repeat(32)))
        assertTrue(File(dir, "1".repeat(32) + ".v").exists())
        assertFalse(File(dir, "2".repeat(32) + ".v").exists())
        assertFalse(File(dir, "x.v.tmp").exists())
        assertTrue(File(dir, "k.bin").exists())
    }

    // ---------------- lockout / intruder log ----------------

    @Test fun guardLocksOutAndLogsIntruders() {
        val g = Guard(File(tmp.root, "g.bin"), FakeWrapper())
        var r = Pair(0L, 0)
        for (i in 1..4) { r = g.failure(1000L * i); assertEquals(0L, r.first) }
        assertEquals(1, r.second)
        r = g.failure(5000)
        assertEquals(30_000L, r.first)
        assertEquals(25_000L, g.lockLeftMs(10_000))
        val (n, times) = g.log()
        assertEquals(5, n); assertEquals(5000L, times.last())
        g.success()
        assertEquals(0L, g.lockLeftMs(10_000))
        assertEquals("the log survives a successful unlock", 5, g.log().first)
        g.clearLog()
        assertEquals(0, g.log().first)
    }

    // ---------------- migration of the previous on-disk format ----------------

    private fun legacyBlob(mk: ByteArray, plain: ByteArray): ByteArray {
        val iv = ByteArray(16).also { rnd.nextBytes(it) }
        val c = Cipher.getInstance("AES/CTR/NoPadding")
        c.init(Cipher.ENCRYPT_MODE, SecretKeySpec(mk, "AES"), IvParameterSpec(iv))
        return iv + c.doFinal(plain)
    }

    @Test fun existingLegacyFilesSurviveMigration() {
        val w = FakeWrapper()
        val ldir = tmp.newFolder("v")
        val mk = data(32)
        File(ldir, "mk.bin").writeBytes(w.seal(mk))
        val files = (0 until 4).associate { Crypto.newId() to data(if (it == 0) 0 else 50_000 * it + 3) }
        val index = StringBuilder("{\"items\":[")
        for ((id, p) in files) {
            File(ldir, "$id.b").writeBytes(legacyBlob(mk, p))
            File(ldir, "$id.t").writeBytes(data(20))
        }
        val iv = data(12)
        val c = Cipher.getInstance("AES/GCM/NoPadding")
        c.init(Cipher.ENCRYPT_MODE, SecretKeySpec(mk, "AES"), javax.crypto.spec.GCMParameterSpec(128, iv))
        File(ldir, "idx.bin").writeBytes(iv + c.doFinal("{\"legacy\":true}".toByteArray()))
        File(ldir, "cfg.bin").writeBytes(w.seal("settings".toByteArray()))

        val legacy = Legacy(ldir, w)
        assertTrue(legacy.present())
        val lmk = legacy.masterKey()
        assertEquals("{\"legacy\":true}", legacy.readIndex(lmk))

        val real = Profile(tmp.newFolder("real"), w)
        val master = real.create("481516", true)
        var interrupted = 0
        for ((id, p) in files) {
            val hash = Crypto.sha256(ByteArrayInputStream(p))
            assertTrue(legacy.migrateBlob(lmk, real, master, id, hash))
            interrupted++
            if (interrupted == 2) {
                // simulate a crash + restart half way: running the step again must be harmless
                assertTrue(legacy.migrateBlob(lmk, real, master, id, hash))
            }
            assertTrue("old blob stays until the new index is saved", File(ldir, "$id.b").exists())
        }
        for ((id, p) in files) real.open(master, id).use { assertArrayEquals(p, it.stream().readBytes()) }
        legacy.finish() // the caller runs this only after the new index is durable
        assertFalse(legacy.present())
        assertTrue("settings are kept", File(ldir, "cfg.bin").exists())
        assertEquals(0, ldir.listFiles()!!.count { it.name.endsWith(".b") || it.name.endsWith(".t") })
    }

    @Test fun migrationKeepsOldFileWhenHashDoesNotMatch() {
        val w = FakeWrapper()
        val ldir = tmp.newFolder("v")
        val mk = data(32)
        File(ldir, "mk.bin").writeBytes(w.seal(mk))
        val id = Crypto.newId()
        File(ldir, "$id.b").writeBytes(legacyBlob(mk, data(1000)))
        val legacy = Legacy(ldir, w)
        val real = Profile(tmp.newFolder("real"), w)
        val master = real.create("481516", true)
        assertFalse(legacy.migrateBlob(legacy.masterKey(), real, master, id, "f".repeat(64)))
        assertTrue("the old file must stay when verification fails", File(ldir, "$id.b").exists())
        assertFalse("no half-copied file", File(real.dir, "$id.v.tmp").exists())
        assertFalse(real.blob(id).exists())
    }

    // ---------------- encrypted backup ----------------

    @Test fun backupRoundTripWrongPassphraseAndTamper() {
        val w = FakeWrapper()
        val src = Profile(tmp.newFolder("src"), w)
        val sm = src.create("111222", true)
        val ids = (0 until 3).map { Crypto.newId() }
        val plains = ids.map { data(70_000 + it.hashCode() % 50) }
        ids.forEachIndexed { i, id -> src.importStream(sm, ByteArrayInputStream(plains[i]), id) }
        val out = ByteArrayOutputStream()
        LegacyBackupWriter.write(out, "correct horse", src, sm, "{\"index\":1}", ids)
        val bytes = out.toByteArray()

        val dst = Profile(tmp.newFolder("dst"), w)
        val dm = dst.create("333444", true)
        val r = Backup.read(ByteArrayInputStream(bytes), "correct horse", dst, dm)
        assertEquals("{\"index\":1}", r.indexJson)
        ids.forEachIndexed { i, id ->
            assertEquals(Crypto.sha256(ByteArrayInputStream(plains[i])), r.hashes[id])
            dst.open(dm, id).use { assertArrayEquals(plains[i], it.stream().readBytes()) }
        }
        // re-importing skips what is already there
        assertEquals(ids.toSet(), Backup.read(ByteArrayInputStream(bytes), "correct horse", dst, dm).skipped.toSet())

        val dst2 = Profile(tmp.newFolder("dst2"), w); val d2 = dst2.create("1", true)
        try { Backup.read(ByteArrayInputStream(bytes), "wrong", dst2, d2); fail() } catch (e: TamperException) {}
        val t = bytes.copyOf(); t[t.size / 2] = (t[t.size / 2].toInt() xor 1).toByte()
        try { Backup.read(ByteArrayInputStream(t), "correct horse", dst2, d2); fail() } catch (e: TamperException) {}
        try { Backup.read(ByteArrayInputStream(bytes.copyOf(bytes.size - 100)), "correct horse", dst2, d2); fail() } catch (e: TamperException) {}
        assertEquals("a failed restore leaves no half-written plaintext", 0, dst2.dir.listFiles()!!.count { it.name.endsWith(".tmp") })
        assertFalse("backup file holds no plaintext", indexOf(bytes, plains[0].copyOf(64)) >= 0)
    }

    // ---------------- panic detector ----------------

    @Test fun panicDetectorFiresOnShakeAndFaceDownOnly() {
        val d = PanicDetector()
        // phone resting upright: never
        var t = 0L
        repeat(200) { assertFalse(d.feed(t, 0.2f, 9.7f, 0.5f)); t += 20 }
        // three hard shakes within a second
        assertFalse(d.feed(t, 30f, 0f, 0f)); t += 150
        assertFalse(d.feed(t, -30f, 0f, 0f)); t += 150
        assertTrue(d.feed(t, 30f, 0f, 0f))
        // cooldown
        t += 100
        assertFalse(d.feed(t, 30f, 0f, 0f))
        // face down for 600 ms
        t += 3000
        var fired = false
        repeat(40) { if (d.feed(t, 0.1f, 0.2f, -9.8f)) fired = true; t += 20 }
        assertTrue(fired)
        // briefly face-down (a flip) does not fire
        val d2 = PanicDetector(); var t2 = 0L; var f2 = false
        repeat(10) { if (d2.feed(t2, 0f, 0f, -9.8f)) f2 = true; t2 += 20 }
        repeat(20) { if (d2.feed(t2, 0f, 9.8f, 0f)) f2 = true; t2 += 20 }
        assertFalse(f2)
    }

    private fun indexOf(h: ByteArray, n: ByteArray): Int {
        outer@ for (i in 0..h.size - n.size) {
            for (j in n.indices) if (h[i + j] != n[j]) continue@outer
            return i
        }
        return -1
    }
}
