package dev.tapcast.tapcast

import android.graphics.BitmapFactory
import android.media.MediaCodec
import android.media.MediaCodecInfo
import android.media.MediaExtractor
import android.media.MediaFormat
import android.media.MediaMuxer
import android.opengl.EGL14
import android.opengl.EGLConfig
import android.opengl.EGLContext
import android.opengl.EGLDisplay
import android.opengl.EGLExt
import android.opengl.EGLSurface
import android.opengl.GLES11Ext
import android.opengl.GLES20
import android.opengl.GLUtils
import android.os.Handler
import android.os.HandlerThread
import android.view.Surface
import java.io.File
import java.nio.ByteBuffer
import java.nio.ByteOrder
import kotlin.math.ceil
import kotlin.math.min
import kotlin.math.roundToLong

/**
 * One kept segment: where it sits on the output timeline and where it reads from.
 * Source time = sourceStart + (timeline - timelineStart) * speed.
 */
data class ExportClip(
    val timelineStartUs: Long,
    val timelineEndUs: Long,
    val sourceStartUs: Long,
    val speed: Double = 1.0,
    /** 0..2 */
    val volume: Double = 1.0,
    val muted: Boolean = false,
) {
    val sourceEndUs get() = sourceStartUs + ((timelineEndUs - timelineStartUs) * speed).roundToLong()

    /** True when the audio can be copied untouched. */
    val isPlainAudio get() = speed == 1.0 && volume == 1.0 && !muted
}

/** Cursor sprite and tap effects, all positions in camera space. */
class TouchParams(
    val cursorSprite: String?,
    /** Hotspot as fractions of the sprite [ax, ay]. */
    val cursorHotspot: FloatArray,
    /** Sprite height in pixels at scale 1. */
    val cursorHeight: Float,
    /** 0 none, 1 ripple, 2 spotlight, 3 echo, 4 burst. */
    val effect: Int,
    /** [r, g, b] 0..1 */
    val effectColor: FloatArray,
    val effectScale: Float,
    val effectOpacity: Float,
    /** The cursor size h used by the effect formulas, pixels. */
    val effectSize: Float,
    /** 13 floats per output frame: cursorX, cursorY, cursorScale, cursorAlpha, 3 × (x, y, p). */
    val frames: FloatArray,
) {
    companion object {
        const val STRIDE = 13
    }
}

/** Webcam overlay, composited last in output space. */
class WebcamParams(
    val path: String,
    /** Webcam time = mapped source time + offset. */
    val offsetUs: Long,
    /** Degrees clockwise; null uses the file's metadata. */
    val rotation: Int?,
    val mirror: Boolean,
    /** 0 circle, 1 squircle, 2 rounded rectangle. */
    val shape: Int,
    /** 0..100 */
    val roundness: Float,
    /** 0..1 */
    val shadow: Float,
    val rim: Boolean,
    /** Normalized crop [x, y, w, h] of the display-oriented webcam image. */
    val crop: FloatArray,
    /** 4 floats per output frame [x, y, w, h] in output pixels; w <= 0 hides it. */
    val frames: FloatArray,
)

class ExportParams(
    val input: String,
    val output: String,
    val width: Int,
    val height: Int,
    val fps: Int,
    val bitrate: Int,
    val keyframeSeconds: Double,
    val durationUs: Long,
    val clips: List<ExportClip>,
    /** Background PNG the size of the canvas; may be null only when [backgroundVideoPath] is set. */
    val backgroundPath: String?,
    /** Visible video rectangle on the canvas, in output pixels, top-left origin. */
    val frame: FloatArray,
    /** Normalized crop of the (display-oriented) source. */
    val crop: FloatArray,
    val radius: Float,
    /** [offsetY, blur, alpha] for each of up to two shadow layers, output pixels. */
    val shadows: FloatArray,
    /** [scale, tx, ty] per output frame. */
    val camera: FloatArray,
    val rotation: Int,
    val includeAudio: Boolean,
    /** Shape casting the shadow [x, y, w, h] (camera space); null uses [frame]. */
    val shadowRect: FloatArray? = null,
    /** Corner radius of [shadowRect]; null uses [radius]. */
    val shadowRadius: Float? = null,
    /** Canvas-sized PNG drawn in camera space above the video (phone mock-up). */
    val deviceOverlayPath: String? = null,
    /** Looping, muted, cover-fitted video used instead of the background PNG. */
    val backgroundVideoPath: String? = null,
    val touch: TouchParams? = null,
    val webcam: WebcamParams? = null,
    /** Rect the cropped video is mapped onto [x, y, w, h]; null uses [frame]. Outside it, edge pixels extend. */
    val contentRect: FloatArray? = null,
    /** Fill the phone status bar area with the frosted, colour-matched backdrop. */
    val statusFrost: Boolean = false,
)

class ExportCancelled : Exception("Export cancelled")

/**
 * Decodes the recording, composes each output frame on the GPU (background
 * image or looping video, shadow, rounded frame, crop and zoom camera, device
 * mock-up, tap effects, cursor and webcam) and encodes constant-frame-rate
 * H.264. Screen recordings are variable frame rate, so every output frame
 * re-shows the latest source frame; zooms stay smooth over still content.
 * Audio is copied without re-encoding for the kept ranges, unless a clip changes
 * speed or volume; then it is rendered to AAC first (see [AudioRenderer]).
 */
class Exporter(private val p: ExportParams, private val onProgress: (Double) -> Unit) {
    @Volatile var cancelled = false

    private lateinit var eglDisplay: EGLDisplay
    private lateinit var eglContext: EGLContext
    private lateinit var eglSurface: EGLSurface

    fun run() {
        val outFile = File(p.output)
        outFile.parentFile?.mkdirs()
        outFile.delete()
        val sortedClips = p.clips.sortedBy { it.timelineStartUs }

        val callbackThread = HandlerThread("tapcast-frames").apply { start() }
        val callbackHandler = Handler(callbackThread.looper)
        var tempAudio: File? = null
        var audioExtractor: MediaExtractor? = null
        var audioFormat: MediaFormat? = null
        var audioClips: List<ExportClip> = sortedClips
        var encoder: MediaCodec? = null
        var encoderSurface: Surface? = null
        var muxer: MediaMuxer? = null
        var muxerStarted = false
        var muxVideoTrack = -1
        var muxAudioTrack = -1
        var renderer: FrameRenderer? = null
        var mainSource: VideoSource? = null
        var backgroundSource: VideoSource? = null
        var webcamSource: VideoSource? = null
        var success = false

        try {
            if (p.includeAudio) {
                if (sortedClips.any { !it.isPlainAudio }) {
                    // The muxer starts as soon as the video encoder reports its format, so the
                    // edited soundtrack has to exist (and have a track format) before that.
                    val tmp = File(outFile.absoluteFile.parentFile, ".${outFile.nameWithoutExtension}.audio.m4a")
                    tempAudio = tmp
                    tmp.delete()
                    val rendered = AudioRenderer(p.input, tmp.path, sortedClips, p.durationUs) { cancelled }.render()
                    if (cancelled) throw ExportCancelled()
                    if (rendered) {
                        val ex = MediaExtractor()
                        audioExtractor = ex
                        ex.setDataSource(tmp.path)
                        val track = findTrack(ex, "audio/")
                        if (track != null) {
                            ex.selectTrack(track)
                            audioFormat = ex.getTrackFormat(track)
                            audioClips = listOf(ExportClip(0, p.durationUs, 0))
                        }
                    }
                } else {
                    val ex = MediaExtractor()
                    audioExtractor = ex
                    ex.setDataSource(p.input)
                    val track = findTrack(ex, "audio/mp4a-latm")
                    if (track != null) {
                        ex.selectTrack(track)
                        audioFormat = ex.getTrackFormat(track)
                    }
                }
            }

            val encoderFormat = MediaFormat.createVideoFormat(MediaFormat.MIMETYPE_VIDEO_AVC, p.width, p.height).apply {
                setInteger(MediaFormat.KEY_COLOR_FORMAT, MediaCodecInfo.CodecCapabilities.COLOR_FormatSurface)
                setInteger(MediaFormat.KEY_BIT_RATE, p.bitrate)
                setInteger(MediaFormat.KEY_FRAME_RATE, p.fps)
                setInteger(MediaFormat.KEY_I_FRAME_INTERVAL, ceil(p.keyframeSeconds).toInt().coerceAtLeast(1))
            }
            val enc = MediaCodec.createEncoderByType(MediaFormat.MIMETYPE_VIDEO_AVC)
            encoder = enc
            enc.configure(encoderFormat, null, null, MediaCodec.CONFIGURE_FLAG_ENCODE)
            val encSurface = enc.createInputSurface()
            encoderSurface = encSurface
            enc.start()

            val mux = MediaMuxer(p.output, MediaMuxer.OutputFormat.MUXER_OUTPUT_MPEG_4)
            muxer = mux

            setupEgl(encSurface)
            val r = FrameRenderer(p)
            renderer = r
            val main = VideoSource("recording", p.input, callbackHandler, loop = false) { cancelled }
            mainSource = main
            backgroundSource = p.backgroundVideoPath?.let {
                VideoSource("background video", it, callbackHandler, loop = true) { cancelled }
            }
            webcamSource = p.webcam?.let {
                VideoSource("webcam", it.path, callbackHandler, loop = false) { cancelled }
            }

            val bufferInfo = MediaCodec.BufferInfo()
            fun drainEncoder(endOfStream: Boolean) {
                if (endOfStream) enc.signalEndOfInputStream()
                while (true) {
                    val index = enc.dequeueOutputBuffer(bufferInfo, if (endOfStream) 10_000 else 0)
                    when {
                        index == MediaCodec.INFO_TRY_AGAIN_LATER -> if (!endOfStream) return
                        index == MediaCodec.INFO_OUTPUT_FORMAT_CHANGED -> {
                            check(!muxerStarted) { "Encoder format changed twice" }
                            muxVideoTrack = mux.addTrack(enc.outputFormat)
                            val af = audioFormat
                            if (af != null) muxAudioTrack = mux.addTrack(af)
                            mux.start()
                            muxerStarted = true
                        }
                        index >= 0 -> {
                            val data = enc.getOutputBuffer(index)!!
                            if (bufferInfo.flags and MediaCodec.BUFFER_FLAG_CODEC_CONFIG != 0) bufferInfo.size = 0
                            if (bufferInfo.size > 0 && muxerStarted) {
                                data.position(bufferInfo.offset)
                                data.limit(bufferInfo.offset + bufferInfo.size)
                                mux.writeSampleData(muxVideoTrack, data, bufferInfo)
                            }
                            enc.releaseOutputBuffer(index, false)
                            if (bufferInfo.flags and MediaCodec.BUFFER_FLAG_END_OF_STREAM != 0) return
                        }
                    }
                }
            }

            val frameCount = ceil(p.durationUs * p.fps / 1_000_000.0).toLong().coerceAtLeast(1)
            val webcamRect = FloatArray(4)
            for (i in 0 until frameCount) {
                if (cancelled) throw ExportCancelled()
                val timelineUs = (i * 1_000_000.0 / p.fps).roundToLong()
                val sourceUs = timelineToSource(timelineUs, sortedClips)
                main.advanceTo(sourceUs)
                backgroundSource?.advanceTo(timelineUs)
                val cam = webcamSource
                var webcamDrawn: VideoSource? = null
                if (cam != null && webcamRectAt(i.toInt(), webcamRect)) {
                    cam.advanceTo((sourceUs + p.webcam!!.offsetUs).coerceAtLeast(0))
                    if (cam.hasFrame) webcamDrawn = cam
                }
                r.draw(i.toInt(), main, backgroundSource, webcamDrawn, webcamRect)
                EGLExt.eglPresentationTimeANDROID(eglDisplay, eglSurface, timelineUs * 1000)
                EGL14.eglSwapBuffers(eglDisplay, eglSurface)
                drainEncoder(false)
                if (i % 5 == 0L) onProgress(0.95 * i / frameCount)
            }
            drainEncoder(true)
            check(muxerStarted) { "The encoder produced no video" }

            val ax = audioExtractor
            if (ax != null && muxAudioTrack >= 0) {
                copyAudio(ax, mux, muxAudioTrack, audioClips)
            }
            onProgress(1.0)
            success = true
        } finally {
            // GL objects first, while the context is still current.
            runCatching { webcamSource?.release() }
            runCatching { backgroundSource?.release() }
            runCatching { mainSource?.release() }
            runCatching { renderer?.release() }
            runCatching { releaseEgl() }
            runCatching { encoder?.stop() }
            runCatching { encoder?.release() }
            runCatching { encoderSurface?.release() }
            callbackThread.quitSafely()
            runCatching { if (muxerStarted) muxer?.stop() }
            runCatching { muxer?.release() }
            runCatching { audioExtractor?.release() }
            tempAudio?.let { runCatching { it.delete() } }
            if (!success) outFile.delete()
        }
    }

    /** Fills [out] with the webcam rectangle of [frameIndex]; false when hidden. */
    private fun webcamRectAt(frameIndex: Int, out: FloatArray): Boolean {
        val frames = p.webcam?.frames ?: return false
        val count = frames.size / 4
        if (count == 0) return false
        val k = min(frameIndex, count - 1) * 4
        if (frames[k + 2] <= 0f || frames[k + 3] <= 0f) return false
        for (j in 0 until 4) out[j] = frames[k + j]
        return true
    }

    private fun timelineToSource(timelineUs: Long, clips: List<ExportClip>): Long {
        if (clips.isEmpty()) return timelineUs
        for (clip in clips) {
            if (timelineUs >= clip.timelineStartUs && timelineUs < clip.timelineEndUs) {
                return clip.sourceStartUs + ((timelineUs - clip.timelineStartUs) * clip.speed).roundToLong()
            }
        }
        // Past the end: hold the last frame.
        return clips.last().sourceEndUs
    }

    private fun copyAudio(ex: MediaExtractor, muxer: MediaMuxer, track: Int, clips: List<ExportClip>) {
        val buffer = ByteBuffer.allocateDirect(512 * 1024)
        val info = MediaCodec.BufferInfo()
        var lastOutUs = -1L
        val ranges = clips.ifEmpty { listOf(ExportClip(0, p.durationUs, 0)) }
        for (clip in ranges) {
            ex.seekTo(clip.sourceStartUs, MediaExtractor.SEEK_TO_PREVIOUS_SYNC)
            while (true) {
                if (cancelled) throw ExportCancelled()
                val size = ex.readSampleData(buffer, 0)
                if (size < 0) break
                val pts = ex.sampleTime
                if (pts >= clip.sourceEndUs) break
                if (pts >= clip.sourceStartUs) {
                    val outUs = clip.timelineStartUs + (pts - clip.sourceStartUs)
                    if (outUs > lastOutUs && outUs < p.durationUs) {
                        info.set(0, size, outUs, MediaCodec.BUFFER_FLAG_KEY_FRAME)
                        muxer.writeSampleData(track, buffer, info)
                        lastOutUs = outUs
                    }
                }
                ex.advance()
            }
        }
    }

    private fun findTrack(ex: MediaExtractor, prefix: String): Int? {
        for (i in 0 until ex.trackCount) {
            val mime = ex.getTrackFormat(i).getString(MediaFormat.KEY_MIME) ?: continue
            if (mime.startsWith(prefix)) return i
        }
        return null
    }

    // ------------------------------------------------------------------------ EGL

    private fun setupEgl(surface: Surface) {
        eglDisplay = EGL14.eglGetDisplay(EGL14.EGL_DEFAULT_DISPLAY)
        val version = IntArray(2)
        check(EGL14.eglInitialize(eglDisplay, version, 0, version, 1)) { "eglInitialize failed" }
        val attribs = intArrayOf(
            EGL14.EGL_RED_SIZE, 8, EGL14.EGL_GREEN_SIZE, 8, EGL14.EGL_BLUE_SIZE, 8, EGL14.EGL_ALPHA_SIZE, 8,
            EGL14.EGL_RENDERABLE_TYPE, EGL14.EGL_OPENGL_ES2_BIT,
            0x3142, 1, // EGL_RECORDABLE_ANDROID
            EGL14.EGL_NONE,
        )
        val configs = arrayOfNulls<EGLConfig>(1)
        val count = IntArray(1)
        check(EGL14.eglChooseConfig(eglDisplay, attribs, 0, configs, 0, 1, count, 0) && count[0] > 0) {
            "No suitable EGL config"
        }
        eglContext = EGL14.eglCreateContext(
            eglDisplay, configs[0], EGL14.EGL_NO_CONTEXT,
            intArrayOf(EGL14.EGL_CONTEXT_CLIENT_VERSION, 2, EGL14.EGL_NONE), 0,
        )
        eglSurface = EGL14.eglCreateWindowSurface(eglDisplay, configs[0], surface, intArrayOf(EGL14.EGL_NONE), 0)
        check(EGL14.eglMakeCurrent(eglDisplay, eglSurface, eglSurface, eglContext)) { "eglMakeCurrent failed" }
    }

    private fun releaseEgl() {
        if (!::eglDisplay.isInitialized) return
        EGL14.eglMakeCurrent(eglDisplay, EGL14.EGL_NO_SURFACE, EGL14.EGL_NO_SURFACE, EGL14.EGL_NO_CONTEXT)
        if (::eglSurface.isInitialized) EGL14.eglDestroySurface(eglDisplay, eglSurface)
        if (::eglContext.isInitialized) EGL14.eglDestroyContext(eglDisplay, eglContext)
        EGL14.eglReleaseThread()
        // No eglTerminate: the default display is shared with Flutter's own renderer.
    }
}

/**
 * Draws one output frame with a single full-screen fragment shader:
 * background (image or looping video) → two shadow layers → squircle-masked,
 * cropped video → device mock-up → tap effects → cursor (all inside the zoom
 * camera transform) → webcam (output space, on top of everything).
 *
 * Texture coordinate conventions: 2D textures uploaded from bitmaps have the
 * image's top row at t = 0, so they are sampled with top-left normalized
 * coordinates directly. External (decoder) textures are addressed through their
 * SurfaceTexture matrix, which expects GL's bottom-left convention, hence the
 * (u, 1 - v) flip in `externalTc`.
 */
private class FrameRenderer(private val p: ExportParams) {
    private val backgroundTexture: Int
    private val deviceTexture: Int
    private val cursorTexture: Int
    private var cursorAspect = 1f
    private val program: Int
    private val locations = HashMap<String, Int>()
    private val quad = ByteBuffer.allocateDirect(8 * 4).order(ByteOrder.nativeOrder()).asFloatBuffer()
        .apply { put(floatArrayOf(-1f, -1f, 1f, -1f, -1f, 1f, 1f, 1f)); position(0) }
    private val stMatrix = FloatArray(16)
    private val bgStMatrix = FloatArray(16)
    private val camStMatrix = FloatArray(16)
    private val taps = FloatArray(9)
    private val created = ArrayList<Int>()

    init {
        try {
            backgroundTexture = if (p.backgroundVideoPath == null) {
                loadTexture(p.backgroundPath ?: error("No background for the export"), "the background")
            } else 0
            deviceTexture = p.deviceOverlayPath?.let { loadTexture(it, "the device frame") } ?: 0
            cursorTexture = p.touch?.cursorSprite?.let { path ->
                loadTexture(path, "the cursor") { w, h -> cursorAspect = w.toFloat() / h.coerceAtLeast(1) }
            } ?: 0
            program = buildProgram(VERTEX_SHADER, FRAGMENT_SHADER)
        } catch (t: Throwable) {
            deleteTextures()
            throw t
        }
        android.opengl.Matrix.setIdentityM(bgStMatrix, 0)
        android.opengl.Matrix.setIdentityM(camStMatrix, 0)
    }

    private fun loadTexture(path: String, what: String, onSize: ((Int, Int) -> Unit)? = null): Int {
        val bitmap = BitmapFactory.decodeFile(path) ?: error("Could not read $what")
        try {
            onSize?.invoke(bitmap.width, bitmap.height)
            val ids = IntArray(1)
            GLES20.glGenTextures(1, ids, 0)
            created.add(ids[0])
            GLES20.glBindTexture(GLES20.GL_TEXTURE_2D, ids[0])
            GLES20.glTexParameteri(GLES20.GL_TEXTURE_2D, GLES20.GL_TEXTURE_MIN_FILTER, GLES20.GL_LINEAR)
            GLES20.glTexParameteri(GLES20.GL_TEXTURE_2D, GLES20.GL_TEXTURE_MAG_FILTER, GLES20.GL_LINEAR)
            GLES20.glTexParameteri(GLES20.GL_TEXTURE_2D, GLES20.GL_TEXTURE_WRAP_S, GLES20.GL_CLAMP_TO_EDGE)
            GLES20.glTexParameteri(GLES20.GL_TEXTURE_2D, GLES20.GL_TEXTURE_WRAP_T, GLES20.GL_CLAMP_TO_EDGE)
            // Uploaded premultiplied (Android bitmaps are), so the shader blends premultiplied.
            GLUtils.texImage2D(GLES20.GL_TEXTURE_2D, 0, bitmap, 0)
            return ids[0]
        } finally {
            bitmap.recycle()
        }
    }

    fun draw(
        frameIndex: Int,
        main: VideoSource,
        background: VideoSource?,
        webcam: VideoSource?,
        webcamRect: FloatArray,
    ) {
        main.transform(stMatrix)
        GLES20.glViewport(0, 0, p.width, p.height)
        GLES20.glUseProgram(program)

        // Every sampler gets its own unit (mixing sampler types on one unit is invalid).
        bind(0, GLES11Ext.GL_TEXTURE_EXTERNAL_OES, main.texture, "uVideo")
        bind(1, GLES20.GL_TEXTURE_2D, backgroundTexture, "uBackground")
        bind(2, GLES11Ext.GL_TEXTURE_EXTERNAL_OES, background?.texture ?: 0, "uBgVideo")
        bind(3, GLES20.GL_TEXTURE_2D, deviceTexture, "uDevice")
        bind(4, GLES20.GL_TEXTURE_2D, cursorTexture, "uCursor")
        bind(5, GLES11Ext.GL_TEXTURE_EXTERNAL_OES, webcam?.texture ?: 0, "uWebcam")

        val cam = (frameIndex * 3).coerceAtMost(p.camera.size - 3)
        val scale = if (cam >= 0) p.camera[cam] else 1f
        val tx = if (cam >= 0) p.camera[cam + 1] else 0f
        val ty = if (cam >= 0) p.camera[cam + 2] else 0f
        val w = p.width.toFloat()
        val h = p.height.toFloat()

        GLES20.glUniformMatrix4fv(loc("uStMatrix"), 1, false, stMatrix, 0)
        GLES20.glUniform2f(loc("uSize"), w, h)
        GLES20.glUniform3f(loc("uCamera"), scale.coerceAtLeast(0.0001f), tx, ty)
        GLES20.glUniform4f(loc("uFrame"), p.frame[0], p.frame[1], p.frame[2], p.frame[3])
        GLES20.glUniform4f(loc("uCrop"), p.crop[0], p.crop[1], p.crop[2], p.crop[3])
        val content = p.contentRect?.takeIf { it.size >= 4 } ?: p.frame
        GLES20.glUniform4f(loc("uContent"), content[0], content[1], content[2], content[3])
        GLES20.glUniform1i(loc("uStatusFrost"), if (p.statusFrost) 1 else 0)
        GLES20.glUniform1f(loc("uRadius"), p.radius)
        GLES20.glUniform1i(loc("uRotation"), quarterTurns(p.rotation))
        val shadowRect = p.shadowRect?.takeIf { it.size >= 4 } ?: p.frame
        GLES20.glUniform4f(loc("uShadowRect"), shadowRect[0], shadowRect[1], shadowRect[2], shadowRect[3])
        GLES20.glUniform1f(loc("uShadowRadius"), p.shadowRadius ?: p.radius)
        fun shadow(i: Int) = if (p.shadows.size >= i * 3 + 3) {
            floatArrayOf(p.shadows[i * 3], p.shadows[i * 3 + 1], p.shadows[i * 3 + 2])
        } else floatArrayOf(0f, 0f, 0f)
        val s0 = shadow(0)
        val s1 = shadow(1)
        GLES20.glUniform3f(loc("uShadow0"), s0[0], s0[1], s0[2])
        GLES20.glUniform3f(loc("uShadow1"), s1[0], s1[1], s1[2])

        // Background video: cover-fit its display-oriented frame to the canvas.
        if (background != null && background.hasFrame) {
            background.transform(bgStMatrix)
            val rot = background.metadataRotation
            val swap = quarterTurns(rot) % 2 == 1
            val dw = (if (swap) background.height else background.width).coerceAtLeast(1).toFloat()
            val dh = (if (swap) background.width else background.height).coerceAtLeast(1).toFloat()
            val canvasAspect = w / h
            val videoAspect = dw / dh
            var sx = 1f
            var sy = 1f
            if (videoAspect > canvasAspect) sx = canvasAspect / videoAspect else sy = videoAspect / canvasAspect
            GLES20.glUniform1i(loc("uBgVideoOn"), 1)
            GLES20.glUniform4f(loc("uBgUv"), (1f - sx) / 2f, (1f - sy) / 2f, sx, sy)
            GLES20.glUniform1i(loc("uBgRotation"), quarterTurns(rot))
        } else {
            GLES20.glUniform1i(loc("uBgVideoOn"), 0)
        }
        GLES20.glUniformMatrix4fv(loc("uBgStMatrix"), 1, false, bgStMatrix, 0)

        GLES20.glUniform1i(loc("uDeviceOn"), if (deviceTexture != 0) 1 else 0)

        setTouchUniforms(frameIndex)
        setWebcamUniforms(webcam, webcamRect)

        val aPos = GLES20.glGetAttribLocation(program, "aPos")
        GLES20.glEnableVertexAttribArray(aPos)
        GLES20.glVertexAttribPointer(aPos, 2, GLES20.GL_FLOAT, false, 0, quad)
        GLES20.glDrawArrays(GLES20.GL_TRIANGLE_STRIP, 0, 4)
        GLES20.glDisableVertexAttribArray(aPos)
    }

    private fun setTouchUniforms(frameIndex: Int) {
        val t = p.touch
        val stride = TouchParams.STRIDE
        val count = (t?.frames?.size ?: 0) / stride
        if (t == null || count == 0) {
            GLES20.glUniform1i(loc("uEffect"), 0)
            GLES20.glUniform1i(loc("uCursorOn"), 0)
            return
        }
        val k = min(frameIndex, count - 1) * stride
        val f = t.frames

        val effect = if (t.effect in 1..4) t.effect else 0
        GLES20.glUniform1i(loc("uEffect"), effect)
        if (effect != 0) {
            val c = t.effectColor
            GLES20.glUniform3f(
                loc("uEffectColor"),
                c.getOrElse(0) { 1f }, c.getOrElse(1) { 1f }, c.getOrElse(2) { 1f },
            )
            GLES20.glUniform3f(loc("uEffectParams"), t.effectScale, t.effectOpacity, t.effectSize)
            for (j in 0 until 9) taps[j] = f[k + 4 + j]
            GLES20.glUniform3fv(loc("uTaps"), 3, taps, 0)
        }

        val cursorScale = f[k + 2]
        val cursorAlpha = f[k + 3]
        val cursorOn = cursorTexture != 0 && cursorScale > 0f && cursorAlpha > 0f && t.cursorHeight > 0f
        GLES20.glUniform1i(loc("uCursorOn"), if (cursorOn) 1 else 0)
        if (cursorOn) {
            val sh = t.cursorHeight * cursorScale
            val sw = sh * cursorAspect
            val ax = t.cursorHotspot.getOrElse(0) { 0f }
            val ay = t.cursorHotspot.getOrElse(1) { 0f }
            GLES20.glUniform4f(loc("uCursorRect"), f[k] - ax * sw, f[k + 1] - ay * sh, sw, sh)
            GLES20.glUniform1f(loc("uCursorAlpha"), cursorAlpha.coerceIn(0f, 1f))
            // drop-shadow(0 2px 3px rgba(0,0,0,.35)) at a 40 px cursor; blur → sigma = blur / 2.
            val s = t.cursorHeight / 40f * cursorScale
            GLES20.glUniform3f(loc("uCursorShadow"), 2f * s, 1.5f * s, 0.35f)
        }
    }

    private fun setWebcamUniforms(source: VideoSource?, rect: FloatArray) {
        val wp = p.webcam
        if (source == null || wp == null) {
            GLES20.glUniform1i(loc("uCamOn"), 0)
            GLES20.glUniformMatrix4fv(loc("uCamStMatrix"), 1, false, camStMatrix, 0)
            return
        }
        source.transform(camStMatrix)
        GLES20.glUniform1i(loc("uCamOn"), 1)
        GLES20.glUniformMatrix4fv(loc("uCamStMatrix"), 1, false, camStMatrix, 0)
        val rotation = wp.rotation ?: source.metadataRotation
        GLES20.glUniform1i(loc("uCamRotation"), quarterTurns(rotation))
        GLES20.glUniform4f(loc("uCamRect"), rect[0], rect[1], rect[2], rect[3])

        // Cover-fit the cropped, display-oriented webcam image into the rectangle.
        val swap = quarterTurns(rotation) % 2 == 1
        val dw = (if (swap) source.height else source.width).coerceAtLeast(1).toFloat()
        val dh = (if (swap) source.width else source.height).coerceAtLeast(1).toFloat()
        val crop = if (wp.crop.size >= 4 && wp.crop[2] > 0f && wp.crop[3] > 0f) wp.crop else floatArrayOf(0f, 0f, 1f, 1f)
        val cropAspect = (crop[2] * dw) / (crop[3] * dh)
        val rectAspect = rect[2] / rect[3]
        var fx = 1f
        var fy = 1f
        if (cropAspect > rectAspect) fx = rectAspect / cropAspect else fy = cropAspect / rectAspect
        var offX = crop[0] + crop[2] * (1f - fx) / 2f
        var scaleX = crop[2] * fx
        val offY = crop[1] + crop[3] * (1f - fy) / 2f
        val scaleY = crop[3] * fy
        if (wp.mirror) {
            offX += scaleX
            scaleX = -scaleX
        }
        GLES20.glUniform4f(loc("uCamUv"), offX, offY, scaleX, scaleY)

        val minSide = min(rect[2], rect[3])
        val roundness = wp.roundness.coerceIn(0f, 100f) / 100f
        val (radius, exponent) = when (wp.shape) {
            1 -> minSide / 2f * roundness to 2.4f
            2 -> minSide / 2f * roundness to 2f
            else -> minSide / 2f to 2f
        }
        val rim = if (wp.rim) minSide / 300f * 1.5f else 0f
        GLES20.glUniform3f(loc("uCamShape"), radius, exponent, rim)
        val s = (wp.shadow * 2f).coerceIn(0f, 1f)
        val size = minSide * s
        GLES20.glUniform3f(loc("uCamShadow0"), 0.06f * size, 0.14f * size, 0.24f * s)
        GLES20.glUniform3f(loc("uCamShadow1"), 0.01f * size, 0.015f * size, 0.38f * s)
    }

    private fun bind(unit: Int, target: Int, texture: Int, uniform: String) {
        GLES20.glActiveTexture(GLES20.GL_TEXTURE0 + unit)
        GLES20.glBindTexture(target, texture)
        GLES20.glUniform1i(loc(uniform), unit)
    }

    private fun quarterTurns(degrees: Int) = ((degrees % 360 + 360) % 360) / 90

    private fun loc(name: String) = locations.getOrPut(name) { GLES20.glGetUniformLocation(program, name) }

    fun release() {
        GLES20.glDeleteProgram(program)
        deleteTextures()
    }

    private fun deleteTextures() {
        if (created.isNotEmpty()) GLES20.glDeleteTextures(created.size, created.toIntArray(), 0)
        created.clear()
    }

    private fun buildProgram(vertex: String, fragment: String): Int {
        fun compile(type: Int, source: String): Int {
            val shader = GLES20.glCreateShader(type)
            GLES20.glShaderSource(shader, source)
            GLES20.glCompileShader(shader)
            val ok = IntArray(1)
            GLES20.glGetShaderiv(shader, GLES20.GL_COMPILE_STATUS, ok, 0)
            if (ok[0] == 0) {
                val log = GLES20.glGetShaderInfoLog(shader)
                GLES20.glDeleteShader(shader)
                error("Shader compile failed: $log")
            }
            return shader
        }
        val vs = compile(GLES20.GL_VERTEX_SHADER, vertex)
        val fs = try {
            compile(GLES20.GL_FRAGMENT_SHADER, fragment)
        } catch (t: Throwable) {
            GLES20.glDeleteShader(vs)
            throw t
        }
        val program = GLES20.glCreateProgram()
        GLES20.glAttachShader(program, vs)
        GLES20.glAttachShader(program, fs)
        GLES20.glLinkProgram(program)
        // Flagged for deletion; freed together with the program.
        GLES20.glDeleteShader(vs)
        GLES20.glDeleteShader(fs)
        val ok = IntArray(1)
        GLES20.glGetProgramiv(program, GLES20.GL_LINK_STATUS, ok, 0)
        if (ok[0] == 0) {
            val log = GLES20.glGetProgramInfoLog(program)
            GLES20.glDeleteProgram(program)
            error("Program link failed: $log")
        }
        return program
    }

    companion object {
        const val VERTEX_SHADER = """
            attribute vec2 aPos;
            varying vec2 vPos;
            void main() {
                vPos = aPos * 0.5 + 0.5;
                gl_Position = vec4(aPos, 0.0, 1.0);
            }
        """

        // Coordinates are output pixels with a top-left origin, like the editor.
        // p = output space, q = camera space (p = q * scale + t).
        const val FRAGMENT_SHADER = """
            #extension GL_OES_EGL_image_external : require
            precision highp float;
            varying vec2 vPos;

            uniform samplerExternalOES uVideo;
            uniform samplerExternalOES uBgVideo;
            uniform samplerExternalOES uWebcam;
            uniform sampler2D uBackground;
            uniform sampler2D uDevice;
            uniform sampler2D uCursor;

            uniform mat4 uStMatrix;
            uniform mat4 uBgStMatrix;
            uniform mat4 uCamStMatrix;

            uniform vec2 uSize;
            uniform vec3 uCamera;   // scale, tx, ty
            uniform vec4 uFrame;    // x, y, w, h
            uniform vec4 uCrop;     // normalized x, y, w, h
            uniform vec4 uContent;  // rect the crop maps onto
            uniform int uStatusFrost; // 1: phone status bar area above uContent
            uniform float uRadius;
            uniform int uRotation;  // quarter turns clockwise
            uniform vec4 uShadowRect;
            uniform float uShadowRadius;
            uniform vec3 uShadow0;  // offsetY, blur, alpha
            uniform vec3 uShadow1;

            uniform int uBgVideoOn;
            uniform vec4 uBgUv;     // display uv = xy + canvasUv * zw
            uniform int uBgRotation;

            uniform int uDeviceOn;

            uniform int uEffect;        // 0 none, 1 ripple, 2 spotlight, 3 echo, 4 burst
            uniform vec3 uEffectColor;
            uniform vec3 uEffectParams; // scale, opacity, size h
            uniform vec3 uTaps[3];      // x, y, p

            uniform int uCursorOn;
            uniform vec4 uCursorRect;   // x, y, w, h (camera space)
            uniform float uCursorAlpha;
            uniform vec3 uCursorShadow; // offsetY, sigma, alpha

            uniform int uCamOn;
            uniform vec4 uCamRect;      // output space
            uniform vec4 uCamUv;        // webcam display uv = xy + local * zw
            uniform int uCamRotation;
            uniform vec3 uCamShape;     // radius, corner exponent, rim width (0 = none)
            uniform vec3 uCamShadow0;   // offsetY, blur, alpha
            uniform vec3 uCamShadow1;

            // Signed distance to a rounded rectangle whose corners are superellipses of exponent n
            // (n = 2 circular corners, n = 4 the screen squircle).
            float roundedDistance(vec2 p, vec2 center, vec2 halfSize, float r, float n) {
                vec2 q = abs(p - center) - (halfSize - vec2(r));
                vec2 o = max(q, 0.0);
                float cn = pow(pow(o.x, n) + pow(o.y, n), 1.0 / n);
                return cn + min(max(q.x, q.y), 0.0) - r;
            }

            vec3 applyShadow(vec3 color, vec2 q, vec2 center, vec2 halfSize, float r, float n, vec3 s) {
                if (s.z <= 0.0) return color;
                float d = roundedDistance(q - vec2(0.0, s.x), center, halfSize, r, n);
                float spread = max(s.y, 1.0);
                float coverage = 1.0 - smoothstep(-spread, spread, d);
                return mix(color, vec3(0.0), s.z * coverage);
            }

            // Display-oriented, top-left uv → stored frame → SurfaceTexture coordinates.
            vec2 externalTc(vec2 uv, int rot, mat4 m) {
                vec2 s = uv;
                if (rot == 1) s = vec2(uv.y, 1.0 - uv.x);
                else if (rot == 2) s = vec2(1.0 - uv.x, 1.0 - uv.y);
                else if (rot == 3) s = vec2(1.0 - uv.y, uv.x);
                return (m * vec4(s.x, 1.0 - s.y, 0.0, 1.0)).xy;
            }

            vec3 over(vec3 color, vec4 premultiplied) {
                return color * (1.0 - premultiplied.a) + premultiplied.rgb;
            }

            bool inUnit(vec2 uv) {
                return uv.x >= 0.0 && uv.y >= 0.0 && uv.x <= 1.0 && uv.y <= 1.0;
            }

            // Coverage helpers; px converts camera units to output pixels for anti-aliasing.
            // Source uv for a point in content space (clamped inside the content).
            vec3 contentAt(vec2 p) {
                vec2 uv = uCrop.xy + clamp((p - uContent.xy) / uContent.zw, 0.0, 1.0) * uCrop.zw;
                return texture2D(uVideo, externalTc(uv, uRotation, uStMatrix)).rgb;
            }

            float hash(vec2 p) {
                return fract(sin(dot(p, vec2(12.9898, 78.233))) * 43758.5453);
            }

            // Phone status bar backdrop: the app's own top colour (averaged
            // across the first rows under the bar) as frosted glass, with a
            // soft blur of what is just below, a light veil and fine grain.
            vec3 frostedStatus(vec2 q) {
                float band = uContent.w * 0.012;
                vec3 base = vec3(0.0);
                for (int i = 0; i < 12; i++) {
                    float fx = (float(i) + 0.5) / 12.0;
                    base += contentAt(vec2(uContent.x + fx * uContent.z, uContent.y + band));
                    base += contentAt(vec2(uContent.x + fx * uContent.z, uContent.y + band * 2.5));
                }
                base /= 24.0;
                vec3 blur = vec3(0.0);
                float spread = uContent.z * 0.06;
                for (int i = -2; i <= 2; i++) {
                    for (int j = 0; j < 3; j++) {
                        blur += contentAt(vec2(q.x + float(i) * spread, uContent.y + band * (1.0 + float(j) * 2.0)));
                    }
                }
                blur /= 15.0;
                vec3 c = mix(base, blur, 0.3);
                float lum = dot(c, vec3(0.299, 0.587, 0.114));
                c = mix(c, lum > 0.5 ? vec3(1.0) : vec3(0.0), 0.06);
                c += (hash(floor(q)) - 0.5) * 0.02;
                return clamp(c, 0.0, 1.0);
            }

            float disc(float d, float r, float px) {
                return clamp(0.5 + (r - d) * px, 0.0, 1.0);
            }
            float ring(float d, float r, float w, float px) {
                return clamp(0.5 + (0.5 * w - abs(d - r)) * px, 0.0, 1.0);
            }
            float easeOutCubic(float v) {
                float u = 1.0 - clamp(v, 0.0, 1.0);
                return 1.0 - u * u * u;
            }
            vec3 tint(vec3 color, float a) {
                return mix(color, uEffectColor, clamp(a, 0.0, 1.0));
            }
            float segmentDistance(vec2 p, vec2 a, vec2 b) {
                vec2 pa = p - a;
                vec2 ba = b - a;
                float len2 = dot(ba, ba);
                float k = len2 > 0.0 ? clamp(dot(pa, ba) / len2, 0.0, 1.0) : 0.0;
                return length(pa - ba * k);
            }

            vec3 drawTap(vec3 color, vec2 q, vec3 t, float px) {
                float sc = uEffectParams.x;
                float op = uEffectParams.y;
                float h = uEffectParams.z;
                float p = clamp(t.z, 0.0, 1.0);
                vec2 v = q - t.xy;
                float d = length(v);
                float reveal = 1.0 - p;
                float alpha = p * op;
                float base = max(12.0, h * 0.55 * sc);
                float sw = max(2.0, h * 0.08);
                if (uEffect == 1) {
                    float r = max(0.5, (1.0 - p * p * p) * h * 1.95 * sc);
                    return tint(color, clamp(p * 0.35 * op, 0.0, 1.0) * disc(d, r, px));
                }
                if (uEffect == 2) {
                    float glow = base + reveal * h * sc;
                    float inner = max(base * 0.72, glow * 0.76);
                    color = tint(color, alpha * 0.28 * ring(d, glow, max(1.25, sw * 0.68), px));
                    return tint(color, alpha * 0.5 * ring(d, inner, max(1.5, sw * 0.75), px));
                }
                if (uEffect == 3) {
                    float outer = base + reveal * h * 1.22 * sc;
                    float inner = max(base * 0.58, outer * 0.62);
                    color = tint(color, alpha * 0.72 * ring(d, outer, sw, px));
                    color = tint(color, alpha * 0.42 * ring(d, inner, max(1.4, sw * 0.72), px));
                    return tint(color, alpha * 0.14 * disc(d, max(3.0, base * 0.18), px));
                }
                // Burst: 10 round-capped rays from -90 degrees, every 36 degrees.
                float radius = max(12.0, h * sc);
                float phase = 1.0 - p;
                float start = max(6.0, radius * 0.2);
                float rayIn = start + radius * 1.7 * easeOutCubic(max(0.0, (phase - 0.18) / 0.82));
                float rayOut = start + radius * (0.12 + 1.7 * easeOutCubic(phase));
                float spacing = 6.28318530718 / 10.0;
                float angle = d > 0.0001 ? atan(v.y, v.x) + 1.57079632679 : 0.0;
                float theta = floor(angle / spacing + 0.5) * spacing - 1.57079632679;
                vec2 dir = vec2(cos(theta), sin(theta));
                float sd = segmentDistance(q, t.xy + dir * rayIn, t.xy + dir * rayOut) - sw * 0.5;
                return tint(color, alpha * clamp(0.5 - sd * px, 0.0, 1.0));
            }

            float cursorAlphaAt(vec2 q) {
                vec2 uv = (q - uCursorRect.xy) / uCursorRect.zw;
                if (!inUnit(uv)) return 0.0;
                return texture2D(uCursor, uv).a;
            }

            vec3 drawCursor(vec3 color, vec2 q) {
                if (uCursorShadow.z > 0.0) {
                    float sigma = max(uCursorShadow.y, 0.0001);
                    vec2 sq = q - vec2(0.0, uCursorShadow.x);
                    vec2 lo = uCursorRect.xy - vec2(2.0 * sigma);
                    vec2 hi = uCursorRect.xy + uCursorRect.zw + vec2(2.0 * sigma);
                    if (sq.x >= lo.x && sq.y >= lo.y && sq.x <= hi.x && sq.y <= hi.y) {
                        float acc = 0.0;
                        float total = 0.0;
                        for (int i = -2; i <= 2; i++) {
                            for (int j = -2; j <= 2; j++) {
                                vec2 o = vec2(float(i), float(j));
                                float wt = exp(-0.5 * dot(o, o));
                                acc += wt * cursorAlphaAt(sq + o * sigma);
                                total += wt;
                            }
                        }
                        color *= 1.0 - uCursorShadow.z * uCursorAlpha * acc / total;
                    }
                }
                vec2 uv = (q - uCursorRect.xy) / uCursorRect.zw;
                if (inUnit(uv)) color = over(color, texture2D(uCursor, uv) * uCursorAlpha);
                return color;
            }

            vec3 drawWebcam(vec3 color, vec2 p) {
                vec2 hs = uCamRect.zw * 0.5;
                vec2 center = uCamRect.xy + hs;
                color = applyShadow(color, p, center, hs, uCamShape.x, uCamShape.y, uCamShadow0);
                color = applyShadow(color, p, center, hs, uCamShape.x, uCamShape.y, uCamShadow1);
                float d = roundedDistance(p, center, hs, uCamShape.x, uCamShape.y);
                float coverage = clamp(0.5 - d, 0.0, 1.0);
                if (coverage <= 0.0) return color;
                vec2 local = clamp((p - uCamRect.xy) / uCamRect.zw, 0.0, 1.0);
                vec2 uv = uCamUv.xy + local * uCamUv.zw;
                vec3 c = texture2D(uWebcam, externalTc(uv, uCamRotation, uCamStMatrix)).rgb;
                if (uCamShape.z > 0.0) {
                    c = mix(c, vec3(1.0), 0.26 * clamp(0.5 + d + uCamShape.z, 0.0, 1.0));
                }
                return mix(color, c, coverage);
            }

            void main() {
                vec2 canvasUv = vec2(vPos.x, 1.0 - vPos.y);
                vec2 p = canvasUv * uSize;
                vec2 q = (p - uCamera.yz) / uCamera.x;
                float px = uCamera.x;

                vec3 color;
                if (uBgVideoOn == 1) {
                    vec2 buv = uBgUv.xy + canvasUv * uBgUv.zw;
                    color = texture2D(uBgVideo, externalTc(buv, uBgRotation, uBgStMatrix)).rgb;
                } else {
                    color = texture2D(uBackground, canvasUv).rgb;
                }

                vec2 shadowHalf = uShadowRect.zw * 0.5;
                vec2 shadowCenter = uShadowRect.xy + shadowHalf;
                color = applyShadow(color, q, shadowCenter, shadowHalf, uShadowRadius, 4.0, uShadow0);
                color = applyShadow(color, q, shadowCenter, shadowHalf, uShadowRadius, 4.0, uShadow1);

                vec2 halfSize = uFrame.zw * 0.5;
                vec2 center = uFrame.xy + halfSize;
                float d = roundedDistance(q, center, halfSize, uRadius, 4.0);
                float coverage = clamp(0.5 - d * px, 0.0, 1.0);
                if (coverage > 0.0) {
                    vec3 screenColor;
                    if (uStatusFrost == 1 && q.y < uContent.y) {
                        screenColor = frostedStatus(q);
                    } else {
                        vec2 uv = uCrop.xy + clamp((q - uContent.xy) / uContent.zw, 0.0, 1.0) * uCrop.zw;
                        screenColor = texture2D(uVideo, externalTc(uv, uRotation, uStMatrix)).rgb;
                    }
                    color = mix(color, screenColor, coverage);
                }

                if (uDeviceOn == 1) {
                    vec2 duv = q / uSize;
                    if (inUnit(duv)) color = over(color, texture2D(uDevice, duv));
                }

                if (uEffect > 0) {
                    for (int i = 0; i < 3; i++) {
                        vec3 t = uTaps[i];
                        if (t.z > 0.0) color = drawTap(color, q, t, px);
                    }
                }

                if (uCursorOn == 1) color = drawCursor(color, q);
                if (uCamOn == 1) color = drawWebcam(color, p);
                gl_FragColor = vec4(color, 1.0);
            }
        """
    }
}
