package com.lucenq.tictactoe

import java.io.DataOutputStream
import java.io.OutputStream

/** Test-only copy of the OLD single-file backup writer ("TVB1"), to prove the new import still reads those files. */
object LegacyBackupWriter {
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
}
