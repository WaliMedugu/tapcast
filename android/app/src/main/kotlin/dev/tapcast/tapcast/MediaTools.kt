package dev.tapcast.tapcast

import android.content.ContentValues
import android.content.Context
import android.graphics.Bitmap
import android.media.MediaCodecList
import android.media.MediaFormat
import android.media.MediaMetadataRetriever
import android.provider.MediaStore
import java.io.File
import java.io.FileOutputStream
import kotlin.math.max
import kotlin.math.roundToInt

object MediaTools {
    /** Duration and display-oriented size (rotation already applied). */
    fun probe(path: String): Map<String, Any> {
        val r = MediaMetadataRetriever()
        try {
            r.setDataSource(path)
            val duration = r.extractMetadata(MediaMetadataRetriever.METADATA_KEY_DURATION)?.toLongOrNull() ?: 0L
            val w = r.extractMetadata(MediaMetadataRetriever.METADATA_KEY_VIDEO_WIDTH)?.toIntOrNull() ?: 0
            val h = r.extractMetadata(MediaMetadataRetriever.METADATA_KEY_VIDEO_HEIGHT)?.toIntOrNull() ?: 0
            val rotation = r.extractMetadata(MediaMetadataRetriever.METADATA_KEY_VIDEO_ROTATION)?.toIntOrNull() ?: 0
            val hasAudio = r.extractMetadata(MediaMetadataRetriever.METADATA_KEY_HAS_AUDIO) == "yes"
            val swap = rotation % 180 != 0
            return mapOf(
                "durationMs" to duration,
                "width" to if (swap) h else w,
                "height" to if (swap) w else h,
                "rotation" to rotation,
                "hasAudio" to hasAudio,
            )
        } finally {
            r.release()
        }
    }

    fun writeThumbnail(path: String, out: String, maxEdge: Int = 480) {
        val r = MediaMetadataRetriever()
        try {
            r.setDataSource(path)
            val duration = r.extractMetadata(MediaMetadataRetriever.METADATA_KEY_DURATION)?.toLongOrNull() ?: 0L
            val atUs = minOf(500L, duration / 2) * 1000
            val frame = r.getFrameAtTime(atUs, MediaMetadataRetriever.OPTION_CLOSEST_SYNC) ?: return
            val scale = minOf(1f, maxEdge.toFloat() / max(frame.width, frame.height))
            val scaled = Bitmap.createScaledBitmap(
                frame, (frame.width * scale).roundToInt().coerceAtLeast(1),
                (frame.height * scale).roundToInt().coerceAtLeast(1), true,
            )
            FileOutputStream(out).use { scaled.compress(Bitmap.CompressFormat.JPEG, 85, it) }
        } finally {
            r.release()
        }
    }

    /** Copies an MP4 into Movies/Tapcast and returns its content URI. */
    fun saveToGallery(context: Context, path: String, displayName: String): String {
        val resolver = context.contentResolver
        val values = ContentValues().apply {
            put(MediaStore.Video.Media.DISPLAY_NAME, displayName)
            put(MediaStore.Video.Media.MIME_TYPE, "video/mp4")
            put(MediaStore.Video.Media.RELATIVE_PATH, "Movies/Tapcast")
            put(MediaStore.Video.Media.IS_PENDING, 1)
        }
        val collection = MediaStore.Video.Media.getContentUri(MediaStore.VOLUME_EXTERNAL_PRIMARY)
        val uri = resolver.insert(collection, values) ?: error("Could not create a gallery entry")
        try {
            resolver.openOutputStream(uri)?.use { out -> File(path).inputStream().use { it.copyTo(out) } }
                ?: error("Could not open the gallery entry")
            values.clear()
            values.put(MediaStore.Video.Media.IS_PENDING, 0)
            resolver.update(uri, values, null, null)
        } catch (e: Exception) {
            resolver.delete(uri, null, null)
            throw e
        }
        return uri.toString()
    }

    /** [count] evenly spaced JPEG frames (cached) for the timeline film strip. */
    fun filmstrip(path: String, outDir: String, count: Int): List<String> {
        val dir = File(outDir)
        dir.mkdirs()
        val existing = (0 until count).map { File(dir, "f$it.jpg") }
        if (existing.all { it.exists() }) return existing.map { it.path }
        val r = MediaMetadataRetriever()
        try {
            r.setDataSource(path)
            val duration = r.extractMetadata(MediaMetadataRetriever.METADATA_KEY_DURATION)?.toLongOrNull() ?: 0L
            for (i in 0 until count) {
                val atUs = (duration * (i + 0.5) / count * 1000).toLong()
                val frame = if (android.os.Build.VERSION.SDK_INT >= 27) {
                    r.getScaledFrameAtTime(atUs, MediaMetadataRetriever.OPTION_CLOSEST_SYNC, 160, 160)
                } else {
                    r.getFrameAtTime(atUs, MediaMetadataRetriever.OPTION_CLOSEST_SYNC)
                } ?: continue
                FileOutputStream(existing[i]).use { frame.compress(Bitmap.CompressFormat.JPEG, 70, it) }
            }
        } finally {
            r.release()
        }
        return existing.filter { it.exists() }.map { it.path }
    }

    /** Finds the gallery entry for a file we saved, by display name. */
    fun contentUriFor(context: Context, path: String): android.net.Uri? {
        val name = File(path).name
        val collection = MediaStore.Video.Media.getContentUri(MediaStore.VOLUME_EXTERNAL_PRIMARY)
        context.contentResolver.query(
            collection, arrayOf(MediaStore.Video.Media._ID),
            "${MediaStore.Video.Media.DISPLAY_NAME}=?", arrayOf(name), null,
        )?.use { c ->
            if (c.moveToFirst()) return android.content.ContentUris.withAppendedId(collection, c.getLong(0))
        }
        return null
    }

    fun encoderSupports(width: Int, height: Int, fps: Int): Boolean =
        MediaCodecList(MediaCodecList.REGULAR_CODECS).codecInfos
            .filter { it.isEncoder && it.supportedTypes.any { t -> t.equals(MediaFormat.MIMETYPE_VIDEO_AVC, true) } }
            .any {
                runCatching {
                    it.getCapabilitiesForType(MediaFormat.MIMETYPE_VIDEO_AVC).videoCapabilities
                        .areSizeAndRateSupported(width, height, fps.toDouble())
                }.getOrDefault(false)
            }
}
