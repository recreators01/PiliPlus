package com.example.piliplus.media3

import android.content.Context
import android.content.pm.ApplicationInfo
import android.graphics.Bitmap
import android.graphics.Color
import android.graphics.Rect
import android.media.MediaMetadataRetriever
import android.net.Uri
import android.os.Handler
import android.os.HandlerThread
import android.os.Looper
import android.os.SystemClock
import android.util.Log
import android.view.PixelCopy
import android.view.Surface
import android.view.SurfaceControl
import android.view.SurfaceHolder
import android.view.SurfaceView
import android.view.View
import android.widget.FrameLayout
import androidx.media3.common.AudioAttributes
import androidx.media3.common.C
import androidx.media3.common.Format
import androidx.media3.common.MediaItem
import androidx.media3.common.MediaLibraryInfo
import androidx.media3.common.MimeTypes
import androidx.media3.common.PlaybackException
import androidx.media3.common.Player
import androidx.media3.common.Timeline
import androidx.media3.common.text.CueGroup
import androidx.media3.common.util.UnstableApi
import androidx.media3.common.util.Util
import androidx.media3.datasource.DataSourceInputStream
import androidx.media3.datasource.DataSpec
import androidx.media3.datasource.DefaultDataSource
import androidx.media3.datasource.DefaultHttpDataSource
import androidx.media3.exoplayer.DecoderReuseEvaluation
import androidx.media3.exoplayer.DefaultLoadControl
import androidx.media3.exoplayer.DefaultRenderersFactory
import androidx.media3.exoplayer.ExoPlayer
import androidx.media3.exoplayer.analytics.AnalyticsListener
import androidx.media3.exoplayer.mediacodec.MediaCodecInfo
import androidx.media3.exoplayer.mediacodec.MediaCodecSelector
import androidx.media3.exoplayer.source.ConcatenatingMediaSource
import androidx.media3.exoplayer.source.DefaultMediaSourceFactory
import androidx.media3.exoplayer.source.MediaSource
import androidx.media3.exoplayer.source.MergingMediaSource
import io.flutter.embedding.engine.plugins.FlutterPlugin
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.EventChannel
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import io.flutter.plugin.common.StandardMessageCodec
import io.flutter.plugin.platform.PlatformView
import io.flutter.plugin.platform.PlatformViewFactory
import java.io.ByteArrayOutputStream
import java.io.File
import java.util.concurrent.Future
import java.util.concurrent.ScheduledThreadPoolExecutor
import kotlin.math.ceil
import kotlin.math.roundToInt

@UnstableApi
class Media3PlayerPlugin : FlutterPlugin, MethodChannel.MethodCallHandler {
    private lateinit var context: Context
    private lateinit var messenger: BinaryMessenger
    private lateinit var channel: MethodChannel
    private val mainHandler = Handler(Looper.getMainLooper())
    private val sessions = mutableMapOf<Int, PlayerSession>()

    override fun onAttachedToEngine(binding: FlutterPlugin.FlutterPluginBinding) {
        context = binding.applicationContext
        messenger = binding.binaryMessenger
        channel = MethodChannel(messenger, "com.example.piliplus/media3")
        channel.setMethodCallHandler(this)
        binding.platformViewRegistry.registerViewFactory(
            "com.example.piliplus/media3/video",
            object : PlatformViewFactory(StandardMessageCodec.INSTANCE) {
                override fun create(context: Context, viewId: Int, args: Any?): PlatformView {
                    val playerId = ((args as? Map<*, *>)?.get("playerId") as Number).toInt()
                    val session = sessions[playerId]
                    val view = VideoOutputView(context, viewId)
                    session?.attachVideoView(view)
                    return object : PlatformView {
                        override fun getView() = view
                        override fun dispose() {
                            session?.detachVideoView(view)
                        }
                    }
                }
            },
        )
    }

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        try {
            when (call.method) {
                "create" -> create(call, result)
                "open" -> withSession(call, result) { it.open(call.argumentsMap()) }
                "play" -> withSession(call, result) { it.play() }
                "pause" -> withSession(call, result) { it.pause() }
                "seek" -> withSession(call, result) {
                    it.seek(call.argumentsMap().int("positionMs", 0).toLong())
                }
                "setRate" -> withSession(call, result) {
                    it.setRate(call.argumentsMap().double("rate", 1.0).toFloat())
                }
                "setVolume" -> withSession(call, result) {
                    it.setVolume(call.argumentsMap().double("volume", 1.0).toFloat())
                }
                "setMirror" -> withSession(call, result) {
                    val args = call.argumentsMap()
                    it.setMirror(args.boolean("flipX", false), args.boolean("flipY", false))
                }
                "setSubtitle" -> withSession(call, result, autoReply = false) {
                    it.setSubtitle(call.argumentsMap(), result)
                }
                "clearSubtitle" -> withSession(call, result) { it.clearSubtitle() }
                "screenshot" -> withSession(call, result, autoReply = false) { it.screenshot(result) }
                "captureVideoFrame" -> {
                    val args = call.argumentsMap()
                    val session = sessions[args.int("id", -1)]
                    if (session == null) {
                        result.success(null)
                    } else {
                        session.captureVideoFrame(args.int("viewId", -1), result)
                    }
                }
                "inspect" -> withSession(call, result, autoReply = false) { result.success(it.inspect()) }
                "dispose" -> dispose(call, result)
                else -> result.notImplemented()
            }
        } catch (error: Throwable) {
            result.error("MEDIA3_ERROR", error.message ?: error.javaClass.simpleName, null)
        }
    }

    private fun create(call: MethodCall, result: MethodChannel.Result) {
        val args = call.argumentsMap()
        val id = args.int("id", -1)
        require(id >= 0) { "A positive player id is required" }
        // A Flutter hot restart resets the Dart-side player id sequence while
        // the native engine remains alive. Replace a stale session with the
        // same id instead of failing every subsequent create call.
        sessions.remove(id)?.dispose()

        val session = PlayerSession(
            id = id,
            context = context,
            mainHandler = mainHandler,
            videoEnabled = args.boolean("videoEnabled", true),
            hardwareDecoding = args.boolean("hardwareDecoding", true),
            bufferConfig = args.map("bufferConfig"),
        )
        sessions[id] = session
        val eventChannel = EventChannel(messenger, "com.example.piliplus/media3/$id/events")
        session.eventChannel = eventChannel
        eventChannel.setStreamHandler(session)
        result.success(null)
    }

    private fun dispose(call: MethodCall, result: MethodChannel.Result) {
        val id = call.argumentsMap().int("id", -1)
        sessions.remove(id)?.dispose()
        result.success(null)
    }

    private inline fun withSession(
        call: MethodCall,
        result: MethodChannel.Result,
        autoReply: Boolean = true,
        action: (PlayerSession) -> Unit,
    ) {
        val id = call.argumentsMap().int("id", -1)
        val session = sessions[id]
        if (session == null) {
            result.error("PLAYER_NOT_FOUND", "Media3 player $id does not exist", null)
            return
        }
        action(session)
        if (autoReply) {
            result.success(null)
        }
    }

    override fun onDetachedFromEngine(binding: FlutterPlugin.FlutterPluginBinding) {
        sessions.values.forEach(PlayerSession::dispose)
        sessions.clear()
        channel.setMethodCallHandler(null)
    }

}

private class VideoOutputView(context: Context, val platformId: Int) :
    FrameLayout(context), SurfaceHolder.Callback {
    private val video = SurfaceView(context).apply { setZOrderMediaOverlay(true) }
    private var layer: SurfaceControl? = null
    private val bufferBounds = Rect()
    var output: Surface? = null
        private set
    var onSurfaceChanged: ((Surface?) -> Unit)? = null
    var mirror = SurfaceControl.BUFFER_TRANSFORM_IDENTITY
        set(value) {
            if (field == value) return
            field = value
            updateGeometry()
        }
    private val shutter = View(context).apply { setBackgroundColor(Color.BLACK) }
    var generation = 0L
        private set
    private var awaitingFrameSinceMs = SystemClock.elapsedRealtime()
    val hasFrame get() = shutter.visibility == View.INVISIBLE
    var onFrameChanged: ((Boolean) -> Unit)? = null

    init {
        addView(video)
        addView(shutter)
        video.holder.addCallback(this)
    }

    fun cover() {
        generation++
        awaitingFrameSinceMs = SystemClock.elapsedRealtime()
        if (hasFrame) {
            shutter.visibility = View.VISIBLE
            onFrameChanged?.invoke(false)
        }
    }

    fun reveal(output: Any, renderTimeMs: Long) {
        val surface = this.output
        if (!hasFrame && surface === output && surface.isValid && renderTimeMs >= awaitingFrameSinceMs) {
            shutter.visibility = View.INVISIBLE
            onFrameChanged?.invoke(true)
        }
    }

    override fun surfaceCreated(holder: SurfaceHolder) = cover()
    override fun surfaceChanged(holder: SurfaceHolder, format: Int, width: Int, height: Int) {
        if (layer == null) {
            bufferBounds.set(0, 0, width, height)
            val control = SurfaceControl.Builder()
                .setName("PiliPlus video")
                .setParent(video.surfaceControl)
                .setBufferSize(width, height)
                .build()
            layer = control
            output = Surface(control)
            updateGeometry()
            onSurfaceChanged?.invoke(output)
        } else {
            updateGeometry()
        }
    }

    @Suppress("DEPRECATION")
    private fun updateGeometry() {
        val control = layer ?: return
        val bounds = video.holder.surfaceFrame
        val flipX = mirror and SurfaceControl.BUFFER_TRANSFORM_MIRROR_HORIZONTAL != 0
        val flipY = mirror and SurfaceControl.BUFFER_TRANSFORM_MIRROR_VERTICAL != 0
        // Geometry also flips a paused frame. MediaCodec replaces per-buffer transforms.
        // Anchor the reflected edges to the displayed size when the viewport is resized.
        SurfaceControl.Transaction().use { transaction ->
            transaction.setGeometry(control, bufferBounds, bounds, mirror)
                .setPosition(
                    control,
                    if (flipX) bounds.width().toFloat() else 0f,
                    if (flipY) bounds.height().toFloat() else 0f,
                )
                .setVisibility(control, true)
                .apply()
        }
    }

    override fun surfaceDestroyed(holder: SurfaceHolder) {
        cover()
        onSurfaceChanged?.invoke(null)
        output?.release()
        output = null
        layer?.let { control ->
            SurfaceControl.Transaction().use { it.reparent(control, null).apply() }
            control.release()
        }
        layer = null
    }
}

@UnstableApi
private class PlayerSession(
    val id: Int,
    private val context: Context,
    private val mainHandler: Handler,
    private val videoEnabled: Boolean,
    private val hardwareDecoding: Boolean,
    private val bufferConfig: Map<String, Any?>,
) : EventChannel.StreamHandler, Player.Listener, AnalyticsListener {
    var eventChannel: EventChannel? = null

    private var videoView: VideoOutputView? = null
    private var mirror = SurfaceControl.BUFFER_TRANSFORM_IDENTITY
    private var sourceGeneration = 0L
    private val exoPlayer: ExoPlayer
    private val debugLogging = (context.applicationInfo.flags and ApplicationInfo.FLAG_DEBUGGABLE) != 0
    private var eventSink: EventChannel.EventSink? = null
    private var disposed = false
    private var currentMedia: MediaArgs? = null
    private var activeSubtitle: ExternalSubtitle? = null
    private val subtitleExecutor = ScheduledThreadPoolExecutor(1).apply {
        removeOnCancelPolicy = true
    }
    private var subtitleLoad: Future<*>? = null
    @Volatile
    private var pendingSubtitleResult: MethodChannel.Result? = null
    private val subtitleWindow = Timeline.Window()
    private var videoDecoderName: String? = null
    private var audioDecoderName: String? = null
    private var lastCueText = ""
    private val subtitleTicker = Runnable { syncExternalSubtitle() }

    private val stateTicker = object : Runnable {
        override fun run() {
            if (disposed) return
            emitState()
            mainHandler.postDelayed(this, STATE_INTERVAL_MS)
        }
    }

    init {
        val renderersFactory = DefaultRenderersFactory(context)
            .setEnableDecoderFallback(true)
            .setExtensionRendererMode(DefaultRenderersFactory.EXTENSION_RENDERER_MODE_OFF)
            .setMediaCodecSelector { mimeType, secure, tunneling ->
                val decoders = MediaCodecSelector.DEFAULT.getDecoderInfos(mimeType, secure, tunneling)
                if (!MimeTypes.isVideo(mimeType)) {
                    decoders
                } else if (hardwareDecoding) {
                    decoders.sortedByDescending(MediaCodecInfo::hardwareAccelerated)
                } else {
                    decoders.filter(MediaCodecInfo::softwareOnly)
                }
            }

        val loadControlBuilder = DefaultLoadControl.Builder()
            .setPrioritizeTimeOverSizeThresholds(true)
        if (bufferConfig.isNotEmpty()) {
            val maxBufferMs = bufferConfig.int("maxBufferMs", 30_000)
            val minBufferMs = bufferConfig.int("minBufferMs", 15_000)
                .coerceAtMost(maxBufferMs)
            val playbackMs = bufferConfig.int("bufferForPlaybackMs", 500)
                .coerceAtMost(minBufferMs)
            val afterRebufferMs = bufferConfig.int("bufferForPlaybackAfterRebufferMs", 1_000)
                .coerceAtMost(minBufferMs)
            loadControlBuilder.setBufferDurationsMs(
                minBufferMs,
                maxBufferMs,
                playbackMs,
                afterRebufferMs,
            )
            loadControlBuilder.setBackBuffer(
                bufferConfig.int("backBufferMs", 0),
                false,
            )
        }

        exoPlayer = ExoPlayer.Builder(context, renderersFactory)
            .setLoadControl(loadControlBuilder.build())
            .setHandleAudioBecomingNoisy(true)
            .build()
            .apply {
                setAudioAttributes(
                    AudioAttributes.Builder()
                        .setUsage(C.USAGE_MEDIA)
                        .setContentType(C.AUDIO_CONTENT_TYPE_MOVIE)
                        .build(),
                    false,
                )
                addListener(this@PlayerSession)
                addAnalyticsListener(this@PlayerSession)
            }

        mainHandler.post(stateTicker)
    }

    fun attachVideoView(view: VideoOutputView) {
        if (videoEnabled && !disposed) {
            videoView?.let(::detachVideoView)
            videoView = view
            view.onFrameChanged = { ready -> emitSurfaceFrame(view.platformId, ready) }
            view.mirror = mirror
            view.onSurfaceChanged = exoPlayer::setVideoSurface
            exoPlayer.setVideoSurface(view.output)
        }
    }

    fun detachVideoView(view: VideoOutputView) {
        view.cover()
        view.onFrameChanged = null
        view.onSurfaceChanged = null
        view.visibility = View.INVISIBLE
        if (videoView === view) {
            exoPlayer.clearVideoSurface()
            videoView = null
        }
    }

    override fun onListen(arguments: Any?, events: EventChannel.EventSink?) {
        eventSink = events
        emitState()
        if (lastCueText.isNotEmpty()) {
            events?.success(mapOf("type" to "cues", "text" to lastCueText))
        }
        videoView?.let { emitSurfaceFrame(it.platformId, it.hasFrame) }
    }

    private fun emitSurfaceFrame(viewId: Int, ready: Boolean) {
        eventSink?.success(mapOf("type" to "surfaceFrame", "viewId" to viewId, "ready" to ready))
    }

    override fun onCancel(arguments: Any?) {
        eventSink = null
    }

    fun open(args: Map<String, Any?>) {
        val media = MediaArgs.from(args)
        if (currentMedia != null && args.boolean("keepPlaybackState", false)) {
            attachMedia(media)
            return
        }
        if (!args.boolean("keepSubtitle", false)) {
            val hadExternalSubtitle = activeSubtitle != null
            resetExternalSubtitle()
            if (hadExternalSubtitle) setEmbeddedSubtitleEnabled(true)
        }
        attachMedia(media, media.startPositionMs, false)
    }

    fun play() {
        exoPlayer.play()
        emitState()
    }

    fun pause() {
        exoPlayer.pause()
        emitState()
    }

    fun seek(positionMs: Long) {
        exoPlayer.seekTo(positionMs.coerceAtLeast(0))
        emitState()
    }

    fun setRate(rate: Float) {
        exoPlayer.setPlaybackSpeed(rate.coerceIn(0.25f, 4.0f))
        emitState()
    }

    fun setVolume(volume: Float) {
        exoPlayer.volume = volume.coerceIn(0f, 1f)
    }

    fun setMirror(flipX: Boolean, flipY: Boolean) {
        mirror = (if (flipX) SurfaceControl.BUFFER_TRANSFORM_MIRROR_HORIZONTAL else 0) or
            (if (flipY) SurfaceControl.BUFFER_TRANSFORM_MIRROR_VERTICAL else 0)
        videoView?.mirror = mirror
    }

    fun setSubtitle(args: Map<String, Any?>, result: MethodChannel.Result) {
        val media = currentMedia ?: throw IllegalStateException("No active media")
        val subtitle = SubtitleArgs.from(args)
        cancelSubtitleLoad()
        pendingSubtitleResult = result
        subtitleLoad = subtitleExecutor.submit {
            if (pendingSubtitleResult !== result) return@submit
            val loaded = runCatching {
                val bytes = readSubtitleBytes(media, subtitle)
                if (pendingSubtitleResult !== result) return@submit
                val format = Format.Builder()
                    .setSampleMimeType(subtitle.mimeType)
                    .setLanguage(subtitle.language)
                    .setLabel(subtitle.label)
                    .build()
                ExternalSubtitle.parse(format, bytes)
            }
            mainHandler.post {
                if (pendingSubtitleResult !== result) return@post
                pendingSubtitleResult = null
                subtitleLoad = null
                loaded.mapCatching { track ->
                    setEmbeddedSubtitleEnabled(false)
                    activeSubtitle = track
                    syncExternalSubtitle()
                }.fold(
                    onSuccess = { result.success(true) },
                    onFailure = { error ->
                        result.error("MEDIA3_ERROR", error.message ?: error.javaClass.simpleName, null)
                    },
                )
            }
        }
    }

    fun clearSubtitle() {
        setEmbeddedSubtitleEnabled(false)
        resetExternalSubtitle()
    }

    private fun setEmbeddedSubtitleEnabled(enabled: Boolean) {
        exoPlayer.trackSelectionParameters = exoPlayer.trackSelectionParameters.buildUpon()
            .setTrackTypeDisabled(C.TRACK_TYPE_TEXT, !enabled)
            .build()
    }

    private fun resetExternalSubtitle() {
        cancelSubtitleLoad()
        mainHandler.removeCallbacks(subtitleTicker)
        activeSubtitle = null
        emitCueText("")
    }

    private fun cancelSubtitleLoad() {
        val result = pendingSubtitleResult
        pendingSubtitleResult = null
        subtitleLoad?.cancel(true)
        subtitleLoad = null
        result?.success(false)
    }

    private fun syncExternalSubtitle() {
        mainHandler.removeCallbacks(subtitleTicker)
        val subtitle = activeSubtitle ?: return
        val state = exoPlayer.playbackState
        val timeline = exoPlayer.currentTimeline
        val windowIndex = exoPlayer.currentMediaItemIndex
        if (state == Player.STATE_IDLE || state == Player.STATE_ENDED ||
            windowIndex !in 0 until timeline.windowCount
        ) {
            emitCueText("")
            return
        }
        val positionUs = subtitlePositionUs(windowIndex, Util.msToUs(exoPlayer.currentPosition)) {
            timeline.getWindow(it, subtitleWindow).durationUs
        }
        if (positionUs == C.TIME_UNSET) {
            emitCueText("")
            return
        }
        emitCueText(subtitle.textAt(positionUs))
        if (!exoPlayer.isPlaying) return
        val nextTimeUs = subtitle.nextChangeTimeUs(positionUs) ?: return
        val speed = exoPlayer.playbackParameters.speed.toDouble()
        val delayMs = ceil((nextTimeUs - positionUs) / (1000 * speed)).toLong()
        mainHandler.postDelayed(subtitleTicker, delayMs.coerceAtLeast(1))
    }

    private fun attachMedia(
        media: MediaArgs,
        startPositionMs: Long = exoPlayer.currentPosition,
        play: Boolean = exoPlayer.playWhenReady,
    ) {
        val position = startPositionMs.coerceAtLeast(0)
        sourceGeneration++
        videoView?.cover()
        exoPlayer.setMediaSource(buildMediaSource(media), position)
        exoPlayer.prepare()
        exoPlayer.playWhenReady = play
        currentMedia = media
        emitState()
    }

    private fun dataSourceFactory(media: MediaArgs): DefaultDataSource.Factory {
        val httpFactory = DefaultHttpDataSource.Factory()
            .setUserAgent(media.userAgent ?: DEFAULT_USER_AGENT)
            .setAllowCrossProtocolRedirects(true)
            .setDefaultRequestProperties(media.headers)
        return DefaultDataSource.Factory(context, httpFactory)
    }

    private fun buildMediaSource(media: MediaArgs): MediaSource {
        val factory = DefaultMediaSourceFactory(dataSourceFactory(media))
        val videoUris = media.videoUris.ifEmpty { listOf(media.videoUri) }
        fun buildSingleSource(uri: String): MediaSource {
            val item = MediaItem.Builder().setUri(uri).setTag(sourceGeneration).build()
            return factory.createMediaSource(item)
        }
        if (videoUris.size > 1) {
            return ConcatenatingMediaSource(*videoUris.map(::buildSingleSource).toTypedArray())
        }
        val video = buildSingleSource(videoUris.first())
        val audioUri = media.audioUri?.takeIf { it.isNotBlank() } ?: return video
        return MergingMediaSource(true, true, video, buildSingleSource(audioUri))
    }

    private fun readSubtitleBytes(media: MediaArgs, subtitle: SubtitleArgs): ByteArray {
        if (!subtitle.text.isNullOrEmpty()) return subtitle.text.toByteArray(Charsets.UTF_8)
        val uri = if (subtitle.uri.startsWith("/")) {
            Uri.fromFile(File(subtitle.uri))
        } else {
            Uri.parse(subtitle.uri)
        }
        return DataSourceInputStream(dataSourceFactory(media).createDataSource(), DataSpec(uri))
            .use { it.readBytes() }
    }

    fun captureVideoFrame(viewId: Int, result: MethodChannel.Result) {
        val view = videoView
        if (view == null || view.platformId != viewId || !view.hasFrame) {
            result.success(null)
            return
        }
        val surface = view.output
        val width = view.width
        val height = view.height
        if (surface == null || !surface.isValid || width <= 0 || height <= 0) {
            result.success(null)
            return
        }
        val generation = view.generation
        var replied = false
        fun reply(bytes: ByteArray?) {
            if (replied) return
            replied = true
            result.success(bytes.takeIf { videoView === view && view.generation == generation })
        }
        val timeout = Runnable { reply(null) }
        mainHandler.postDelayed(timeout, FRAME_COPY_TIMEOUT_MS)
        val scale = (MAX_FRAME_EDGE.toDouble() / maxOf(width, height)).coerceAtMost(1.0)
        copyFrame(
            surface,
            (width * scale).roundToInt().coerceAtLeast(1),
            (height * scale).roundToInt().coerceAtLeast(1),
        ) { bytes ->
            mainHandler.removeCallbacks(timeout)
            reply(bytes)
        }
    }

    private fun copyFrame(
        surface: Surface,
        width: Int,
        height: Int,
        complete: (ByteArray?) -> Unit,
    ) {
        val worker = HandlerThread("Media3FrameCopy").apply { start() }
        val handler = Handler(worker.looper)
        handler.post {
            val bitmap = Bitmap.createBitmap(width, height, Bitmap.Config.ARGB_8888)
            fun finish(bytes: ByteArray?) {
                bitmap.recycle()
                worker.quitSafely()
                mainHandler.post { complete(bytes) }
            }
            try {
                PixelCopy.request(surface, bitmap, { status ->
                    if (status != PixelCopy.SUCCESS) {
                        finish(null)
                        return@request
                    }
                    val stream = ByteArrayOutputStream()
                    try {
                        val encoded = bitmap.compress(Bitmap.CompressFormat.JPEG, 90, stream)
                        finish(if (encoded) stream.toByteArray() else null)
                    } catch (_: RuntimeException) {
                        finish(null)
                    }
                }, handler)
            } catch (_: RuntimeException) {
                // The holder may have been destroyed between the validity check and the copy.
                finish(null)
            }
        }
    }

    fun screenshot(result: MethodChannel.Result) {
        val media = currentMedia
        if (media == null) {
            result.error("NO_MEDIA", "There is no active media to capture", null)
            return
        }
        val positionMs = exoPlayer.currentPosition.coerceAtLeast(0)
        Thread {
            try {
                val retriever = MediaMetadataRetriever()
                try {
                    if (media.videoUri.isLocalUri()) {
                        retriever.setDataSource(media.videoUri.toLocalPath())
                    } else {
                        val headers = media.headers.toMutableMap()
                        media.userAgent?.let { headers["User-Agent"] = it }
                        retriever.setDataSource(media.videoUri, headers)
                    }
                    val bitmap = retriever.getFrameAtTime(
                        positionMs * 1_000,
                        MediaMetadataRetriever.OPTION_CLOSEST,
                    ) ?: throw IllegalStateException("No video frame is available")
                    val output = ByteArrayOutputStream()
                    check(bitmap.compress(Bitmap.CompressFormat.PNG, 100, output)) {
                        "Failed to encode screenshot"
                    }
                    bitmap.recycle()
                    mainHandler.post { result.success(output.toByteArray()) }
                } finally {
                    retriever.release()
                }
            } catch (error: Throwable) {
                mainHandler.post {
                    result.error(
                        "SCREENSHOT_FAILED",
                        error.message ?: error.javaClass.simpleName,
                        null,
                    )
                }
            }
        }.start()
    }

    fun inspect(): Map<String, Any?> {
        val tracks = mutableListOf<Map<String, Any?>>()
        exoPlayer.currentTracks.groups.forEach { group ->
            for (index in 0 until group.length) {
                val format = group.getTrackFormat(index)
                tracks += mapOf(
                    "type" to trackTypeName(group.type),
                    "selected" to group.isTrackSelected(index),
                    "supported" to group.isTrackSupported(index),
                    "label" to format.label,
                    "language" to format.language,
                    "mimeType" to format.sampleMimeType,
                    "codecs" to format.codecs,
                    "bitrate" to format.bitrate,
                    "width" to format.width,
                    "height" to format.height,
                    "frameRate" to format.frameRate,
                )
            }
        }
        activeSubtitle?.format?.let { format ->
            tracks += mapOf(
                "type" to "text",
                "selected" to true,
                "supported" to true,
                "label" to format.label,
                "language" to format.language,
                "mimeType" to format.sampleMimeType,
            )
        }
        return mapOf(
            "engine" to "AndroidX Media3",
            "version" to MediaLibraryInfo.VERSION,
            "videoUri" to currentMedia?.videoUri,
            "audioUri" to currentMedia?.audioUri,
            "positionMs" to exoPlayer.currentPosition,
            "durationMs" to exoPlayer.duration.normalizeDuration(),
            "bufferedMs" to exoPlayer.bufferedPosition,
            "videoSize" to "${exoPlayer.videoSize.width}x${exoPlayer.videoSize.height}",
            "videoDecoder" to videoDecoderName,
            "audioDecoder" to audioDecoderName,
            "hardwareDecoding" to hardwareDecoding,
            "tracks" to tracks,
        )
    }

    override fun onEvents(player: Player, events: Player.Events) {
        if (
            activeSubtitle != null && events.containsAny(
                Player.EVENT_PLAYBACK_STATE_CHANGED,
                Player.EVENT_IS_PLAYING_CHANGED,
                Player.EVENT_PLAYBACK_PARAMETERS_CHANGED,
                Player.EVENT_POSITION_DISCONTINUITY,
                Player.EVENT_MEDIA_ITEM_TRANSITION,
                Player.EVENT_TIMELINE_CHANGED,
            )
        ) {
            syncExternalSubtitle()
        }
        if (
            events.containsAny(
                Player.EVENT_PLAYBACK_STATE_CHANGED,
                Player.EVENT_IS_PLAYING_CHANGED,
                Player.EVENT_PLAY_WHEN_READY_CHANGED,
                Player.EVENT_PLAYBACK_SUPPRESSION_REASON_CHANGED,
                Player.EVENT_VIDEO_SIZE_CHANGED,
                Player.EVENT_TRACKS_CHANGED,
                Player.EVENT_PLAYBACK_PARAMETERS_CHANGED,
            )
        ) {
            emitState()
        }
    }

    override fun onRenderedFirstFrame(
        eventTime: AnalyticsListener.EventTime,
        output: Any,
        renderTimeMs: Long,
    ) {
        val timeline = eventTime.timeline
        if (eventTime.windowIndex !in 0 until timeline.windowCount) return
        val mediaItem = timeline.getWindow(eventTime.windowIndex, Timeline.Window()).mediaItem
        if (mediaItem.localConfiguration?.tag == sourceGeneration) {
            videoView?.reveal(output, renderTimeMs)
        }
    }

    override fun onCues(cueGroup: CueGroup) {
        if (activeSubtitle != null || C.TRACK_TYPE_TEXT in exoPlayer.trackSelectionParameters.disabledTrackTypes) {
            return
        }
        emitCueText(cueGroup.cues.toCueText())
    }

    private fun emitCueText(text: String) {
        if (text == lastCueText) return
        lastCueText = text
        eventSink?.success(mapOf("type" to "cues", "text" to text))
    }

    override fun onPlayerError(error: PlaybackException) {
        eventSink?.success(
            mapOf(
                "type" to "error",
                "code" to error.errorCode,
                "name" to error.errorCodeName,
                "message" to (error.message ?: error.errorCodeName),
                "cause" to error.cause?.message,
            ),
        )
        emitState()
    }

    override fun onVideoDecoderInitialized(
        eventTime: AnalyticsListener.EventTime,
        decoderName: String,
        initializedTimestampMs: Long,
        initializationDurationMs: Long,
    ) {
        videoDecoderName = decoderName
        if (debugLogging) Log.d(TAG, "player=$id videoDecoder=$decoderName")
    }

    override fun onVideoInputFormatChanged(
        eventTime: AnalyticsListener.EventTime,
        format: Format,
        decoderReuseEvaluation: DecoderReuseEvaluation?,
    ) {
        if (debugLogging) {
            Log.d(TAG, "player=$id mime=${format.sampleMimeType} codecs=${format.codecs} color=${format.colorInfo}")
        }
    }

    override fun onAudioDecoderInitialized(
        eventTime: AnalyticsListener.EventTime,
        decoderName: String,
        initializedTimestampMs: Long,
        initializationDurationMs: Long,
    ) {
        audioDecoderName = decoderName
    }

    private fun emitState() {
        if (disposed) return
        val playbackState = exoPlayer.playbackState
        val buffering = playbackState == Player.STATE_BUFFERING
        val bufferingForPlayback = buffering && exoPlayer.playWhenReady &&
            exoPlayer.playbackSuppressionReason == Player.PLAYBACK_SUPPRESSION_REASON_NONE
        eventSink?.success(
            mapOf(
                "type" to "state",
                "playing" to exoPlayer.isPlaying,
                "buffering" to buffering,
                "bufferingForPlayback" to bufferingForPlayback,
                "completed" to (playbackState == Player.STATE_ENDED),
                "positionMs" to exoPlayer.currentPosition,
                "durationMs" to exoPlayer.duration.normalizeDuration(),
                "bufferedMs" to exoPlayer.bufferedPosition,
                "width" to exoPlayer.videoSize.width,
                "height" to exoPlayer.videoSize.height,
                "rate" to exoPlayer.playbackParameters.speed,
            ),
        )
    }

    fun dispose() {
        if (disposed) return
        disposed = true
        mainHandler.removeCallbacks(stateTicker)
        eventChannel?.setStreamHandler(null)
        eventChannel = null
        eventSink = null
        resetExternalSubtitle()
        subtitleExecutor.shutdownNow()
        exoPlayer.removeListener(this)
        exoPlayer.removeAnalyticsListener(this)
        videoView?.let(::detachVideoView)
        exoPlayer.release()
        currentMedia = null
    }

    private fun trackTypeName(type: Int): String = when (type) {
        C.TRACK_TYPE_VIDEO -> "video"
        C.TRACK_TYPE_AUDIO -> "audio"
        C.TRACK_TYPE_TEXT -> "text"
        else -> "other"
    }

    private fun Long.normalizeDuration(): Long = if (this == C.TIME_UNSET) -1 else this

    private fun String.isLocalUri(): Boolean =
        startsWith("/") ||
            startsWith("file:", ignoreCase = true) ||
            startsWith("content:", ignoreCase = true)

    private fun String.toLocalPath(): String =
        if (startsWith("/")) this else Uri.parse(this).path.orEmpty()

    companion object {
        private const val STATE_INTERVAL_MS = 250L
        private const val FRAME_COPY_TIMEOUT_MS = 120L
        private const val MAX_FRAME_EDGE = 960
        private const val TAG = "PiliPlusMedia3"
        private const val DEFAULT_USER_AGENT = "Mozilla/5.0"
    }
}

@UnstableApi
private data class MediaArgs(
    val videoUri: String,
    val videoUris: List<String>,
    val audioUri: String?,
    val startPositionMs: Long,
    val userAgent: String?,
    val headers: Map<String, String>,
) {
    companion object {
        fun from(args: Map<String, Any?>): MediaArgs {
            val media = args.map("media")
            return MediaArgs(
                videoUri = media.string("videoUri"),
                videoUris = media.stringList("videoUris"),
                audioUri = media.stringOrNull("audioUri"),
                startPositionMs = media.long("startPositionMs", 0),
                userAgent = media.stringOrNull("userAgent"),
                headers = media.stringMap("headers"),
            )
        }
    }
}

@UnstableApi
private data class SubtitleArgs(
    val uri: String,
    val text: String?,
    val mimeType: String,
    val language: String,
    val label: String,
) {
    companion object {
        fun from(args: Map<String, Any?>): SubtitleArgs {
            val uri = args.stringOrNull("uri").orEmpty()
            val text = args.stringOrNull("text")
            require(uri.isNotBlank() || !text.isNullOrBlank()) {
                "A subtitle URI or text is required"
            }
            return SubtitleArgs(
                uri = uri,
                text = text,
                mimeType = args.stringOrNull("mimeType") ?: MimeTypes.TEXT_VTT,
                language = args.stringOrNull("language").orEmpty(),
                label = args.stringOrNull("label").orEmpty(),
            )
        }
    }
}

private fun MethodCall.argumentsMap(): Map<String, Any?> =
    arguments as? Map<String, Any?> ?: emptyMap()

private fun Map<String, Any?>.map(key: String): Map<String, Any?> =
    (this[key] as? Map<*, *>)?.entries?.associate { it.key.toString() to it.value } ?: emptyMap()

private fun Map<String, Any?>.stringMap(key: String): Map<String, String> =
    map(key).mapValues { it.value?.toString().orEmpty() }

private fun Map<String, Any?>.stringList(key: String): List<String> =
    (this[key] as? List<*>)?.mapNotNull { it as? String } ?: emptyList()

private fun Map<String, Any?>.string(key: String): String =
    stringOrNull(key) ?: throw IllegalArgumentException("Missing argument: $key")

private fun Map<String, Any?>.stringOrNull(key: String): String? = this[key] as? String

private fun Map<String, Any?>.int(key: String, default: Int): Int =
    (this[key] as? Number)?.toInt() ?: default

private fun Map<String, Any?>.long(key: String, default: Long): Long =
    (this[key] as? Number)?.toLong() ?: default

private fun Map<String, Any?>.double(key: String, default: Double): Double =
    (this[key] as? Number)?.toDouble() ?: default

private fun Map<String, Any?>.boolean(key: String, default: Boolean): Boolean =
    this[key] as? Boolean ?: default
