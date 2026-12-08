package dev.tapcast.tapcast

import android.graphics.SurfaceTexture
import android.media.MediaCodec
import android.media.MediaExtractor
import android.media.MediaFormat
import android.media.MediaMetadataRetriever
import android.opengl.GLES11Ext
import android.opengl.GLES20
import android.os.Handler
import android.view.Surface

/**
 * One decoded video stream (extractor + decoder) rendering into its own
 * SurfaceTexture / external OES texture. [advanceTo] keeps the newest decoded
 * frame whose timestamp is at or before the requested time, seeking when the
 * request jumps backwards or far ahead.
 *
 * With [loop] the stream restarts from the beginning at the end of the file and
 * its timestamps keep increasing, so a monotonic clock plays it seamlessly
 * forever (used for the background video).
 *
 * Must be created, advanced and released on the thread that owns the GL context.
 */
internal class VideoSource(
    private val label: String,
    path: String,
    callbackHandler: Handler,
    private val loop: Boolean,
    private val isCancelled: () -> Boolean,
) {
    private val extractor = MediaExtractor()
    private var decoder: MediaCodec? = null
    private var surface: Surface? = null
    private var surfaceTexture: SurfaceTexture? = null

    /** External OES texture name the frames land in. */
    var texture = 0
        private set
    /** Coded (stored, unrotated) frame size. */
    var width = 0
        private set
    var height = 0
        private set
    /** Rotation from the container metadata, degrees clockwise. */
    var metadataRotation = 0
        private set

    private val lock = Object()
    private var frameAvailable = false

    private val info = MediaCodec.BufferInfo()
    private var inputDone = false
    private var outputDone = false
    private var pendingIndex = -1
    private var pendingPtsUs = 0L
    private var currentPtsUs = -1L
    private var lastRequestUs = -1L

    // Looping state (timestamps are re-based so they keep increasing).
    private var loopBaseUs = 0L
    private var firstRawPtsUs = Long.MIN_VALUE
    private var lastRawPtsUs = Long.MIN_VALUE
    private var lastGapUs = 0L
    private var framesThisPass = 0

    init {
        try {
            extractor.setDataSource(path)
            val track = (0 until extractor.trackCount).firstOrNull {
                extractor.getTrackFormat(it).getString(MediaFormat.KEY_MIME)?.startsWith("video/") == true
            } ?: error("No video track in the $label")
            extractor.selectTrack(track)
            val format = extractor.getTrackFormat(track)
            width = format.getInteger(MediaFormat.KEY_WIDTH)
            height = format.getInteger(MediaFormat.KEY_HEIGHT)
            metadataRotation = if (format.containsKey(MediaFormat.KEY_ROTATION)) {
                format.getInteger(MediaFormat.KEY_ROTATION)
            } else {
                retrieverRotation(path)
            }
            // The shader applies rotation itself; stop the decoder rotating the surface too.
            if (format.containsKey(MediaFormat.KEY_ROTATION)) format.setInteger(MediaFormat.KEY_ROTATION, 0)

            val ids = IntArray(1)
            GLES20.glGenTextures(1, ids, 0)
            texture = ids[0]
            GLES20.glBindTexture(GLES11Ext.GL_TEXTURE_EXTERNAL_OES, texture)
            GLES20.glTexParameteri(GLES11Ext.GL_TEXTURE_EXTERNAL_OES, GLES20.GL_TEXTURE_MIN_FILTER, GLES20.GL_LINEAR)
            GLES20.glTexParameteri(GLES11Ext.GL_TEXTURE_EXTERNAL_OES, GLES20.GL_TEXTURE_MAG_FILTER, GLES20.GL_LINEAR)
            GLES20.glTexParameteri(GLES11Ext.GL_TEXTURE_EXTERNAL_OES, GLES20.GL_TEXTURE_WRAP_S, GLES20.GL_CLAMP_TO_EDGE)
            GLES20.glTexParameteri(GLES11Ext.GL_TEXTURE_EXTERNAL_OES, GLES20.GL_TEXTURE_WRAP_T, GLES20.GL_CLAMP_TO_EDGE)

            val st = SurfaceTexture(texture)
            surfaceTexture = st
            st.setOnFrameAvailableListener({
                synchronized(lock) {
                    frameAvailable = true
                    lock.notifyAll()
                }
            }, callbackHandler)
            val s = Surface(st)
            surface = s
            val dec = MediaCodec.createDecoderByType(format.getString(MediaFormat.KEY_MIME)!!)
            decoder = dec
            dec.configure(format, s, null, 0)
            dec.start()
        } catch (t: Throwable) {
            release()
            throw t
        }
    }

    /** True once at least one frame has been latched into [texture]. */
    val hasFrame get() = currentPtsUs >= 0

    /** SurfaceTexture transform for the latched frame (maps GL bottom-left texcoords). */
    fun transform(out: FloatArray) {
        surfaceTexture?.getTransformMatrix(out)
    }

    fun advanceTo(targetUs: Long) {
        val dec = decoder ?: return
        val st = surfaceTexture ?: return
        if (!loop) {
            val jumpedBack = lastRequestUs >= 0 && targetUs < lastRequestUs
            val jumpedFar = lastRequestUs >= 0 && targetUs - lastRequestUs > 1_000_000
            if (jumpedBack || jumpedFar) seek(targetUs)
        }
        lastRequestUs = targetUs
        while (true) {
            fetchPending(dec)
            if (pendingIndex < 0) return
            if (currentPtsUs >= 0 && pendingPtsUs > targetUs) return
            dec.releaseOutputBuffer(pendingIndex, true)
            pendingIndex = -1
            awaitFrame()
            st.updateTexImage()
            currentPtsUs = pendingPtsUs
        }
    }

    private fun seek(sourceUs: Long) {
        val dec = decoder ?: return
        if (pendingIndex >= 0) dec.releaseOutputBuffer(pendingIndex, false)
        pendingIndex = -1
        extractor.seekTo(sourceUs.coerceAtLeast(0), MediaExtractor.SEEK_TO_PREVIOUS_SYNC)
        dec.flush()
        inputDone = false
        outputDone = false
        currentPtsUs = -1
    }

    /** Back to the start of the file; timestamps continue after the last frame shown. */
    private fun restartLoop(dec: MediaCodec) {
        val gap = if (lastGapUs > 0) lastGapUs else 33_333L
        loopBaseUs += (lastRawPtsUs - firstRawPtsUs).coerceAtLeast(0) + gap
        lastRawPtsUs = Long.MIN_VALUE
        framesThisPass = 0
        extractor.seekTo(0, MediaExtractor.SEEK_TO_PREVIOUS_SYNC)
        dec.flush()
        inputDone = false
        outputDone = false
    }

    private fun feedInput(dec: MediaCodec) {
        while (!inputDone) {
            val index = dec.dequeueInputBuffer(0)
            if (index < 0) return
            val buffer = dec.getInputBuffer(index)!!
            val size = extractor.readSampleData(buffer, 0)
            if (size < 0) {
                dec.queueInputBuffer(index, 0, 0, 0, MediaCodec.BUFFER_FLAG_END_OF_STREAM)
                inputDone = true
            } else {
                dec.queueInputBuffer(index, 0, size, extractor.sampleTime, 0)
                extractor.advance()
            }
        }
    }

    private fun fetchPending(dec: MediaCodec) {
        var spins = 0
        while (pendingIndex < 0) {
            if (outputDone) {
                // A pass that produced no frame would loop forever; stop on the last frame instead.
                if (loop && framesThisPass > 0) restartLoop(dec) else return
            }
            if (isCancelled()) throw ExportCancelled()
            feedInput(dec)
            val index = dec.dequeueOutputBuffer(info, 10_000)
            if (index >= 0) {
                spins = 0
                val eos = info.flags and MediaCodec.BUFFER_FLAG_END_OF_STREAM != 0
                if (info.size > 0) {
                    pendingIndex = index
                    pendingPtsUs = mapPts(info.presentationTimeUs)
                } else {
                    dec.releaseOutputBuffer(index, false)
                }
                if (eos) outputDone = true
            } else if (++spins > 1000) {
                error("The $label decoder stopped responding")
            }
        }
    }

    private fun mapPts(rawUs: Long): Long {
        if (!loop) return rawUs
        if (firstRawPtsUs == Long.MIN_VALUE) firstRawPtsUs = rawUs
        if (lastRawPtsUs != Long.MIN_VALUE && rawUs > lastRawPtsUs) lastGapUs = rawUs - lastRawPtsUs
        if (rawUs > lastRawPtsUs) lastRawPtsUs = rawUs
        framesThisPass++
        return loopBaseUs + (rawUs - firstRawPtsUs)
    }

    private fun awaitFrame() {
        synchronized(lock) {
            val deadline = System.currentTimeMillis() + 2500
            while (!frameAvailable) {
                val wait = deadline - System.currentTimeMillis()
                if (wait <= 0) error("Timed out waiting for a decoded $label frame")
                lock.wait(wait)
            }
            frameAvailable = false
        }
    }

    /** Releases everything; call with the GL context current. Safe to call twice. */
    fun release() {
        decoder?.let { dec ->
            runCatching { dec.stop() }
            runCatching { dec.release() }
        }
        decoder = null
        runCatching { surface?.release() }
        surface = null
        runCatching { surfaceTexture?.release() }
        surfaceTexture = null
        runCatching { extractor.release() }
        if (texture != 0) {
            runCatching { GLES20.glDeleteTextures(1, intArrayOf(texture), 0) }
            texture = 0
        }
    }

    private fun retrieverRotation(path: String): Int {
        val r = MediaMetadataRetriever()
        return try {
            r.setDataSource(path)
            r.extractMetadata(MediaMetadataRetriever.METADATA_KEY_VIDEO_ROTATION)?.toIntOrNull() ?: 0
        } catch (_: Exception) {
            0
        } finally {
            runCatching { r.release() }
        }
    }
}
