package dev.tapcast.tapcast

import kotlin.math.roundToLong

/** Parses the Dart `export` method-channel arguments into [ExportParams]. */
internal object ExportArgs {
    fun parse(a: Map<*, *>): ExportParams {
        fun required(key: String): Any = a[key] ?: error("Missing export argument '$key'")
        fun int(key: String): Int = (required(key) as Number).toInt()
        fun string(key: String): String = required(key) as String
        fun optionalString(key: String): String? = (a[key] as? String)?.takeIf { it.isNotEmpty() }

        val clips = (a["clips"] as? List<*>).orEmpty().mapNotNull { it as? Map<*, *> }.map { c ->
            fun ms(key: String): Double = (c[key] as? Number)?.toDouble() ?: error("Export clip is missing '$key'")
            ExportClip(
                timelineStartUs = (ms("timelineStartMs") * 1000).roundToLong(),
                timelineEndUs = (ms("timelineEndMs") * 1000).roundToLong(),
                sourceStartUs = (ms("sourceStartMs") * 1000).roundToLong(),
                speed = number(c["speed"])?.toDouble()?.takeIf { it.isFinite() && it > 0.0 } ?: 1.0,
                volume = (number(c["volume"])?.toDouble()?.takeIf { it.isFinite() } ?: 1.0).coerceIn(0.0, 2.0),
                muted = c["muted"] == true,
            )
        }

        val backgroundVideo = optionalString("backgroundVideo")
        val background = optionalString("background")
        require(background != null || backgroundVideo != null) { "Missing export argument 'background'" }

        val touch = (a["touch"] as? Map<*, *>)?.let { t ->
            val cursorHeight = number(t["cursorHeight"])?.toFloat() ?: 0f
            TouchParams(
                cursorSprite = (t["cursorSprite"] as? String)?.takeIf { it.isNotEmpty() },
                cursorHotspot = floats(t["cursorHotspot"]).takeIf { it.size >= 2 } ?: floatArrayOf(0f, 0f),
                cursorHeight = cursorHeight,
                effect = number(t["effect"])?.toInt() ?: 0,
                // Default shadow colour #9CA3AF.
                effectColor = floats(t["effectColor"]).takeIf { it.size >= 3 }
                    ?: floatArrayOf(0x9C / 255f, 0xA3 / 255f, 0xAF / 255f),
                effectScale = number(t["effectScale"])?.toFloat() ?: 1f,
                effectOpacity = number(t["effectOpacity"])?.toFloat() ?: 1f,
                effectSize = number(t["effectSize"])?.toFloat() ?: cursorHeight,
                frames = floats(t["frames"]),
            )
        }

        val webcam = (a["webcam"] as? Map<*, *>)?.let { w ->
            val path = (w["path"] as? String)?.takeIf { it.isNotEmpty() } ?: return@let null
            WebcamParams(
                path = path,
                offsetUs = ((number(w["offsetMs"])?.toDouble() ?: 0.0) * 1000).roundToLong(),
                rotation = number(w["rotation"])?.toInt(),
                mirror = w["mirror"] != false,
                shape = number(w["shape"])?.toInt() ?: 0,
                roundness = number(w["roundness"])?.toFloat() ?: 20f,
                shadow = number(w["shadow"])?.toFloat() ?: 0.2f,
                rim = w["rim"] != false,
                crop = floats(w["crop"]).takeIf { it.size >= 4 } ?: floatArrayOf(0f, 0f, 1f, 1f),
                frames = floats(w["frames"]),
            )
        }

        return ExportParams(
            input = string("input"),
            output = string("output"),
            width = int("width"),
            height = int("height"),
            fps = int("fps"),
            bitrate = int("bitrate"),
            keyframeSeconds = (required("keyframeSeconds") as Number).toDouble(),
            durationUs = (required("durationMs") as Number).toLong() * 1000,
            clips = clips,
            backgroundPath = background,
            frame = floats(required("frame")),
            crop = floats(required("crop")),
            radius = (required("radius") as Number).toFloat(),
            shadows = floats(a["shadows"]),
            camera = floats(a["camera"]),
            rotation = number(a["rotation"])?.toInt() ?: 0,
            includeAudio = a["audio"] as? Boolean ?: true,
            shadowRect = floats(a["shadowRect"]).takeIf { it.size >= 4 },
            contentRect = floats(a["contentRect"]).takeIf { it.size >= 4 },
            statusFrost = a["statusFrost"] == true,
            shadowRadius = number(a["shadowRadius"])?.toFloat(),
            deviceOverlayPath = optionalString("deviceOverlay"),
            backgroundVideoPath = backgroundVideo,
            touch = touch,
            webcam = webcam,
        )
    }

    private fun number(v: Any?): Number? = v as? Number

    /** Accepts a Dart List<num>, Float32List, Float64List or Int32List. */
    fun floats(v: Any?): FloatArray = when (v) {
        is FloatArray -> v
        is DoubleArray -> FloatArray(v.size) { v[it].toFloat() }
        is IntArray -> FloatArray(v.size) { v[it].toFloat() }
        is LongArray -> FloatArray(v.size) { v[it].toFloat() }
        is List<*> -> FloatArray(v.size) { (v[it] as? Number)?.toFloat() ?: 0f }
        else -> FloatArray(0)
    }
}
