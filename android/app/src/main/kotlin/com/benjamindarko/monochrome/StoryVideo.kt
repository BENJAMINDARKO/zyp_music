package com.benjamindarko.monochrome

import android.app.Activity
import android.content.ContentValues
import android.graphics.SurfaceTexture
import android.media.MediaCodec
import android.media.MediaCodecInfo
import android.media.MediaCodecList
import android.media.MediaExtractor
import android.media.MediaFormat
import android.media.MediaMuxer
import android.opengl.EGL14
import android.opengl.EGLConfig
import android.opengl.EGLExt
import android.opengl.GLES11Ext
import android.opengl.GLES20
import android.os.Build
import android.os.Environment
import android.os.Handler
import android.os.HandlerThread
import android.os.Looper
import android.provider.MediaStore
import android.view.Surface
import io.flutter.FlutterInjector
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.embedding.engine.dart.DartExecutor
import io.flutter.embedding.engine.renderer.FlutterRenderer
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.nio.ByteBuffer
import java.nio.ByteOrder

/**
 * Makes the Stats story video. The film is drawn by a second Flutter engine straight into a GPU
 * texture, one frame each time it is asked, and goes from there to the encoder without its pixels
 * ever passing through memory.
 */
object StoryVideoChannel {
    private val main = Handler(Looper.getMainLooper())

    fun register(channel: MethodChannel, activity: Activity) {
        // One thread throughout: the GL context belongs to it.
        val worker = Handler(HandlerThread("StoryVideo").apply { start() }.looper)
        var stage: FilmStage? = null
        var video: StoryVideo? = null
        channel.setMethodCallHandler { call, result ->
            fun fail(e: Exception) = main.post { result.error("STORY_VIDEO", e.toString(), null) }
            fun onWorker(job: () -> Any?) = worker.post {
                try {
                    val answer = job()
                    main.post { result.success(answer) }
                } catch (e: Exception) {
                    fail(e)
                }
            }
            when (call.method) {
                "keepAwake" -> {
                    val flag = android.view.WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON
                    if (call.arguments == true) activity.window.addFlags(flag) else activity.window.clearFlags(flag)
                    result.success(null)
                }
                "open" -> {
                    stage?.close()
                    val film = call.arguments as Map<*, *>
                    val s = FilmStage(film["width"] as Int, film["height"] as Int, worker)
                    stage = s
                    worker.post {
                        try {
                            val screen = s.openGl()
                            main.post {
                                try {
                                    s.openFilm(activity, screen, film) { result.success(null) }
                                } catch (e: Exception) { fail(e) }
                            }
                        } catch (e: Exception) { fail(e) }
                    }
                }
                "start" -> onWorker {
                    video?.release()
                    video = null
                    val v = StoryVideo(
                        call.argument<String>("path")!!,
                        call.argument<Int>("width")!!,
                        call.argument<Int>("height")!!,
                        call.argument<Int>("fps")!!,
                        call.argument<Int>("bitrate")!!,
                        stage!!.gl)
                    video = v
                    v.addSound(call.argument<String>("audio")!!, call.argument<Double>("audioFrom")!!,
                        call.argument<Double>("seconds")!!, call.argument<Double>("fadeOut")!!)
                }
                // Answered once the frame is with the encoder.
                "frame" -> stage!!.next({ video!!.frame() }) { e ->
                    if (e == null) main.post { result.success(null) } else fail(e)
                }
                "finish" -> onWorker { val v = video!!; video = null; v.finish(); null }
                "close" -> {
                    val s = stage
                    stage = null
                    onWorker { video?.release(); video = null; null }
                    s?.close()
                }
                "canMake" -> onWorker {
                    StoryVideo.encoderFor(call.argument<Int>("width")!!, call.argument<Int>("height")!!,
                        call.argument<Int>("fps")!!) != null
                }
                "saveToGallery" -> onWorker {
                    saveToGallery(activity, call.argument<String>("path")!!, call.argument<String>("name")!!)
                }
                else -> result.notImplemented()
            }
        }
    }

    /** Puts the video in Movies/ZYP Music. False on Android 9 and older, which needs a permission for it. */
    private fun saveToGallery(activity: Activity, path: String, name: String): Boolean {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.Q) return false
        val values = ContentValues().apply {
            put(MediaStore.Video.Media.DISPLAY_NAME, name)
            put(MediaStore.Video.Media.MIME_TYPE, "video/mp4")
            put(MediaStore.Video.Media.RELATIVE_PATH, Environment.DIRECTORY_MOVIES + "/ZYP Music")
            put(MediaStore.Video.Media.IS_PENDING, 1)
        }
        val resolver = activity.contentResolver
        val uri = resolver.insert(MediaStore.Video.Media.EXTERNAL_CONTENT_URI, values) ?: return false
        try {
            resolver.openOutputStream(uri)!!.use { out -> File(path).inputStream().use { it.copyTo(out) } }
        } catch (e: Exception) {
            resolver.delete(uri, null, null)
            throw e
        }
        resolver.update(uri, ContentValues().apply { put(MediaStore.Video.Media.IS_PENDING, 0) }, null, null)
        return true
    }
}

/** The second engine, which draws nothing but the film, and the texture it draws on. */
private class FilmStage(private val width: Int, private val height: Int, private val worker: Handler) {
    lateinit var gl: FilmGl
    private var engine: FlutterEngine? = null
    private var film: MethodChannel? = null

    // Only touched on the worker.
    private val waiting = ArrayDeque<Pair<() -> Unit, (Exception?) -> Unit>>()

    /** On the worker. */
    fun openGl(): Surface {
        gl = FilmGl(width, height)
        gl.screen.setOnFrameAvailableListener({
            val (use, done) = waiting.removeFirstOrNull() ?: return@setOnFrameAvailableListener
            try {
                gl.screen.updateTexImage()
                use()
                done(null)
            } catch (e: Exception) { done(e) }
        }, worker)
        return Surface(gl.screen)
    }

    /** On the main thread, like everything that has to do with an engine. */
    fun openFilm(activity: Activity, screen: Surface, data: Map<*, *>, ready: () -> Unit) {
        // Without the plugins: the app's player and the rest must not start twice.
        val e = FlutterEngine(activity.applicationContext, null, false)
        engine = e
        film = MethodChannel(e.dartExecutor.binaryMessenger, "com.benjamindarko.monochrome/story_film").apply {
            setMethodCallHandler { call, result ->
                when (call.method) {
                    "film" -> result.success(data)
                    "ready" -> { result.success(null); ready() }
                    else -> result.notImplemented()
                }
            }
        }
        e.renderer.startRenderingToSurface(screen, false)
        e.renderer.surfaceChanged(width, height)
        e.renderer.setViewportMetrics(FlutterRenderer.ViewportMetrics().apply {
            devicePixelRatio = 1f
            width = this@FilmStage.width
            height = this@FilmStage.height
            minWidth = width
            maxWidth = width
            minHeight = height
            maxHeight = height
        })
        e.lifecycleChannel.appIsResumed()
        e.dartExecutor.executeDartEntrypoint(DartExecutor.DartEntrypoint(
            FlutterInjector.instance().flutterLoader().findAppBundlePath(),
            "package:zyp_music/core/services/story_film_engine.dart", "storyFilmMain"))
    }

    /** Asks for one more frame; [use] runs on the worker once it is on the texture. */
    fun next(use: () -> Unit, done: (Exception?) -> Unit) {
        worker.post { waiting.add(use to done) }
        film!!.invokeMethod("next", null)
    }

    fun close() {
        film?.setMethodCallHandler(null)
        engine?.renderer?.stopRenderingToSurface()
        engine?.destroy()
        engine = null
        worker.post { if (::gl.isInitialized) gl.release() }
    }
}

/** An H.264 (or, where only that reaches the size, H.265) and AAC mp4 made from RGBA frames and a stretch of a song. */
class StoryVideo(path: String, private val width: Int, private val height: Int, private val fps: Int,
                 bitrate: Int, private val gl: FilmGl) {
    private class Sample(val data: ByteArray, val timeUs: Long, val flags: Int)

    private val muxer = MediaMuxer(path, MediaMuxer.OutputFormat.MUXER_OUTPUT_MPEG_4)
    private val encoder: MediaCodec
    private val surface: Surface
    private var frames = 0L
    private var videoTrack = -1
    private var muxing = false
    private var released = false

    private var audioTrack = -1
    private var soundAt = 0
    private var sound: List<Sample> = emptyList()
    private var soundFormat: MediaFormat? = null

    init {
        val (info, mime) = checkNotNull(encoderFor(width, height, fps)) { "No encoder for ${width}x$height" }
        encoder = MediaCodec.createByCodecName(info.name)
        val rates = info.getCapabilitiesForType(mime).videoCapabilities.bitrateRange
        val format = MediaFormat.createVideoFormat(mime, width, height).apply {
            setInteger(MediaFormat.KEY_COLOR_FORMAT, MediaCodecInfo.CodecCapabilities.COLOR_FormatSurface)
            setInteger(MediaFormat.KEY_BIT_RATE, rates.clamp(bitrate))
            setInteger(MediaFormat.KEY_FRAME_RATE, fps)
            setInteger(MediaFormat.KEY_I_FRAME_INTERVAL, 1)
        }
        encoder.configure(format, null, null, MediaCodec.CONFIGURE_FLAG_ENCODE)
        surface = encoder.createInputSurface()
        encoder.start()
        gl.drawOn(surface)
    }

    /** Adds the frame now on the film's texture. */
    fun frame() {
        gl.show(frames * 1_000_000_000L / fps)
        frames++
        drain(false)
    }

    fun finish() {
        try {
            encoder.signalEndOfInputStream()
            drain(true)
            writeSound(Long.MAX_VALUE)
            muxer.stop()
        } finally {
            release()
        }
    }

    fun release() {
        if (released) return
        released = true
        for (step in listOf<() -> Unit>({ gl.drawOn(null) }, { encoder.stop() }, { encoder.release() },
            { surface.release() }, { muxer.release() })) {
            try { step() } catch (_: Exception) {}
        }
    }

    private fun drain(toEnd: Boolean) {
        val info = MediaCodec.BufferInfo()
        while (true) {
            val i = encoder.dequeueOutputBuffer(info, if (toEnd) 10_000 else 0)
            if (i == MediaCodec.INFO_TRY_AGAIN_LATER) {
                if (!toEnd) return
            } else if (i == MediaCodec.INFO_OUTPUT_FORMAT_CHANGED) {
                videoTrack = muxer.addTrack(encoder.outputFormat)
                soundFormat?.let { audioTrack = muxer.addTrack(it) }
                muxer.start()
                muxing = true
            } else if (i >= 0) {
                val config = info.flags and MediaCodec.BUFFER_FLAG_CODEC_CONFIG != 0
                if (info.size > 0 && muxing && !config) {
                    writeSound(info.presentationTimeUs)
                    muxer.writeSampleData(videoTrack, encoder.getOutputBuffer(i)!!, info)
                }
                encoder.releaseOutputBuffer(i, false)
                if (info.flags and MediaCodec.BUFFER_FLAG_END_OF_STREAM != 0) return
            }
        }
    }

    /** Sound goes in beside the pictures it is heard with, so the file plays while it loads. */
    private fun writeSound(untilUs: Long) {
        if (audioTrack < 0) return
        while (soundAt < sound.size && sound[soundAt].timeUs <= untilUs) {
            val s = sound[soundAt++]
            muxer.writeSampleData(audioTrack, ByteBuffer.wrap(s.data),
                MediaCodec.BufferInfo().apply { set(0, s.data.size, s.timeUs, s.flags) })
        }
    }

    /**
     * Prepares [seconds] of the song from [from], faded in and out. The song goes round again
     * when it ends first. False when the file can't be read.
     */
    fun addSound(path: String, from: Double, seconds: Double, fadeOut: Double): Boolean {
        val extractor = MediaExtractor()
        var decoder: MediaCodec? = null
        var aac: MediaCodec? = null
        try {
            extractor.setDataSource(path)
            val track = (0 until extractor.trackCount).firstOrNull {
                extractor.getTrackFormat(it).getString(MediaFormat.KEY_MIME)?.startsWith("audio/") == true
            } ?: return false
            extractor.selectTrack(track)
            val input = extractor.getTrackFormat(track)
            val songUs = if (input.containsKey(MediaFormat.KEY_DURATION)) input.getLong(MediaFormat.KEY_DURATION) else 0L
            var startUs = (from * 1e6).toLong()
            if (songUs > 0) startUs %= songUs
            val fadeOutUs = (fadeOut * 1e6).toFloat()
            val lengthUs = (seconds * 1e6).toLong()
            extractor.seekTo(startUs, MediaExtractor.SEEK_TO_PREVIOUS_SYNC)
            val dec = MediaCodec.createDecoderByType(input.getString(MediaFormat.KEY_MIME)!!)
            decoder = dec
            dec.configure(input, null, null, 0)
            dec.start()

            val out = ArrayList<Sample>()
            var rate = 0
            var channels = 0
            var fed = 0L // PCM frames given to the AAC encoder
            val info = MediaCodec.BufferInfo()

            fun collect(enc: MediaCodec, toEnd: Boolean) {
                val o = MediaCodec.BufferInfo()
                while (true) {
                    val i = enc.dequeueOutputBuffer(o, if (toEnd) 10_000 else 0)
                    if (i == MediaCodec.INFO_TRY_AGAIN_LATER) { if (!toEnd) return }
                    else if (i == MediaCodec.INFO_OUTPUT_FORMAT_CHANGED) soundFormat = enc.outputFormat
                    else if (i >= 0) {
                        if (o.size > 0 && o.flags and MediaCodec.BUFFER_FLAG_CODEC_CONFIG == 0) {
                            val bytes = ByteArray(o.size)
                            enc.getOutputBuffer(i)!!.apply { position(o.offset); get(bytes) }
                            out.add(Sample(bytes, o.presentationTimeUs, MediaCodec.BUFFER_FLAG_KEY_FRAME))
                        }
                        enc.releaseOutputBuffer(i, false)
                        if (o.flags and MediaCodec.BUFFER_FLAG_END_OF_STREAM != 0) return
                    }
                }
            }

            fun feed(pcm: ByteBuffer) {
                val enc = aac!!
                val frameBytes = channels * 2
                while (pcm.remaining() >= frameBytes) {
                    val i = enc.dequeueInputBuffer(10_000)
                    collect(enc, false)
                    if (i < 0) continue
                    val buf = enc.getInputBuffer(i)!!
                    buf.clear()
                    val n = minOf(buf.capacity(), pcm.remaining()) / frameBytes
                    val at = fed * 1_000_000L / rate
                    for (f in 0 until n) {
                        val us = (fed + f) * 1_000_000L / rate
                        val gain = minOf(1f, us / 400_000f, (lengthUs - us) / fadeOutUs).coerceAtLeast(0f)
                        for (c in 0 until channels) buf.putShort((pcm.short * gain).toInt().toShort())
                    }
                    enc.queueInputBuffer(i, 0, n * frameBytes, at, 0)
                    fed += n
                }
            }

            var heardBefore = -1L
            var inputDone = false
            var done = false
            while (!done) {
                if (!inputDone) {
                    val i = dec.dequeueInputBuffer(5_000)
                    if (i >= 0) {
                        val n = extractor.readSampleData(dec.getInputBuffer(i)!!, 0)
                        if (n < 0) {
                            dec.queueInputBuffer(i, 0, 0, 0, MediaCodec.BUFFER_FLAG_END_OF_STREAM)
                            inputDone = true
                        } else {
                            dec.queueInputBuffer(i, 0, n, extractor.sampleTime, 0)
                            extractor.advance()
                        }
                    }
                }
                val i = dec.dequeueOutputBuffer(info, 5_000)
                if (i < 0) continue
                if (info.size > 0 && info.presentationTimeUs >= startUs) {
                    if (aac == null) {
                        val f = dec.outputFormat
                        rate = f.getInteger(MediaFormat.KEY_SAMPLE_RATE)
                        channels = f.getInteger(MediaFormat.KEY_CHANNEL_COUNT)
                        if (channels > 2) return false
                        aac = MediaCodec.createEncoderByType(MediaFormat.MIMETYPE_AUDIO_AAC).apply {
                            configure(MediaFormat.createAudioFormat(MediaFormat.MIMETYPE_AUDIO_AAC, rate, channels).apply {
                                setInteger(MediaFormat.KEY_AAC_PROFILE, MediaCodecInfo.CodecProfileLevel.AACObjectLC)
                                setInteger(MediaFormat.KEY_BIT_RATE, 160_000)
                            }, null, null, MediaCodec.CONFIGURE_FLAG_ENCODE)
                            start()
                        }
                    }
                    val pcm = dec.getOutputBuffer(i)!!
                    pcm.position(info.offset)
                    pcm.limit(info.offset + info.size)
                    pcm.order(ByteOrder.nativeOrder())
                    val left = (lengthUs * rate / 1_000_000L - fed) * channels * 2
                    if (pcm.remaining() > left) pcm.limit(pcm.position() + left.coerceAtLeast(0).toInt())
                    feed(pcm)
                    if (fed >= lengthUs * rate / 1_000_000L) done = true
                }
                dec.releaseOutputBuffer(i, false)
                if (!done && info.flags and MediaCodec.BUFFER_FLAG_END_OF_STREAM != 0) {
                    if (fed == heardBefore) return false // a whole round and nothing heard
                    heardBefore = fed
                    startUs = 0
                    extractor.seekTo(0, MediaExtractor.SEEK_TO_PREVIOUS_SYNC)
                    dec.flush()
                    inputDone = false
                }
            }
            val enc = aac ?: return false
            while (true) {
                val i = enc.dequeueInputBuffer(10_000)
                collect(enc, false)
                if (i < 0) continue
                enc.queueInputBuffer(i, 0, 0, fed * 1_000_000L / rate, MediaCodec.BUFFER_FLAG_END_OF_STREAM)
                break
            }
            collect(enc, true)
            sound = out
            return out.isNotEmpty() && soundFormat != null
        } catch (e: Exception) {
            android.util.Log.w("StoryVideo", "No sound: $e")
            soundFormat = null
            sound = emptyList()
            return false
        } finally {
            for (c in listOf(decoder, aac)) try { c?.stop(); c?.release() } catch (_: Exception) {}
            extractor.release()
        }
    }

    companion object {
        /** The phone's encoder for this size, H.264 first because every app plays it. */
        fun encoderFor(width: Int, height: Int, fps: Int): Pair<MediaCodecInfo, String>? {
            val all = MediaCodecList(MediaCodecList.REGULAR_CODECS).codecInfos.filter { it.isEncoder }
            for (mime in listOf(MediaFormat.MIMETYPE_VIDEO_AVC, MediaFormat.MIMETYPE_VIDEO_HEVC)) {
                val info = all.firstOrNull { c ->
                    c.supportedTypes.any { it.equals(mime, true) } &&
                        c.getCapabilitiesForType(mime).videoCapabilities
                            .areSizeAndRateSupported(width, height, fps.toDouble())
                }
                if (info != null) return info to mime
            }
            return null
        }
    }
}

/** Holds the film's texture and copies it to the encoder, each frame stamped with its own time. */
class FilmGl(private val width: Int, private val height: Int) {
    private val display = EGL14.eglGetDisplay(EGL14.EGL_DEFAULT_DISPLAY)
    private val config: EGLConfig
    private val context: android.opengl.EGLContext
    private val idle: android.opengl.EGLSurface // keeps the context usable between files
    private var target: android.opengl.EGLSurface? = null
    private val turn = FloatArray(16)
    private val turnAt: Int
    private val quad = ByteBuffer.allocateDirect(16 * 4).order(ByteOrder.nativeOrder()).asFloatBuffer().apply {
        // x, y, u, v
        put(floatArrayOf(-1f, -1f, 0f, 0f, 1f, -1f, 1f, 0f, -1f, 1f, 0f, 1f, 1f, 1f, 1f, 1f))
        position(0)
    }

    /** What the film is drawn on. */
    val screen: SurfaceTexture

    init {
        val version = IntArray(2)
        check(EGL14.eglInitialize(display, version, 0, version, 1)) { "EGL did not start" }
        val configs = arrayOfNulls<EGLConfig>(1)
        val count = IntArray(1)
        EGL14.eglChooseConfig(display, intArrayOf(
            EGL14.EGL_RED_SIZE, 8, EGL14.EGL_GREEN_SIZE, 8, EGL14.EGL_BLUE_SIZE, 8,
            EGL14.EGL_RENDERABLE_TYPE, EGL14.EGL_OPENGL_ES2_BIT,
            EGL14.EGL_SURFACE_TYPE, EGL14.EGL_WINDOW_BIT or EGL14.EGL_PBUFFER_BIT,
            EGLExt.EGL_RECORDABLE_ANDROID, 1, EGL14.EGL_NONE), 0, configs, 0, 1, count, 0)
        check(count[0] > 0) { "No EGL config can be recorded" }
        config = configs[0]!!
        context = EGL14.eglCreateContext(display, config, EGL14.EGL_NO_CONTEXT,
            intArrayOf(EGL14.EGL_CONTEXT_CLIENT_VERSION, 2, EGL14.EGL_NONE), 0)
        idle = EGL14.eglCreatePbufferSurface(display, config,
            intArrayOf(EGL14.EGL_WIDTH, 1, EGL14.EGL_HEIGHT, 1, EGL14.EGL_NONE), 0)
        check(EGL14.eglMakeCurrent(display, idle, idle, context)) { "EGL context failed" }

        val program = GLES20.glCreateProgram()
        for ((type, code) in listOf(
            GLES20.GL_VERTEX_SHADER to
                "attribute vec4 p; uniform mat4 m; varying vec2 t; void main() { gl_Position = vec4(p.xy, 0.0, 1.0); t = (m * vec4(p.zw, 0.0, 1.0)).xy; }",
            GLES20.GL_FRAGMENT_SHADER to
                "#extension GL_OES_EGL_image_external : require\nprecision highp float; varying vec2 t; uniform samplerExternalOES s; void main() { gl_FragColor = vec4(texture2D(s, t).rgb, 1.0); }")) {
            val shader = GLES20.glCreateShader(type)
            GLES20.glShaderSource(shader, code)
            GLES20.glCompileShader(shader)
            GLES20.glAttachShader(program, shader)
        }
        GLES20.glBindAttribLocation(program, 0, "p")
        GLES20.glLinkProgram(program)
        GLES20.glUseProgram(program)
        turnAt = GLES20.glGetUniformLocation(program, "m")
        val ids = IntArray(1)
        GLES20.glGenTextures(1, ids, 0)
        GLES20.glBindTexture(GLES11Ext.GL_TEXTURE_EXTERNAL_OES, ids[0])
        for (filter in listOf(GLES20.GL_TEXTURE_MIN_FILTER, GLES20.GL_TEXTURE_MAG_FILTER)) {
            GLES20.glTexParameteri(GLES11Ext.GL_TEXTURE_EXTERNAL_OES, filter, GLES20.GL_LINEAR)
        }
        GLES20.glEnableVertexAttribArray(0)
        GLES20.glVertexAttribPointer(0, 4, GLES20.GL_FLOAT, false, 16, quad)
        screen = SurfaceTexture(ids[0]).apply { setDefaultBufferSize(width, height) }
    }

    /** Sends what is shown to [surface] from now on, or nowhere. */
    fun drawOn(surface: Surface?) {
        EGL14.eglMakeCurrent(display, idle, idle, context)
        target?.let { EGL14.eglDestroySurface(display, it) }
        target = null
        if (surface == null) return
        val t = EGL14.eglCreateWindowSurface(display, config, surface, intArrayOf(EGL14.EGL_NONE), 0)
        target = t
        check(EGL14.eglMakeCurrent(display, t, t, context)) { "The encoder's surface failed" }
    }

    fun show(timeNs: Long) {
        val t = checkNotNull(target)
        screen.getTransformMatrix(turn)
        GLES20.glViewport(0, 0, width, height)
        GLES20.glUniformMatrix4fv(turnAt, 1, false, turn, 0)
        GLES20.glDrawArrays(GLES20.GL_TRIANGLE_STRIP, 0, 4)
        EGLExt.eglPresentationTimeANDROID(display, t, timeNs)
        check(EGL14.eglSwapBuffers(display, t)) { "The encoder took no frame" }
    }

    fun release() {
        drawOn(null)
        screen.release()
        EGL14.eglMakeCurrent(display, EGL14.EGL_NO_SURFACE, EGL14.EGL_NO_SURFACE, EGL14.EGL_NO_CONTEXT)
        EGL14.eglDestroySurface(display, idle)
        EGL14.eglDestroyContext(display, context)
        // The display is shared with the app's own drawing, so it stays up.
    }
}
