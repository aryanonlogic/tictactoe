package com.lucenq.tictactoe

import android.content.Context
import android.graphics.Color
import android.view.View
import androidx.media3.common.MediaItem
import androidx.media3.common.util.UnstableApi
import androidx.media3.datasource.DataSource
import androidx.media3.exoplayer.DefaultRenderersFactory
import androidx.media3.exoplayer.ExoPlayer
import androidx.media3.extractor.DefaultExtractorsFactory
import androidx.media3.extractor.Extractor
import androidx.media3.extractor.ExtractorsFactory
import androidx.media3.extractor.avi.AviExtractor
import androidx.media3.exoplayer.source.ProgressiveMediaSource
import androidx.media3.ui.AspectRatioFrameLayout
import androidx.media3.ui.PlayerView
import io.flutter.plugin.common.StandardMessageCodec
import io.flutter.plugin.platform.PlatformView
import io.flutter.plugin.platform.PlatformViewFactory

@androidx.annotation.OptIn(UnstableApi::class)
class VideoViewFactory : PlatformViewFactory(StandardMessageCodec.INSTANCE) {

    companion object {
        private val players = ArrayList<ExoPlayer>()

        /**
         * Every container Media3 can read: MP4/MOV/3GP/M4V (incl. fragmented), WebM/MKV, FLV, TS/PS, Ogg, AVI
         * (AviExtractor is not in the default list, so it is appended), MPEG audio/AMR/WAV/FLAC/ADTS.
         * Constant-bitrate seeking keeps seeking usable for files without an index (some AVI/TS/MP3).
         */
        private val extractors = ExtractorsFactory {
            val base = DefaultExtractorsFactory()
                .setConstantBitrateSeekingEnabled(true)
                .createExtractors()
            arrayOf<Extractor>(*base, AviExtractor())
        }
        fun pauseAll() {
            players.forEach { it.pause() }
        }
    }

    override fun create(context: Context?, viewId: Int, args: Any?): PlatformView {
        val ctx = context!!
        val id = (args as Map<*, *>)["id"] as String
        // Hardware MediaCodec decoders first (H.264/HEVC/VP9/AV1 on Pixel); if one fails to initialise, fall back to
        // the next decoder (e.g. software) instead of failing playback. No extension (software-only) renderers.
        val renderers = DefaultRenderersFactory(ctx)
            .setExtensionRendererMode(DefaultRenderersFactory.EXTENSION_RENDERER_MODE_OFF)
            .setEnableDecoderFallback(true)
        val exo = ExoPlayer.Builder(ctx, renderers)
            .setSeekBackIncrementMs(10_000)
            .setSeekForwardIncrementMs(10_000)
            .build()
        players.add(exo)

        val view = PlayerView(ctx)
        view.player = exo
        view.useController = true
        view.setShowNextButton(false)
        view.setShowPreviousButton(false)
        view.setShowRewindButton(true)
        view.setShowFastForwardButton(true)
        view.controllerShowTimeoutMs = 2500
        view.resizeMode = AspectRatioFrameLayout.RESIZE_MODE_FIT
        view.setBackgroundColor(Color.BLACK)
        view.setShutterBackgroundColor(Color.BLACK)

        val factory = DataSource.Factory { EncryptedDataSource() }
        val source = ProgressiveMediaSource.Factory(factory, extractors)
            .createMediaSource(MediaItem.fromUri("vault://$id"))
        exo.setMediaSource(source)
        exo.prepare()
        exo.playWhenReady = true

        return object : PlatformView {
            override fun getView(): View = view
            override fun dispose() {
                players.remove(exo)
                view.player = null
                exo.release()
            }
        }
    }
}
