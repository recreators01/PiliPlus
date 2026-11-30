package com.example.piliplus.media3

import android.content.Context
import android.os.Handler
import androidx.media3.common.Format
import androidx.media3.common.MimeTypes
import androidx.media3.common.util.UnstableApi
import androidx.media3.exoplayer.DefaultRenderersFactory
import androidx.media3.exoplayer.Renderer
import androidx.media3.exoplayer.audio.AudioRendererEventListener
import androidx.media3.exoplayer.audio.AudioSink
import androidx.media3.exoplayer.audio.MediaCodecAudioRenderer
import androidx.media3.exoplayer.mediacodec.MediaCodecInfo
import androidx.media3.exoplayer.mediacodec.MediaCodecSelector

private const val MIN_FLAC_INPUT_SIZE_BYTES = 128 * 1024

@UnstableApi
internal class PiliRenderersFactory(context: Context) : DefaultRenderersFactory(context) {
    override fun buildAudioRenderers(
        context: Context,
        extensionRendererMode: Int,
        mediaCodecSelector: MediaCodecSelector,
        enableDecoderFallback: Boolean,
        audioSink: AudioSink,
        eventHandler: Handler,
        eventListener: AudioRendererEventListener,
        renderers: ArrayList<Renderer>,
    ) {
        val audioRenderer = object : MediaCodecAudioRenderer(
            context,
            getCodecAdapterFactory(),
            mediaCodecSelector,
            enableDecoderFallback,
            eventHandler,
            eventListener,
            audioSink,
        ) {
            override fun getCodecMaxInputSize(
                codecInfo: MediaCodecInfo,
                format: Format,
                streamFormats: Array<out Format>,
            ): Int {
                val size = super.getCodecMaxInputSize(codecInfo, format, streamFormats)
                // fMP4 can omit the maximum frame size. Hi-Res FLAC frames can exceed
                // the Android FLAC decoder's default 32 KiB input buffer.
                return if (format.sampleMimeType == MimeTypes.AUDIO_FLAC) {
                    size.coerceAtLeast(MIN_FLAC_INPUT_SIZE_BYTES)
                } else {
                    size
                }
            }
        }
        renderers.add(audioRenderer)
    }
}
