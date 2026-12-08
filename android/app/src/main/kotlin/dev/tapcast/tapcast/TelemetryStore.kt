package dev.tapcast.tapcast

import android.os.SystemClock
import org.json.JSONArray
import org.json.JSONObject
import java.io.File

/**
 * Collects tap samples while a recording is running, in the same JSON shape
 * the editor reads (`<video>.cursor.json`, version 2). Times are recording
 * time with pauses removed; positions are normalized to the physical screen.
 */
object TelemetryStore {
    private const val TAP_HOLD_MS = 80L
    private const val LONG_PRESS_HOLD_MS = 400L
    private const val MAX_SAMPLES = 60 * 60 * 30

    private val lock = Any()
    private val samples = ArrayList<JSONObject>()

    @Volatile var active = false
        private set
    @Volatile var paused = false
        private set

    private var startedAt = 0L
    private var pausedAt = 0L
    private var pausedTotal = 0L
    private var screenWidth = 1f
    private var screenHeight = 1f
    private var lastX = 0.5
    private var lastY = 0.5

    fun start(width: Int, height: Int) = synchronized(lock) {
        samples.clear()
        screenWidth = width.coerceAtLeast(1).toFloat()
        screenHeight = height.coerceAtLeast(1).toFloat()
        startedAt = SystemClock.elapsedRealtime()
        pausedTotal = 0
        paused = false
        lastX = 0.5
        lastY = 0.5
        active = true
    }

    fun pause() = synchronized(lock) {
        if (!active || paused) return
        paused = true
        pausedAt = SystemClock.elapsedRealtime()
    }

    fun resume() = synchronized(lock) {
        if (!active || !paused) return
        pausedTotal += SystemClock.elapsedRealtime() - pausedAt
        paused = false
    }

    private fun elapsedMs(): Long = SystemClock.elapsedRealtime() - startedAt - pausedTotal

    private fun add(timeMs: Long, cx: Double, cy: Double, type: String) {
        if (samples.size >= MAX_SAMPLES) return
        samples.add(JSONObject().apply {
            put("timeMs", timeMs)
            put("cx", cx)
            put("cy", cy)
            put("interactionType", type)
            if (type == "click" || type == "mouseup") put("mouseButton", 1)
        })
    }

    /** A tap on screen pixel ([x], [y]); long presses hold the finger down longer. */
    fun addTap(x: Float, y: Float, longPress: Boolean) = synchronized(lock) {
        if (!active || paused) return
        val cx = (x / screenWidth).toDouble().coerceIn(0.0, 1.0)
        val cy = (y / screenHeight).toDouble().coerceIn(0.0, 1.0)
        // Accessibility events arrive just after the finger lifts.
        val upMs = elapsedMs()
        val hold = if (longPress) LONG_PRESS_HOLD_MS else TAP_HOLD_MS
        val downMs = (upMs - hold).coerceAtLeast(0)
        add(downMs, cx, cy, "click")
        add(upMs, cx, cy, "mouseup")
        lastX = cx
        lastY = cy
    }

    /** Zoom marker from the notification, placed at the last tap. */
    fun addZoomMarker() = synchronized(lock) {
        if (!active || paused) return
        add(elapsedMs(), lastX, lastY, "manual-zoom")
    }

    /** Stops collecting and writes the sidecar file next to [videoPath]. */
    fun finish(videoPath: String) = synchronized(lock) {
        active = false
        val sorted = samples.sortedBy { it.getLong("timeMs") }
        val json = JSONObject().apply {
            put("version", 2)
            put("samples", JSONArray(sorted))
        }
        File("$videoPath.cursor.json").writeText(json.toString(2))
        samples.clear()
    }

    fun abandon() = synchronized(lock) {
        active = false
        samples.clear()
    }
}
