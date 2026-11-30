package com.lucenq.tictactoe

import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test
import java.io.File
import java.io.FileInputStream
import java.io.FileOutputStream
import java.io.InputStream
import java.io.OutputStream
import java.util.concurrent.ConcurrentHashMap
import java.util.concurrent.CountDownLatch
import java.util.concurrent.Semaphore
import kotlin.concurrent.thread

/** Deterministic pseudo-random bytes (byte i depends only on i), so any offset can be produced without storing anything. */
class Synth(private val size: Long, private val seed: Long) {
    private fun mix(x0: Long): Long {
        var x = x0 + seed * -0x61c8864680b583ebL
        x = (x xor (x ushr 30)) * -0x40a7b892e31b1a47L
        x = (x xor (x ushr 27)) * -0x6b2fb644ecceee15L
        return x xor (x ushr 31)
    }

    fun open(from: Long): InputStream = object : InputStream() {
        var p = from
        override fun read(): Int = throw UnsupportedOperationException()
        override fun read(b: ByteArray, off: Int, len: Int): Int {
            if (p >= size) return -1
            val n = minOf(len.toLong(), size - p).toInt()
            var i = 0
            while (i < n) {
                val w = mix((p + i) ushr 3)
                val sh = (((p + i) and 7).toInt()) * 8
                b[off + i] = (w ushr sh).toByte()
                i++
            }
            p += n
            return n
        }
    }
}

/**
 * Proves the pipeline is constant-memory: a 9 GB logical file is exported and imported through real part files while the
 * JVM runs with a 64 MB heap (tool/kotlin_test.sh starts this class with -Xmx64m). Parts are consumed and deleted as the
 * importer advances, so neither the file nor a part is ever held in memory (or fully on disk).
 */
class ScaleTest {
    @Test fun nineGigabyteFileStreamsThroughExportAndImportWithBoundedMemory() {
        val maxHeap = Runtime.getRuntime().maxMemory()
        assertTrue("run with -Xmx64m (heap was ${maxHeap shr 20} MB)", maxHeap <= 256L * 1024 * 1024)
        val size = 9L * 1024 * 1024 * 1024
        val big = Synth(size, 42)
        val expect = Crypto.sha256(big.open(0))
        val small = ByteArray(1234) { it.toByte() }
        val items = listOf(
            MItem("small", "pictures", "small.bin", "x/y", small.size.toLong(), 1, 0, false, Crypto.sha256(small.inputStream())),
            MItem("big", "pictures", "nine-gigabytes.bin", "x/y", size, 2, 0, false, expect),
        )
        val manifest = Manifest(listOf(MFolder("pictures", "Pictures", 0)), items)
        val src = ItemSource { it, from -> if (it.id == "small") small.inputStream().also { s -> s.skip(from) } else big.open(from) }

        val dir = File(System.getProperty("java.io.tmpdir"), "ttt-scale-${System.nanoTime()}").also { it.mkdirs() }
        val pp = 256L * Tx.CHUNK // 16 MiB parts: ~576 parts
        val committed = ConcurrentHashMap<Int, CountDownLatch>()
        fun latch(i: Int) = committed.getOrPut(i) { CountDownLatch(1) }
        val window = Semaphore(3) // export may run at most 3 parts ahead of the importer
        var maxOnDisk = 0
        val sink = object : PartSink {
            fun f(i: Int) = File(dir, "p$i")
            override fun exists(index: Int) = false
            override fun size(index: Int) = f(index).length()
            override fun begin(index: Int): OutputStream { window.acquire(); return FileOutputStream(File(dir, "t$index")) }
            override fun commit(index: Int) {
                File(dir, "t$index").renameTo(f(index))
                maxOnDisk = maxOf(maxOnDisk, dir.listFiles()!!.size)
                latch(index).countDown()
            }
            override fun abort(index: Int) { File(dir, "t$index").delete() }
            override fun openExisting(index: Int): InputStream = FileInputStream(f(index))
        }
        val journal = ExportJournal(File(dir, "journal"), FakeWrapper())
        var exportErr: Throwable? = null
        val exporter = thread {
            try { Exporter(manifest, src, sink, "scale", journal, pp, 1000).run(false) } catch (t: Throwable) { exportErr = t }
        }
        var bytesHashed = 0L
        val parts = PartSource { i ->
            val l = latch(i)
            while (!l.await(1, java.util.concurrent.TimeUnit.SECONDS)) if (exportErr != null) throw TransferException("EXPORT")
            if (i >= 2) { File(dir, "p${i - 2}").delete(); if (i - 2 >= 0) window.release() }
            FileInputStream(File(dir, "p$i"))
        }
        val reader = BackupReader(parts, "scale")
        val (m, l) = reader.manifest()
        val hashSink = ItemSink { item, s ->
            val md = java.security.MessageDigest.getInstance("SHA-256")
            val buf = ByteArray(65536)
            var n = 0L
            while (true) { val k = s.read(buf); if (k < 0) break; md.update(buf, 0, k); n += k }
            bytesHashed += n
            assertEquals(item.size, n)
            assertEquals("hash of ${item.name}", item.hash, Crypto.toHex(md.digest()))
            ImportedItem(item.id, n, item.hash)
        }
        val res = Importer(reader, m, l, hashSink, null).run(m.items.map { it.id }.toSet())
        reader.close()
        exporter.join()
        assertEquals(null, exportErr)
        assertEquals(2, res.size)
        assertEquals(size + small.size, bytesHashed)
        assertTrue("never more than a few parts on disk (was $maxOnDisk)", maxOnDisk <= 12)
        dir.deleteRecursively()
    }
}
