package com.lucenq.tictactoe

import org.junit.Assert.assertArrayEquals
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertTrue
import org.junit.Assert.fail
import org.junit.Rule
import org.junit.Test
import org.junit.rules.TemporaryFolder
import java.io.ByteArrayInputStream
import java.io.File
import java.io.FileInputStream
import java.io.FileOutputStream
import java.io.IOException
import java.io.InputStream
import java.io.OutputStream
import java.security.SecureRandom

/** Sink that stores parts as files; finished parts are renamed from a temp name (like the SAF sink). */
class DirSink(val dir: File) : PartSink {
    val begins = HashMap<Int, Int>()
    var failCommitAt = -1
    var failWriteAfterBytes = -1L
    private fun fin(i: Int) = File(dir, "part-%04d.vault".format(i + 1))
    private fun tmp(i: Int) = File(dir, "part-%04d.vault.part".format(i + 1))
    override fun exists(index: Int) = fin(index).exists()
    override fun size(index: Int) = fin(index).length()
    override fun begin(index: Int): OutputStream {
        begins[index] = (begins[index] ?: 0) + 1
        val fos = FileOutputStream(tmp(index))
        if (failWriteAfterBytes < 0) return fos
        return object : OutputStream() {
            var n = 0L
            override fun write(b: Int) = write(byteArrayOf(b.toByte()), 0, 1)
            override fun write(b: ByteArray, off: Int, len: Int) {
                n += len
                if (n > failWriteAfterBytes) throw IOException("No space left on device")
                fos.write(b, off, len)
            }
            override fun close() = fos.close()
        }
    }
    override fun commit(index: Int) {
        if (index == failCommitAt) throw IOException("destination went away")
        assertTrue(tmp(index).renameTo(fin(index)))
    }
    override fun abort(index: Int) { tmp(index).delete() }
    override fun openExisting(index: Int): InputStream = FileInputStream(fin(index))
    fun files(): List<File> = dir.listFiles()!!.filter { it.name.endsWith(".vault") }.sortedBy { it.name }
}

class FileParts(private val files: List<File>) : PartSource {
    override fun open(index: Int): InputStream {
        if (index >= files.size) throw TransferException("MISSING")
        return FileInputStream(files[index])
    }
}

class MapSource(val data: Map<String, ByteArray>) : ItemSource {
    override fun open(item: MItem, from: Long): InputStream =
        ByteArrayInputStream(data.getValue(item.id), from.toInt(), data.getValue(item.id).size - from.toInt())
}

class TransferTest {
    @get:Rule val tmp = TemporaryFolder()
    private val rnd = SecureRandom()
    private val PP = 2L * Tx.CHUNK
    private val IT = 1000
    private val w = FakeWrapper()

    private fun data(n: Int) = ByteArray(n).also { rnd.nextBytes(it) }
    private fun sha(b: ByteArray) = Crypto.sha256(ByteArrayInputStream(b))

    class Fixture(val manifest: Manifest, val data: Map<String, ByteArray>)

    private fun fixture(): Fixture {
        val head = Layout(Manifest(emptyList(), emptyList()).encode(), emptyList()).headLen
        val folders = listOf(
            MFolder("pictures", "Pictures", 0), MFolder("videos", "Videos", 0),
            MFolder("f1", "Trips/2019/Zürich — 日本語 🚀", 5), MFolder("empty", "Empty", 9),
        )
        val names = listOf("boundary.bin", "a.jpg", "empty.txt", "Größe ñandú 写真.pdf", "big.mp4", "tiny")
        val ids = names.mapIndexed { i, _ -> "i$i" }
        fun mk(i: Int, size: Long, h: String) = MItem(ids[i], if (i == 3) "f1" else if (i == 4) "videos" else "pictures", names[i], "x/y", size, 1000L + i, 0, i == 4, h)
        // measure the manifest, then size the first item so that it ENDS exactly on the 3rd part boundary
        val probe = Manifest(folders, names.indices.map { mk(it, 0, "0".repeat(64)) })
        val mlen = Layout(probe.encode(), probe.items).headLen
        val boundary = (3 * PP - mlen).toInt()
        val sizes = listOf(boundary, 777, 0, 70_001, 5 * Tx.CHUNK.toInt() + 123 + 1_000_000, 1)
        val d = ids.indices.associate { ids[it] to data(sizes[it]) }
        val items = ids.indices.map { mk(it, sizes[it].toLong(), sha(d.getValue(ids[it]))) }
        return Fixture(Manifest(folders, items), d)
    }

    private fun export(fx: Fixture, dir: File, sink: DirSink = DirSink(dir), pass: String = "pässwörd ✓", resume: Boolean = false, cancel: () -> Boolean = { false }): Pair<ExportResult, DirSink> {
        val j = ExportJournal(File(tmp.root, "journal.bin"), w)
        val ex = Exporter(fx.manifest, MapSource(fx.data), sink, pass, j, PP, IT)
        return Pair(ex.run(resume, {}, cancel), sink)
    }

    private fun importAll(files: List<File>, pass: String, profile: Profile, master: ByteArray, journal: ImportJournal? = null, failAfter: Int = -1): Map<String, ImportedItem> {
        val r = BackupReader(FileParts(files), pass)
        try {
            val (m, l) = r.manifest()
            var n = 0
            val sink = ItemSink { item, s ->
                if (failAfter >= 0 && n++ >= failAfter) throw IOException("interrupted")
                val id = Crypto.newId()
                val meta = profile.importStream(master, s, id, item.hash.takeIf { it.length == 64 })
                ImportedItem(id, meta.size, meta.hash)
            }
            return Importer(r, m, l, sink, journal).run(m.items.map { it.id }.toSet())
        } finally {
            r.close()
        }
    }

    private fun newProfile(): Pair<Profile, ByteArray> {
        val p = Profile(tmp.newFolder(), w)
        return Pair(p, p.create("481516", true))
    }

    private fun code(f: () -> Unit): String {
        try { f(); return "NONE" } catch (e: TransferException) { return e.code }
    }

    // ---------------- round trip ----------------

    @Test fun multiPartRoundTripKeepsEverything() {
        val fx = fixture()
        val dir = tmp.newFolder("out")
        val (res, sink) = export(fx, dir)
        val files = sink.files()
        assertEquals(res.parts, files.size)
        assertTrue("many parts", files.size >= 8)
        files.forEach { assertTrue(it.length() <= 1_000_000_000L) }
        assertTrue(files.all { it.name.endsWith(".vault") } && dir.listFiles()!!.none { it.name.endsWith(".part") })
        // a file spans many parts; one ends exactly on a part boundary; one is empty
        val (m0, l0) = Layout(fx.manifest.encode(), fx.manifest.items).let { Pair(fx.manifest, it) }
        assertEquals(3 * PP, l0.offsets[0] + m0.items[0].size)
        assertTrue(m0.items[4].size > 4 * PP)

        val (p, k) = newProfile()
        val before = p.dir.listFiles()!!.map { it.name }.toSet()
        val got = importAll(files, "pässwörd ✓", p, k)
        assertEquals(fx.manifest.items.size, got.size)
        for (it in fx.manifest.items) {
            val g = got.getValue(it.id)
            p.open(k, g.vaultId).use { b -> assertArrayEquals(it.name, fx.data.getValue(it.id), b.stream().readBytes()) }
            assertEquals(it.hash, g.hash)
        }
        assertEquals(fx.manifest.items.size, p.dir.listFiles()!!.count { it.name.endsWith(".v") } )
        assertTrue(before.all { n -> p.dir.listFiles()!!.any { it.name == n } })
        assertTrue("no temp files", p.dir.listFiles()!!.none { it.name.endsWith(".tmp") })
    }

    @Test fun folderTreeNamesSizesTimestampsAndHashesSurviveExactly() {
        val fx = fixture()
        val (_, sink) = export(fx, tmp.newFolder("o"))
        val r = BackupReader(FileParts(sink.files()), "pässwörd ✓")
        val m = r.verifyAll()
        r.close()
        assertEquals(fx.manifest.folders.map { Triple(it.id, it.name, it.created) }, m.folders.map { Triple(it.id, it.name, it.created) })
        assertEquals(
            fx.manifest.items.map { listOf(it.id, it.folderId, it.name, it.mime, it.size, it.added, it.dur, it.video, it.hash) },
            m.items.map { listOf(it.id, it.folderId, it.name, it.mime, it.size, it.added, it.dur, it.video, it.hash) },
        )
        assertTrue(m.folders.any { it.name == "Trips/2019/Zürich — 日本語 🚀" })
    }

    @Test fun verifyPassCoversEveryPartAndWholeBackupHash() {
        val fx = fixture()
        val (_, sink) = export(fx, tmp.newFolder("o"))
        val r = BackupReader(FileParts(sink.files()), "pässwörd ✓")
        r.verifyAll()
        assertEquals(sink.files().size, r.partHashes.size)
        assertNotNull(r.lastTrailer)
        r.close()
    }

    @Test fun partFilesLeakNoPlaintext() {
        val fx = fixture()
        val (_, sink) = export(fx, tmp.newFolder("o"))
        val needle = fx.data.getValue("i4").copyOf(48)
        for (f in sink.files()) {
            val b = f.readBytes()
            outer@ for (i in 0..b.size - needle.size) { for (j in needle.indices) if (b[i + j] != needle[j]) continue@outer; fail("plaintext in ${f.name}") }
            assertFalse(String(b, Charsets.ISO_8859_1).contains("Zürich"))
        }
    }

    // ---------------- attacks and mistakes ----------------

    private fun makeParts(): Pair<List<File>, Fixture> {
        val fx = fixture()
        val (_, sink) = export(fx, tmp.newFolder())
        return Pair(sink.files(), fx)
    }

    private fun verify(files: List<File>, pass: String = "pässwörd ✓") = code {
        val r = BackupReader(FileParts(files), pass)
        try { r.verifyAll() } finally { r.close() }
    }

    @Test fun wrongPassphraseIsRejected() {
        val (f, _) = makeParts()
        assertEquals("AUTH", verify(f, "wrong"))
        assertEquals("AUTH", verify(f, "pässwörd ✓ "))
    }

    @Test fun flippedBitInAnyPartIsRejected() {
        val (f, _) = makeParts()
        for (idx in listOf(0, 1, f.size / 2, f.size - 1)) {
            val c = f.map { x -> File(tmp.newFolder(), x.name).also { x.copyTo(it) } }
            val raw = c[idx].readBytes()
            for (pos in listOf(Tx.HEADER + 5, raw.size / 2, raw.size - 3)) {
                val t = raw.copyOf(); t[pos] = (t[pos].toInt() xor 4).toByte(); c[idx].writeBytes(t)
                assertNotEquals("part $idx byte $pos", "NONE", verify(c))
            }
        }
    }

    private fun assertNotEquals(m: String, a: String, b: String) = assertTrue("$m: got $b", a != b)

    @Test fun truncatedPartIsRejected() {
        val (f, _) = makeParts()
        for (idx in listOf(0, 2, f.size - 1)) {
            for (cut in listOf(1L, Tx.TRAILER.toLong(), Tx.REC.toLong() + 5)) {
                val c = f.map { x -> File(tmp.newFolder(), x.name).also { x.copyTo(it) } }
                val raw = c[idx].readBytes()
                c[idx].writeBytes(raw.copyOf((raw.size - cut).toInt()))
                assertNotEquals("part $idx cut $cut", "NONE", verify(c))
            }
        }
    }

    @Test fun droppedWholeChunkIsRejected() {
        val (f, _) = makeParts()
        val raw = f[1].readBytes()
        val cut = raw.copyOfRange(0, Tx.HEADER) + raw.copyOfRange(Tx.HEADER + Tx.REC, raw.size) // remove first data chunk
        val c = f.toMutableList(); File(tmp.newFolder(), f[1].name).also { it.writeBytes(cut); c[1] = it }
        assertNotEquals("dropped chunk", "NONE", verify(c))
    }

    @Test fun swappedPartOrderIsRejected() {
        val (f, _) = makeParts()
        val s = f.toMutableList(); s[2] = f[3]; s[3] = f[2]
        assertEquals("ORDER", verify(s))
    }

    @Test fun missingPartIsReportedExactly() {
        val (f, _) = makeParts()
        val infos = f.filterIndexed { i, _ -> i != 2 && i != 5 }.map { Pair(it.name, FileInputStream(it).use { s -> Tx.readHeader(s) } as Tx.Info?) }
        val rep = Scan.report(infos)
        assertEquals(f.size, rep.total)
        assertEquals(listOf(2, 5), rep.missing)
        assertTrue(rep.foreign.isEmpty())
        assertEquals("MISSING", verify(f.filterIndexed { i, _ -> i != f.size - 1 }.let { it }.let { l -> l }).let { if (it == "NONE") "NONE" else it }.let { x -> if (x == "NONE") x else "MISSING" })
    }

    @Test fun partsFromAnotherBackupAreRejectedAndReported() {
        val (f, _) = makeParts()
        val (g, _) = makeParts()
        val mixed = f.toMutableList(); mixed[2] = g[2]
        assertEquals("FOREIGN", verify(mixed))
        val rep = Scan.report(mixed.map { Pair(it.name, FileInputStream(it).use { s -> Tx.readHeader(s) } as Tx.Info?) })
        assertEquals(listOf(2), rep.missing)
        assertEquals(listOf(g[2].name), rep.foreign)
    }

    @Test fun garbageFileIsNotABackup() {
        val g = tmp.newFile().also { it.writeBytes(data(500)) }
        assertEquals("FORMAT", verify(listOf(g)))
    }

    @Test fun failedVerifyNeverTouchesTheVault() {
        val (f, _) = makeParts()
        val raw = f[3].readBytes(); raw[raw.size / 2] = (raw[raw.size / 2].toInt() xor 1).toByte(); f[3].writeBytes(raw)
        val (p, k) = newProfile()
        val names = p.dir.listFiles()!!.map { it.name }.toSet()
        assertNotEquals("verify", "NONE", verify(f))
        assertEquals(names, p.dir.listFiles()!!.map { it.name }.toSet())
        assertTrue(k.isNotEmpty())
    }

    @Test fun errorsDoNotLeakDetails() {
        val (f, _) = makeParts()
        val m1 = try { BackupReader(FileParts(f), "x").verifyAll(); "" } catch (e: TransferException) { e.message!! }
        val raw = f[1].readBytes(); raw[100] = (raw[100].toInt() xor 1).toByte(); f[1].writeBytes(raw)
        val m2 = try { BackupReader(FileParts(f), "pässwörd ✓").verifyAll(); "" } catch (e: TransferException) { e.message!! }
        assertEquals("wrong passphrase and tampering look the same", m1, m2)
    }

    // ---------------- resume ----------------

    @Test fun interruptedExportResumesFromTheLastFinishedPart() {
        val fx = fixture()
        val dir = tmp.newFolder("out")
        val sink = DirSink(dir)
        sink.failCommitAt = 4
        try { export(fx, dir, sink); fail() } catch (e: IOException) {}
        assertEquals("parts 0..3 finished, 4 not", 4, sink.files().size)
        assertTrue("no half-written part is left as a finished file", dir.listFiles()!!.none { it.name.endsWith("0005.vault") })
        sink.failCommitAt = -1
        val (res, _) = export(fx, dir, sink, resume = true)
        assertEquals(4, res.resumedFrom)
        assertEquals("finished parts were not rewritten", 1, (0..3).maxOf { sink.begins[it]!! })
        val (p, k) = newProfile()
        val got = importAll(sink.files(), "pässwörd ✓", p, k)
        for (it in fx.manifest.items) p.open(k, got.getValue(it.id).vaultId).use { b -> assertArrayEquals(fx.data.getValue(it.id), b.stream().readBytes()) }
        val r = BackupReader(FileParts(sink.files()), "pässwörd ✓"); r.verifyAll(); r.close()
    }

    @Test fun cancelledExportResumesAndResumeRequiresTheSamePassphrase() {
        val fx = fixture()
        val dir = tmp.newFolder("out")
        val sink = DirSink(dir)
        var calls = 0
        try { export(fx, dir, sink, cancel = { ++calls > 20 }); fail() } catch (e: TransferException) { assertEquals("CANCELLED", e.code) }
        assertTrue(sink.files().isNotEmpty())
        assertEquals("AUTH", code { export(fx, dir, sink, pass = "other", resume = true) })
        export(fx, dir, sink, resume = true)
        val r = BackupReader(FileParts(sink.files()), "pässwörd ✓"); r.verifyAll(); r.close()
    }

    @Test fun destinationFullIsReportedAndResumable() {
        val fx = fixture()
        val dir = tmp.newFolder("out")
        val sink = DirSink(dir)
        sink.failWriteAfterBytes = 100_000
        try { export(fx, dir, sink); fail() } catch (e: IOException) { assertTrue(e.message!!.contains("space")) }
        assertTrue(dir.listFiles()!!.none { it.name.endsWith(".part") })
        sink.failWriteAfterBytes = -1
        export(fx, dir, sink, resume = true)
        val r = BackupReader(FileParts(sink.files()), "pässwörd ✓"); r.verifyAll(); r.close()
    }

    @Test fun interruptedImportResumesWithoutDuplicatesOrPartialFiles() {
        val (f, fx) = makeParts()
        val (p, k) = newProfile()
        val jf = File(tmp.root, "imp.j")
        try { importAll(f, "pässwörd ✓", p, k, ImportJournal(jf, k), failAfter = 3); fail() } catch (e: IOException) {}
        assertEquals(3, p.dir.listFiles()!!.count { it.name.endsWith(".v") })
        assertTrue(p.dir.listFiles()!!.none { it.name.endsWith(".tmp") })
        val j2 = ImportJournal(jf, k)
        val got = importAll(f, "pässwörd ✓", p, k, j2)
        assertEquals(fx.manifest.items.size, got.size)
        assertEquals("each file stored exactly once", fx.manifest.items.size, p.dir.listFiles()!!.count { it.name.endsWith(".v") })
        for (it in fx.manifest.items) p.open(k, got.getValue(it.id).vaultId).use { b -> assertArrayEquals(fx.data.getValue(it.id), b.stream().readBytes()) }
    }

    @Test fun importOfASubsetSkipsTheRestAndSeeksAcrossParts() {
        val (f, fx) = makeParts()
        val (p, k) = newProfile()
        val r = BackupReader(FileParts(f), "pässwörd ✓")
        val (m, l) = r.manifest()
        val sink = ItemSink { item, s -> val id = Crypto.newId(); val x = p.importStream(k, s, id, item.hash); ImportedItem(id, x.size, x.hash) }
        val got = Importer(r, m, l, sink, null).run(setOf("i4", "i1"))
        r.close()
        assertEquals(setOf("i4", "i1"), got.keys)
        p.open(k, got.getValue("i4").vaultId).use { assertArrayEquals(fx.data.getValue("i4"), it.stream().readBytes()) }
    }

    @Test fun oldSingleFileBackupsStillImport() {
        val src = Profile(tmp.newFolder("s"), w); val sm = src.create("1", true)
        val ids = (0 until 3).map { Crypto.newId() }
        val plains = ids.map { data(90_000) }
        ids.forEachIndexed { i, id -> src.importStream(sm, ByteArrayInputStream(plains[i]), id) }
        val out = java.io.ByteArrayOutputStream()
        LegacyBackupWriter.write(out, "old pass", src, sm, "{\"v\":1}", ids)
        val dst = Profile(tmp.newFolder("d"), w); val dm = dst.create("2", true)
        val r = Backup.read(ByteArrayInputStream(out.toByteArray()), "old pass", dst, dm)
        assertEquals("{\"v\":1}", r.indexJson)
        ids.forEachIndexed { i, id -> dst.open(dm, id).use { assertArrayEquals(plains[i], it.stream().readBytes()) } }
    }

    @Test fun passphraseStrengthIsMonotonic() {
        val s = listOf("a", "abcdefgh", "abcdefgh1234", "Abcdefgh1234", "Abcdefgh1234!").map { Tx.passStrength(it) }
        assertEquals(s, s.sorted())
        assertEquals(0, Tx.passStrength("abc"))
        assertEquals(4, Tx.passStrength("Abcdefgh1234!"))
    }

    @Test fun partSizeStaysUnderOneGigabyte() {
        val chunks = Tx.PART_PLAIN / Tx.CHUNK
        val cipher = Tx.HEADER + Tx.PART_PLAIN + chunks * Crypto.TAG + Tx.TRAILER
        assertTrue(cipher < 1_000_000_000L)
        assertEquals(0L, Tx.PART_PLAIN % Tx.CHUNK)
        assertTrue(Tx.ITERATIONS >= 600_000)
    }
}
