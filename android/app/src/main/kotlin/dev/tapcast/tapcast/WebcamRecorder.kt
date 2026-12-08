package dev.tapcast.tapcast

import android.annotation.SuppressLint
import android.content.Context
import android.hardware.camera2.CameraCaptureSession
import android.hardware.camera2.CameraCharacteristics
import android.hardware.camera2.CameraDevice
import android.hardware.camera2.CameraManager
import android.hardware.camera2.CaptureRequest
import android.media.MediaRecorder
import android.os.Build
import android.os.Handler
import android.os.HandlerThread
import android.os.SystemClock
import android.util.Log
import android.util.Size
import java.io.File

/**
 * Records the front camera to its own file alongside the screen recording, so
 * the editor can place it as a bubble afterwards.
 */
class WebcamRecorder(private val context: Context, private val output: String) {
    companion object {
        private const val TAG = "TapcastWebcam"
    }

    private val thread = HandlerThread("tapcast-camera").apply { start() }
    private val handler = Handler(thread.looper)
    private var camera: CameraDevice? = null
    private var session: CameraCaptureSession? = null
    private var recorder: MediaRecorder? = null

    /** elapsedRealtime when the camera recorder actually started. */
    @Volatile var startedAt = 0L
        private set
    @Volatile var running = false
        private set

    private fun frontCamera(manager: CameraManager): Pair<String, CameraCharacteristics>? =
        manager.cameraIdList.map { it to manager.getCameraCharacteristics(it) }
            .firstOrNull { it.second.get(CameraCharacteristics.LENS_FACING) == CameraCharacteristics.LENS_FACING_FRONT }

    @SuppressLint("MissingPermission")
    fun start(onFailed: (String) -> Unit) {
        val manager = context.getSystemService(CameraManager::class.java)
        val (id, chars) = frontCamera(manager) ?: run {
            onFailed("No front camera found")
            return
        }
        val map = chars.get(CameraCharacteristics.SCALER_STREAM_CONFIGURATION_MAP) ?: run {
            onFailed("Camera has no recording sizes")
            return
        }
        val sizes = map.getOutputSizes(MediaRecorder::class.java)
        val size = sizes.filter { it.width <= 1280 && it.height <= 1280 }
            .maxByOrNull { it.width * it.height } ?: Size(640, 480)
        val sensor = chars.get(CameraCharacteristics.SENSOR_ORIENTATION) ?: 270

        try {
            File(output).parentFile?.mkdirs()
            val rec = if (Build.VERSION.SDK_INT >= 31) MediaRecorder(context) else @Suppress("DEPRECATION") MediaRecorder()
            rec.setVideoSource(MediaRecorder.VideoSource.SURFACE)
            rec.setOutputFormat(MediaRecorder.OutputFormat.MPEG_4)
            rec.setOutputFile(output)
            rec.setVideoEncoder(MediaRecorder.VideoEncoder.H264)
            rec.setVideoSize(size.width, size.height)
            rec.setVideoFrameRate(30)
            rec.setVideoEncodingBitRate(4_000_000)
            // Portrait phone: the front sensor is mounted sideways.
            rec.setOrientationHint(sensor)
            rec.prepare()
            recorder = rec
        } catch (e: Exception) {
            Log.e(TAG, "Webcam recorder setup failed", e)
            onFailed(e.message ?: "Webcam setup failed")
            release()
            return
        }

        try {
            manager.openCamera(id, object : CameraDevice.StateCallback() {
                override fun onOpened(device: CameraDevice) {
                    camera = device
                    val surface = recorder!!.surface
                    @Suppress("DEPRECATION")
                    device.createCaptureSession(listOf(surface), object : CameraCaptureSession.StateCallback() {
                        override fun onConfigured(s: CameraCaptureSession) {
                            session = s
                            val request = device.createCaptureRequest(CameraDevice.TEMPLATE_RECORD).apply {
                                addTarget(surface)
                            }.build()
                            s.setRepeatingRequest(request, null, handler)
                            try {
                                recorder?.start()
                                startedAt = SystemClock.elapsedRealtime()
                                running = true
                            } catch (e: Exception) {
                                onFailed(e.message ?: "Webcam failed to start")
                                release()
                            }
                        }

                        override fun onConfigureFailed(s: CameraCaptureSession) {
                            onFailed("Webcam session failed")
                            release()
                        }
                    }, handler)
                }

                override fun onDisconnected(device: CameraDevice) {
                    device.close()
                }

                override fun onError(device: CameraDevice, error: Int) {
                    onFailed("Camera error $error")
                    release()
                }
            }, handler)
        } catch (e: Exception) {
            onFailed(e.message ?: "Could not open the camera")
            release()
        }
    }

    fun pause() = runCatching { if (running) recorder?.pause() }
    fun resume() = runCatching { if (running) recorder?.resume() }

    /** Stops and returns true if a usable file was written. */
    fun stop(): Boolean {
        var ok = false
        if (running) {
            ok = runCatching { recorder?.stop() }.isSuccess
        }
        release()
        if (!ok) File(output).delete()
        return ok
    }

    private fun release() {
        running = false
        runCatching { session?.close() }
        runCatching { camera?.close() }
        runCatching { recorder?.release() }
        session = null
        camera = null
        recorder = null
        thread.quitSafely()
    }
}
