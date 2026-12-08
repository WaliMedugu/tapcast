package dev.tapcast.tapcast

import android.app.Activity
import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.app.Service
import android.content.Context
import android.content.Intent
import android.content.pm.ServiceInfo
import android.hardware.display.DisplayManager
import android.hardware.display.VirtualDisplay
import android.media.MediaCodecList
import android.media.MediaFormat
import android.media.MediaRecorder
import android.media.projection.MediaProjection
import android.media.projection.MediaProjectionManager
import android.os.Build
import android.os.Handler
import android.os.IBinder
import android.os.Looper
import android.util.Log
import android.view.WindowManager
import java.io.File
import kotlin.math.max
import kotlin.math.roundToInt

/**
 * Foreground service that owns the screen capture: MediaProjection mirrors the
 * screen into a MediaRecorder surface (H.264 video + optional AAC microphone).
 */
class RecorderService : Service() {
    companion object {
        private const val TAG = "TapcastRecorder"
        const val ACTION_START = "dev.tapcast.START"
        const val ACTION_STOP = "dev.tapcast.STOP"
        const val ACTION_PAUSE = "dev.tapcast.PAUSE"
        const val ACTION_RESUME = "dev.tapcast.RESUME"
        const val ACTION_MARK = "dev.tapcast.MARK"

        const val EXTRA_RESULT_CODE = "resultCode"
        const val EXTRA_RESULT_DATA = "resultData"
        const val EXTRA_OUTPUT = "output"
        const val EXTRA_MIC = "mic"
        const val EXTRA_FPS = "fps"
        const val EXTRA_MAX_EDGE = "maxEdge"
        const val EXTRA_COUNTDOWN = "countdown"
        const val EXTRA_WEBCAM = "webcam"
        const val ACTION_STOP_FROM_NOTIFICATION = "dev.tapcast.STOP_FROM_NOTIFICATION"

        private const val CHANNEL_ID = "recording"
        private const val NOTIFICATION_ID = 41

        @Volatile var state: String = "idle"
            private set
        @Volatile var output: String? = null
            private set

        /** Set by the activity; called on the main thread. */
        var listener: ((Map<String, Any?>) -> Unit)? = null
    }

    private val handler = Handler(Looper.getMainLooper())
    private var projection: MediaProjection? = null
    private var recorder: MediaRecorder? = null
    private var display: VirtualDisplay? = null
    private var countdownLeft = 0
    private var webcam: WebcamRecorder? = null
    private var webcamWanted = false
    private var screenStartedAt = 0L
    private var finishing = false

    override fun onBind(intent: Intent?): IBinder? = null

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        when (intent?.action) {
            ACTION_START -> start(intent)
            ACTION_STOP -> finish(cancelled = false)
            ACTION_PAUSE -> pause()
            ACTION_RESUME -> resume()
            ACTION_MARK -> TelemetryStore.addZoomMarker()
        }
        return START_NOT_STICKY
    }

    private fun emit(event: String, extra: Map<String, Any?> = emptyMap()) {
        val payload = mapOf("event" to event, "state" to state, "output" to output) + extra
        handler.post { listener?.invoke(payload) }
    }

    private fun start(intent: Intent) {
        if (state != "idle") return
        val resultCode = intent.getIntExtra(EXTRA_RESULT_CODE, Activity.RESULT_CANCELED)
        @Suppress("DEPRECATION")
        val data: Intent? = if (Build.VERSION.SDK_INT >= 33) {
            intent.getParcelableExtra(EXTRA_RESULT_DATA, Intent::class.java)
        } else {
            intent.getParcelableExtra(EXTRA_RESULT_DATA)
        }
        val path = intent.getStringExtra(EXTRA_OUTPUT)
        val mic = intent.getBooleanExtra(EXTRA_MIC, true)
        val fps = intent.getIntExtra(EXTRA_FPS, 30)
        val maxEdge = intent.getIntExtra(EXTRA_MAX_EDGE, 1920)
        countdownLeft = intent.getIntExtra(EXTRA_COUNTDOWN, 3)
        webcamWanted = intent.getBooleanExtra(EXTRA_WEBCAM, false)
        if (data == null || path == null) {
            stopSelf()
            return
        }
        output = path
        state = "countdown"
        createChannel()
        // Android 14 requires the service to be in the foreground before the projection starts.
        val type = ServiceInfo.FOREGROUND_SERVICE_TYPE_MEDIA_PROJECTION or
            (if (mic && Build.VERSION.SDK_INT >= 30) ServiceInfo.FOREGROUND_SERVICE_TYPE_MICROPHONE else 0) or
            (if (webcamWanted && Build.VERSION.SDK_INT >= 30) ServiceInfo.FOREGROUND_SERVICE_TYPE_CAMERA else 0)
        try {
            startForeground(NOTIFICATION_ID, buildNotification(), type)
        } catch (e: Exception) {
            Log.e(TAG, "startForeground failed", e)
            fail("Could not start recording: ${e.message}")
            return
        }

        val manager = getSystemService(MediaProjectionManager::class.java)
        val proj = try {
            manager.getMediaProjection(resultCode, data)
        } catch (e: Exception) {
            null
        }
        if (proj == null) {
            fail("Screen capture permission was not granted.")
            return
        }
        projection = proj
        proj.registerCallback(object : MediaProjection.Callback() {
            override fun onStop() {
                // The user stopped sharing from the system UI.
                handler.post { finish(cancelled = false) }
            }
        }, handler)
        emit("state")
        tickCountdown(mic, fps, maxEdge)
    }

    private fun tickCountdown(mic: Boolean, fps: Int, maxEdge: Int) {
        if (state != "countdown") return
        if (countdownLeft <= 0) {
            begin(mic, fps, maxEdge)
            return
        }
        updateNotification()
        countdownLeft -= 1
        handler.postDelayed({ tickCountdown(mic, fps, maxEdge) }, 1000)
    }

    private fun screenSize(): Pair<Int, Int> {
        val wm = getSystemService(WindowManager::class.java)
        return if (Build.VERSION.SDK_INT >= 30) {
            val bounds = wm.maximumWindowMetrics.bounds
            bounds.width() to bounds.height()
        } else {
            val metrics = android.util.DisplayMetrics()
            @Suppress("DEPRECATION")
            wm.defaultDisplay.getRealMetrics(metrics)
            metrics.widthPixels to metrics.heightPixels
        }
    }

    /** Largest size ≤ [maxEdge] on the long side that the H.264 encoder accepts. */
    private fun encodeSize(screenW: Int, screenH: Int, maxEdge: Int, fps: Int): Pair<Int, Int> {
        val caps = MediaCodecList(MediaCodecList.REGULAR_CODECS).codecInfos
            .filter { it.isEncoder && it.supportedTypes.any { t -> t.equals(MediaFormat.MIMETYPE_VIDEO_AVC, true) } }
            .mapNotNull { runCatching { it.getCapabilitiesForType(MediaFormat.MIMETYPE_VIDEO_AVC).videoCapabilities }.getOrNull() }
        var scale = minOf(1.0, maxEdge.toDouble() / max(screenW, screenH))
        repeat(30) {
            val w = ((screenW * scale) / 16).roundToInt() * 16
            val h = ((screenH * scale) / 16).roundToInt() * 16
            if (w >= 16 && h >= 16 && (caps.isEmpty() || caps.any {
                    runCatching { it.areSizeAndRateSupported(w, h, fps.toDouble()) }.getOrDefault(false)
                })) {
                return w to h
            }
            scale *= 0.9
        }
        return 720 to 1280
    }

    private fun begin(mic: Boolean, fps: Int, maxEdge: Int) {
        val proj = projection ?: return
        val path = output ?: return
        val (screenW, screenH) = screenSize()
        val (w, h) = encodeSize(screenW, screenH, maxEdge, fps)
        val dpi = resources.displayMetrics.densityDpi
        val bitrate = (w.toLong() * h * fps * 0.15).toInt().coerceIn(4_000_000, 24_000_000)

        try {
            File(path).parentFile?.mkdirs()
            val rec = if (Build.VERSION.SDK_INT >= 31) MediaRecorder(this) else @Suppress("DEPRECATION") MediaRecorder()
            if (mic) rec.setAudioSource(MediaRecorder.AudioSource.MIC)
            rec.setVideoSource(MediaRecorder.VideoSource.SURFACE)
            rec.setOutputFormat(MediaRecorder.OutputFormat.MPEG_4)
            rec.setOutputFile(path)
            rec.setVideoEncoder(MediaRecorder.VideoEncoder.H264)
            rec.setVideoSize(w, h)
            rec.setVideoFrameRate(fps)
            rec.setVideoEncodingBitRate(bitrate)
            if (mic) {
                rec.setAudioEncoder(MediaRecorder.AudioEncoder.AAC)
                rec.setAudioSamplingRate(44100)
                rec.setAudioChannels(1)
                rec.setAudioEncodingBitRate(128_000)
            }
            rec.prepare()
            display = proj.createVirtualDisplay(
                "Tapcast", w, h, dpi,
                DisplayManager.VIRTUAL_DISPLAY_FLAG_AUTO_MIRROR,
                rec.surface, null, handler,
            )
            rec.start()
            recorder = rec
        } catch (e: Exception) {
            Log.e(TAG, "Recorder setup failed", e)
            fail("Could not start the recorder: ${e.message}")
            return
        }
        TelemetryStore.start(screenW, screenH)
        writeMeta(path, screenW, screenH)
        screenStartedAt = android.os.SystemClock.elapsedRealtime()
        if (webcamWanted) {
            webcam = WebcamRecorder(this, "$path.webcam.mp4").also { cam ->
                cam.start { message -> handler.post { emit("warning", mapOf("message" to "Webcam: $message")) } }
            }
        }
        state = "recording"
        updateNotification()
        emit("state")
    }

    private fun pause() {
        if (state != "recording") return
        runCatching { recorder?.pause() }
        webcam?.pause()
        TelemetryStore.pause()
        state = "paused"
        updateNotification()
        emit("state")
    }

    private fun resume() {
        if (state != "paused") return
        runCatching { recorder?.resume() }
        webcam?.resume()
        TelemetryStore.resume()
        state = "recording"
        updateNotification()
        emit("state")
    }

    private fun finish(cancelled: Boolean) {
        if (finishing || state == "idle") return
        finishing = true
        handler.removeCallbacksAndMessages(null)
        val path = output
        val wasRecording = recorder != null
        var ok = false
        try {
            recorder?.stop()
            ok = wasRecording && !cancelled
        } catch (e: Exception) {
            // stop() throws when no frames were captured.
            Log.w(TAG, "Recorder stop failed", e)
        }
        runCatching { recorder?.release() }
        runCatching { display?.release() }
        runCatching { projection?.stop() }
        recorder = null
        display = null
        projection = null
        val cam = webcam
        webcam = null
        val camOk = cam?.stop() == true

        if (ok && path != null) {
            if (camOk && cam != null) {
                // Webcam started slightly after the screen; the editor shifts it by this much.
                java.io.File("$path.webcam.json").writeText(
                    org.json.JSONObject().put("offsetMs", cam.startedAt - screenStartedAt).toString(),
                )
            } else {
                java.io.File("$path.webcam.mp4").delete()
            }
            TelemetryStore.finish(path)
            runCatching { MediaTools.writeThumbnail(path, "$path.thumb.jpg") }
        } else {
            TelemetryStore.abandon()
            path?.let { File(it).delete() }
        }
        state = "idle"
        emit(if (ok) "finished" else "cancelled")
        if (ok) {
            runCatching {
                startActivity(
                    Intent(this, MainActivity::class.java)
                        .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_REORDER_TO_FRONT or Intent.FLAG_ACTIVITY_SINGLE_TOP),
                )
            }
        }
        output = null
        stopForeground(STOP_FOREGROUND_REMOVE)
        stopSelf()
        finishing = false
    }

    private fun fail(message: String) {
        handler.removeCallbacksAndMessages(null)
        webcam?.stop()
        webcam = null
        runCatching { recorder?.release() }
        runCatching { display?.release() }
        runCatching { projection?.stop() }
        recorder = null
        display = null
        projection = null
        TelemetryStore.abandon()
        output?.let { File(it).delete() }
        state = "idle"
        emit("error", mapOf("message" to message))
        output = null
        stopForeground(STOP_FOREGROUND_REMOVE)
        stopSelf()
    }

    override fun onDestroy() {
        if (state != "idle") finish(cancelled = false)
        super.onDestroy()
    }

    // ------------------------------------------------------------ notification

    private fun createChannel() {
        val nm = getSystemService(NotificationManager::class.java)
        if (nm.getNotificationChannel(CHANNEL_ID) == null) {
            nm.createNotificationChannel(
                NotificationChannel(CHANNEL_ID, "Recording", NotificationManager.IMPORTANCE_LOW).apply {
                    description = "Controls for an ongoing screen recording"
                    setShowBadge(false)
                },
            )
        }
    }

    private fun action(label: String, action: String, code: Int): Notification.Action {
        val pi = PendingIntent.getService(
            this, code, Intent(this, RecorderService::class.java).setAction(action),
            PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT,
        )
        return Notification.Action.Builder(null, label, pi).build()
    }

    /** Stop goes through the activity so the app comes straight back to the front. */
    private fun stopAction(): Notification.Action {
        val pi = PendingIntent.getActivity(
            this, 9,
            Intent(this, MainActivity::class.java)
                .setAction(ACTION_STOP_FROM_NOTIFICATION)
                .addFlags(Intent.FLAG_ACTIVITY_SINGLE_TOP or Intent.FLAG_ACTIVITY_REORDER_TO_FRONT),
            PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT,
        )
        return Notification.Action.Builder(null, "Stop", pi).build()
    }

    /** Status/navigation bar sizes, so the editor can hide them from the video. */
    private fun writeMeta(path: String, screenW: Int, screenH: Int) {
        fun dimen(name: String): Int {
            val id = resources.getIdentifier(name, "dimen", "android")
            return if (id > 0) resources.getDimensionPixelSize(id) else 0
        }
        runCatching {
            java.io.File("$path.meta.json").writeText(
                org.json.JSONObject()
                    .put("screenWidth", screenW)
                    .put("screenHeight", screenH)
                    .put("statusBarPx", dimen("status_bar_height"))
                    .put("navBarPx", dimen("navigation_bar_height"))
                    .put("model", Build.MODEL)
                    .toString(),
            )
        }
    }

    private fun buildNotification(): Notification {
        val open = PendingIntent.getActivity(
            this, 0, Intent(this, MainActivity::class.java).addFlags(Intent.FLAG_ACTIVITY_SINGLE_TOP),
            PendingIntent.FLAG_IMMUTABLE,
        )
        val title = when (state) {
            "countdown" -> "Recording starts in ${countdownLeft}…"
            "paused" -> "Recording paused"
            else -> "Recording your screen"
        }
        val builder = Notification.Builder(this, CHANNEL_ID)
            .setSmallIcon(android.R.drawable.presence_video_online)
            .setContentTitle(title)
            .setContentText("Tap Stop to finish and open the editor.")
            .setContentIntent(open)
            .setOngoing(true)
            .setCategory(Notification.CATEGORY_SERVICE)
        when (state) {
            "recording" -> builder
                .addAction(stopAction())
                .addAction(action("Pause", ACTION_PAUSE, 2))
            "paused" -> builder
                .addAction(stopAction())
                .addAction(action("Resume", ACTION_RESUME, 2))
            else -> builder.addAction(action("Cancel", ACTION_STOP, 1))
        }
        return builder.build()
    }

    private fun updateNotification() {
        getSystemService(NotificationManager::class.java).notify(NOTIFICATION_ID, buildNotification())
    }
}

fun Context.recorderIntent(action: String) = Intent(this, RecorderService::class.java).setAction(action)
