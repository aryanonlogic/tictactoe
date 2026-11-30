package com.lucenq.tictactoe

import android.net.Uri
import androidx.media3.common.C
import androidx.media3.common.util.UnstableApi
import androidx.media3.datasource.BaseDataSource
import androidx.media3.datasource.DataSpec
import java.io.IOException

/** Lets ExoPlayer stream and seek a vault file (vault://<id>) by decrypting chunks on the fly. Nothing is written to disk. */
@androidx.annotation.OptIn(UnstableApi::class)
class EncryptedDataSource : BaseDataSource(false) {
    private var blob: Crypto.Blob? = null
    private var currentUri: Uri? = null
    private var pos = 0L
    private var remaining = 0L
    private var opened = false

    override fun open(dataSpec: DataSpec): Long {
        currentUri = dataSpec.uri
        transferInitializing(dataSpec)
        val id = dataSpec.uri.host ?: throw IOException("bad vault uri")
        val b = try {
            Vaults.profile.open(Vaults.key(), id)
        } catch (e: Exception) {
            throw IOException(e)
        }
        blob = b
        if (dataSpec.position > b.size) throw IOException("position out of range")
        pos = dataSpec.position
        val available = b.size - pos
        remaining = if (dataSpec.length != C.LENGTH_UNSET.toLong()) minOf(dataSpec.length, available) else available
        opened = true
        transferStarted(dataSpec)
        return remaining
    }

    override fun read(buffer: ByteArray, offset: Int, length: Int): Int {
        if (length == 0) return 0
        if (remaining == 0L) return C.RESULT_END_OF_INPUT
        val toRead = if (remaining < length) remaining.toInt() else length
        val n = try {
            blob!!.readAt(pos, buffer, offset, toRead)
        } catch (e: TamperException) {
            throw IOException(e)
        }
        if (n <= 0) return C.RESULT_END_OF_INPUT
        pos += n
        remaining -= n
        bytesTransferred(n)
        return n
    }

    override fun getUri(): Uri? = currentUri

    override fun close() {
        try {
            blob?.close()
        } finally {
            blob = null
            if (opened) {
                opened = false
                transferEnded()
            }
        }
    }
}
