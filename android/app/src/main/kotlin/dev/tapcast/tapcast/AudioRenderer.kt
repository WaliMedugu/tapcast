package dev.tapcast.tapcast

import android.media.AudioFormat
import android.media.MediaCodec
import android.media.MediaCodecInfo
import android.media.MediaExtractor
import android.media.MediaFormat
import android.media.MediaMuxer
import java.nio.ByteBuffer
import java.nio.ByteOrder
import kotlin.math.min
import kotlin.math.roundToLong

/**
 * Renders the edited soundtrack (per-clip speed, volume and mute) into a
 * standalone AAC `.m4a`: decodes the source audio to PCM, takes each clip's
 * source range, applies its gain, resamples by its speed with linear
 * interpolation (pitch follows speed) and lays the clips out in timeline order,
 * padding gaps with silence so every clip lands exactly on its timeline slot.
 */
internal class AudioRenderer(
    private val input: String,
    private val output: String,
    /** Sorted by timeline start. */
    private val clips: List<ExportClip>,
    private val durationUs: Long,
    private val isCancelled: () -> Boolean,
) {
    /** Returns true when [output] was written and holds an audio track. */
    fun render(): Boolean {
        val extractor = MediaExtractor()
        var decoder: MediaCodec? = null
        val sink = AacSink(output, isCancelled)
        try {
            extractor.setDataSource(input)
            val track = (0 until extractor.trackCount).firstOrNull {
                extractor.getTrackFormat(it).getString(MediaFormat.KEY_MIME)?.startsWith("audio/") == true
            } ?: return false
            extractor.selectTrack(track)
            val format = extractor.getTrackFormat(track)
            val dec = MediaCodec.createDecoderByType(format.getString(MediaFormat.KEY_MIME)!!)
            decoder = dec
            dec.configure(format, null, null, 0)
            dec.start()

            var inRate = format.getInteger(MediaFormat.KEY_SAMPLE_RATE)
            var inChannels = format.getInteger(MediaFormat.KEY_CHANNEL_COUNT)
            var floatPcm = false
            // Flushing before the first output would drop the codec-specific data, so only flush once used.
            var decoderUsed = false
            val info = MediaCodec.BufferInfo()

            fun outRate() = if (sink.started) sink.rate else inRate
            fun usToFrames(us: Long) = (us.toDouble() * outRate() / 1_000_000.0).roundToLong()
            fun ensureSink() {
                if (!sink.started) sink.start(inRate, inChannels.coerceIn(1, 2))
            }

            for (clip in clips) {
                val endUs = min(clip.timelineEndUs, durationUs)
                if (endUs <= clip.timelineStartUs) continue
                val gain = if (clip.muted) 0f else clip.volume.toFloat().coerceIn(0f, 2f)
                val speed = clip.speed.coerceAtLeast(0.01)

                extractor.seekTo((clip.sourceStartUs - 100_000).coerceAtLeast(0), MediaExtractor.SEEK_TO_PREVIOUS_SYNC)
                if (decoderUsed) dec.flush()
                decoderUsed = true
                var inputDone = false
                var outputDone = false
                var sourceDone = false
                var idle = 0
                var resampler: Resampler? = null
                var keptFrames = 0L // input frames fed to the resampler (incl. inserted silence)

                // The rate is only final once the decoder has spoken; leading padding waits for it.
                var clipStartFrame = -1L
                var clipEndFrame = -1L
                fun beginClip() {
                    if (resampler != null) return
                    ensureSink()
                    clipStartFrame = usToFrames(clip.timelineStartUs)
                    clipEndFrame = usToFrames(endUs)
                    sink.padTo(clipStartFrame)
                    resampler = Resampler(sink, sink.channels, speed * inRate / sink.rate, clipEndFrame)
                }

                while (!outputDone && !sourceDone && (clipEndFrame < 0 || sink.frames < clipEndFrame)) {
                    if (isCancelled()) throw ExportCancelled()
                    var progressed = false
                    if (!inputDone) {
                        val index = dec.dequeueInputBuffer(5_000)
                        if (index >= 0) {
                            progressed = true
                            val buffer = dec.getInputBuffer(index)!!
                            val size = extractor.readSampleData(buffer, 0)
                            if (size < 0 || extractor.sampleTime > clip.sourceEndUs + 200_000) {
                                dec.queueInputBuffer(index, 0, 0, 0, MediaCodec.BUFFER_FLAG_END_OF_STREAM)
                                inputDone = true
                            } else {
                                dec.queueInputBuffer(index, 0, size, extractor.sampleTime, 0)
                                extractor.advance()
                            }
                        }
                    }
                    val out = dec.dequeueOutputBuffer(info, 5_000)
                    when {
                        out == MediaCodec.INFO_OUTPUT_FORMAT_CHANGED -> {
                            progressed = true
                            val f = dec.outputFormat
                            inRate = f.getInteger(MediaFormat.KEY_SAMPLE_RATE)
                            inChannels = f.getInteger(MediaFormat.KEY_CHANNEL_COUNT)
                            floatPcm = f.containsKey(MediaFormat.KEY_PCM_ENCODING) &&
                                f.getInteger(MediaFormat.KEY_PCM_ENCODING) == AudioFormat.ENCODING_PCM_FLOAT
                            resampler?.step = speed * inRate / sink.rate
                        }
                        out >= 0 -> {
                            progressed = true
                            if (info.flags and MediaCodec.BUFFER_FLAG_END_OF_STREAM != 0) outputDone = true
                            if (info.size > 0) {
                                beginClip()
                                val r = resampler!!
                                val data = dec.getOutputBuffer(out)!!.order(ByteOrder.nativeOrder())
                                val bytesPerSample = if (floatPcm) 4 else 2
                                val frameCount = info.size / (bytesPerSample * inChannels)
                                val frameUs = 1_000_000.0 / inRate
                                var f = 0
                                // Skip decoded audio before the clip.
                                while (f < frameCount && info.presentationTimeUs + f * frameUs < clip.sourceStartUs) f++
                                if (f < frameCount) {
                                    val firstUs = info.presentationTimeUs + f * frameUs
                                    if (firstUs >= clip.sourceEndUs) {
                                        sourceDone = true
                                    } else {
                                        // Fill holes in the source audio (late start, dropped packets) with silence.
                                        val expected = ((firstUs - clip.sourceStartUs) * inRate / 1_000_000.0).roundToLong()
                                        if (expected - keptFrames > inRate / 50) {
                                            r.pushSilence(expected - keptFrames)
                                            keptFrames = expected
                                        }
                                        val outCh = sink.channels
                                        val frame = FloatArray(outCh)
                                        while (f < frameCount) {
                                            if (info.presentationTimeUs + f * frameUs >= clip.sourceEndUs) {
                                                sourceDone = true
                                                break
                                            }
                                            val base = info.offset + f * inChannels * bytesPerSample
                                            val s0: Float
                                            val s1: Float
                                            if (floatPcm) {
                                                s0 = data.getFloat(base)
                                                s1 = if (inChannels >= 2) data.getFloat(base + 4) else s0
                                            } else {
                                                s0 = data.getShort(base) / 32768f
                                                s1 = if (inChannels >= 2) data.getShort(base + 2) / 32768f else s0
                                            }
                                            if (outCh == 1) {
                                                frame[0] = (s0 + s1) * 0.5f
                                            } else {
                                                frame[0] = s0
                                                frame[1] = s1
                                            }
                                            for (c in 0 until outCh) frame[c] *= gain
                                            r.push(frame)
                                            keptFrames++
                                            f++
                                        }
                                    }
                                }
                            }
                            dec.releaseOutputBuffer(out, false)
                        }
                    }
                    if (progressed) idle = 0 else if (++idle > 2000) error("The audio decoder stopped responding")
                }
                // Short or silent source: hold the clip's slot with silence.
                if (clipEndFrame < 0) {
                    ensureSink()
                    clipEndFrame = usToFrames(endUs)
                }
                sink.padTo(clipEndFrame)
            }
            if (!sink.started) return false
            sink.padTo(usToFrames(durationUs))
            return sink.finish()
        } finally {
            decoder?.let { d ->
                runCatching { d.stop() }
                runCatching { d.release() }
            }
            runCatching { extractor.release() }
            sink.release()
        }
    }

    /** Linear-interpolation resampler: output frame m reads input position m * step. */
    private class Resampler(
        private val sink: AacSink,
        private val channels: Int,
        var step: Double,
        private val limit: Long,
    ) {
        private val prev = FloatArray(channels)
        private var hasPrev = false
        private var inIndex = 0L // index the next pushed frame gets
        private var outPos = 0.0 // input position of the next output frame
        private val mixed = FloatArray(channels)
        private val zero = FloatArray(channels)

        fun push(frame: FloatArray) {
            if (hasPrev) {
                val prevIndex = (inIndex - 1).toDouble()
                while (outPos < inIndex && sink.frames < limit) {
                    val t = (outPos - prevIndex).toFloat()
                    for (c in 0 until channels) mixed[c] = prev[c] + (frame[c] - prev[c]) * t
                    sink.put(mixed)
                    outPos += step
                }
            }
            System.arraycopy(frame, 0, prev, 0, channels)
            hasPrev = true
            inIndex++
        }

        fun pushSilence(frames: Long) {
            var i = 0L
            // Past the clip's slot nothing more is written, so stop early.
            while (i < frames && sink.frames < limit) {
                push(zero)
                i++
            }
        }
    }
}

/** 16-bit PCM in, AAC-LC 128 kbps out, into its own MP4 container. */
internal class AacSink(private val path: String, private val isCancelled: () -> Boolean) {
    var rate = 0
        private set
    var channels = 0
        private set
    /** PCM frames accepted so far. */
    var frames = 0L
        private set
    val started get() = encoder != null

    private var encoder: MediaCodec? = null
    private var muxer: MediaMuxer? = null
    private var track = -1
    private var muxerStarted = false
    private var wroteSamples = false
    private val info = MediaCodec.BufferInfo()
    private val chunkFrames = 1024
    private var pcm = ShortArray(0)
    private var pcmFrames = 0
    private var queuedFrames = 0L

    fun start(rate: Int, channels: Int) {
        this.rate = rate
        this.channels = channels
        pcm = ShortArray(chunkFrames * channels)
        val format = MediaFormat.createAudioFormat(MediaFormat.MIMETYPE_AUDIO_AAC, rate, channels).apply {
            setInteger(MediaFormat.KEY_AAC_PROFILE, MediaCodecInfo.CodecProfileLevel.AACObjectLC)
            setInteger(MediaFormat.KEY_BIT_RATE, 128_000)
            setInteger(MediaFormat.KEY_MAX_INPUT_SIZE, 16 * 1024)
        }
        val enc = MediaCodec.createEncoderByType(MediaFormat.MIMETYPE_AUDIO_AAC)
        encoder = enc
        enc.configure(format, null, null, MediaCodec.CONFIGURE_FLAG_ENCODE)
        enc.start()
        muxer = MediaMuxer(path, MediaMuxer.OutputFormat.MUXER_OUTPUT_MPEG_4)
    }

    fun put(frame: FloatArray) {
        val base = pcmFrames * channels
        for (c in 0 until channels) {
            val v = (frame[c] * 32767f).coerceIn(-32768f, 32767f)
            pcm[base + c] = v.toInt().toShort()
        }
        pcmFrames++
        frames++
        if (pcmFrames == chunkFrames) submit(false)
    }

    private val silence = FloatArray(2)

    fun padTo(target: Long) {
        while (frames < target) put(silence)
    }

    private fun submit(endOfStream: Boolean) {
        val enc = encoder ?: return
        var offset = 0
        do {
            var index: Int
            var waits = 0
            while (true) {
                if (isCancelled()) throw ExportCancelled()
                index = enc.dequeueInputBuffer(10_000)
                if (index >= 0) break
                drain(false)
                if (++waits > 1000) error("The audio encoder stopped responding")
            }
            val buffer = enc.getInputBuffer(index)!!
            buffer.clear()
            val n = min((buffer.capacity() / (2 * channels)), pcmFrames - offset)
            buffer.order(ByteOrder.nativeOrder()).asShortBuffer().put(pcm, offset * channels, n * channels)
            val pts = queuedFrames * 1_000_000L / rate
            offset += n
            queuedFrames += n
            val last = endOfStream && offset >= pcmFrames
            enc.queueInputBuffer(index, 0, n * 2 * channels, pts, if (last) MediaCodec.BUFFER_FLAG_END_OF_STREAM else 0)
            drain(false)
        } while (offset < pcmFrames)
        pcmFrames = 0
    }

    private fun drain(endOfStream: Boolean) {
        val enc = encoder ?: return
        val mux = muxer ?: return
        var waits = 0
        while (true) {
            val index = enc.dequeueOutputBuffer(info, if (endOfStream) 10_000 else 0)
            when {
                index == MediaCodec.INFO_TRY_AGAIN_LATER -> {
                    if (!endOfStream) return
                    if (isCancelled()) throw ExportCancelled()
                    if (++waits > 1000) error("The audio encoder did not finish")
                }
                index == MediaCodec.INFO_OUTPUT_FORMAT_CHANGED -> {
                    check(!muxerStarted) { "Audio encoder format changed twice" }
                    track = mux.addTrack(enc.outputFormat)
                    mux.start()
                    muxerStarted = true
                }
                index >= 0 -> {
                    val data: ByteBuffer = enc.getOutputBuffer(index)!!
                    if (info.flags and MediaCodec.BUFFER_FLAG_CODEC_CONFIG != 0) info.size = 0
                    if (info.size > 0 && muxerStarted) {
                        data.position(info.offset)
                        data.limit(info.offset + info.size)
                        mux.writeSampleData(track, data, info)
                        wroteSamples = true
                    }
                    enc.releaseOutputBuffer(index, false)
                    if (info.flags and MediaCodec.BUFFER_FLAG_END_OF_STREAM != 0) return
                }
            }
        }
    }

    /** Flushes, closes the file and reports whether it holds audio. */
    fun finish(): Boolean {
        if (encoder == null) return false
        // Always send end-of-stream, even with no buffered PCM (an empty EOS buffer).
        if (pcmFrames > 0) {
            submit(true)
        } else {
            val enc = encoder!!
            var index: Int
            var waits = 0
            while (true) {
                index = enc.dequeueInputBuffer(10_000)
                if (index >= 0) break
                drain(false)
                if (++waits > 1000) error("The audio encoder stopped responding")
            }
            enc.queueInputBuffer(index, 0, 0, queuedFrames * 1_000_000L / rate, MediaCodec.BUFFER_FLAG_END_OF_STREAM)
        }
        drain(true)
        val stopped = muxerStarted && runCatching { muxer!!.stop() }.isSuccess
        muxerStarted = false
        val ok = stopped && wroteSamples
        release()
        return ok
    }

    fun release() {
        encoder?.let { e ->
            runCatching { e.stop() }
            runCatching { e.release() }
        }
        encoder = null
        muxer?.let { m ->
            if (muxerStarted) runCatching { m.stop() }
            runCatching { m.release() }
        }
        muxer = null
        muxerStarted = false
    }
}
