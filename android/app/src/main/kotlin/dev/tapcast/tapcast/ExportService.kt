package dev.tapcast.tapcast

import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.app.Service
import android.content.Intent
import android.content.pm.ServiceInfo
import android.net.Uri
import android.os.Build
import android.os.Handler
import android.os.IBinder
import android.os.Looper
import android.os.SystemClock
import java.io.File
import kotlin.concurrent.thread

/**
 * Runs an export in the foreground so it keeps going when the user leaves the
 * app, with live progress in the notification shade. When it finishes the
 * video is saved to the gallery and the notification opens it.
 */
class ExportService : Service() {
    companion object {
        private const val CHANNEL_ID = "export"
        private const val PROGRESS_ID = 52
        private const val DONE_ID = 53
        const val ACTION_CANCEL = "dev.tapcast.EXPORT_CANCEL"

        /** Set by the activity right before starting the service. */
        @Volatile var pending: ExportParams? = null
        @Volatile var running: Exporter? = null
            private set

        /** Called on the main thread: progress 0..1, then done(path, galleryUri) or failed(code, message). */
        var onProgress: ((Double) -> Unit)? = null
        var onDone: ((String, String) -> Unit)? = null
        var onFailed: ((String, String) -> Unit)? = null
    }

    private val main = Handler(Looper.getMainLooper())
    private var lastNotified = 0L

    override fun onBind(intent: Intent?): IBinder? = null

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        if (intent?.action == ACTION_CANCEL) {
            running?.cancelled = true
            return START_NOT_STICKY
        }
        val params = pending ?: run {
            stopSelf()
            return START_NOT_STICKY
        }
        pending = null
        createChannel()
        val type = if (Build.VERSION.SDK_INT >= 35) {
            ServiceInfo.FOREGROUND_SERVICE_TYPE_MEDIA_PROCESSING
        } else {
            ServiceInfo.FOREGROUND_SERVICE_TYPE_DATA_SYNC
        }
        startForeground(PROGRESS_ID, progressNotification(0.0), type)

        val job = Exporter(params) { progress ->
            main.post {
                onProgress?.invoke(progress)
                val now = SystemClock.uptimeMillis()
                if (now - lastNotified > 400 || progress >= 1.0) {
                    lastNotified = now
                    nm().notify(PROGRESS_ID, progressNotification(progress))
                }
            }
        }
        running = job
        thread(name = "tapcast-export") {
            try {
                job.run()
                val name = File(params.output).name
                val uri = MediaTools.saveToGallery(this, params.output, name)
                main.post {
                    finishForeground()
                    nm().notify(DONE_ID, doneNotification(uri))
                    onDone?.invoke(params.output, uri)
                }
            } catch (e: ExportCancelled) {
                main.post {
                    finishForeground()
                    onFailed?.invoke("cancelled", "Export cancelled")
                }
            } catch (e: Throwable) {
                main.post {
                    finishForeground()
                    nm().notify(DONE_ID, failedNotification(e.message ?: e.toString()))
                    onFailed?.invoke("export", e.message ?: e.toString())
                }
            } finally {
                running = null
            }
        }
        return START_NOT_STICKY
    }

    private fun finishForeground() {
        stopForeground(STOP_FOREGROUND_REMOVE)
        stopSelf()
    }

    private fun nm() = getSystemService(NotificationManager::class.java)

    private fun createChannel() {
        if (nm().getNotificationChannel(CHANNEL_ID) == null) {
            nm().createNotificationChannel(
                NotificationChannel(CHANNEL_ID, "Exports", NotificationManager.IMPORTANCE_LOW).apply {
                    description = "Progress of video exports"
                    setShowBadge(false)
                },
            )
        }
    }

    private fun openApp() = PendingIntent.getActivity(
        this, 20, Intent(this, MainActivity::class.java).addFlags(Intent.FLAG_ACTIVITY_SINGLE_TOP),
        PendingIntent.FLAG_IMMUTABLE,
    )

    private fun progressNotification(progress: Double): Notification {
        val pct = (progress * 100).toInt().coerceIn(0, 100)
        val cancel = PendingIntent.getService(
            this, 21, Intent(this, ExportService::class.java).setAction(ACTION_CANCEL),
            PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT,
        )
        return Notification.Builder(this, CHANNEL_ID)
            .setSmallIcon(android.R.drawable.stat_sys_upload)
            .setContentTitle("Exporting video")
            .setContentText("$pct%")
            .setProgress(100, pct, pct == 0)
            .setOngoing(true)
            .setOnlyAlertOnce(true)
            .setContentIntent(openApp())
            .setCategory(Notification.CATEGORY_PROGRESS)
            .addAction(Notification.Action.Builder(null, "Cancel", cancel).build())
            .build()
    }

    private fun doneNotification(uri: String): Notification {
        val view = PendingIntent.getActivity(
            this, 22,
            Intent(Intent.ACTION_VIEW).setDataAndType(Uri.parse(uri), "video/mp4")
                .addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION or Intent.FLAG_ACTIVITY_NEW_TASK),
            PendingIntent.FLAG_IMMUTABLE,
        )
        return Notification.Builder(this, CHANNEL_ID)
            .setSmallIcon(android.R.drawable.stat_sys_upload_done)
            .setContentTitle("Video exported")
            .setContentText("Saved to Movies › Tapcast. Tap to watch.")
            .setContentIntent(view)
            .setAutoCancel(true)
            .build()
    }

    private fun failedNotification(message: String): Notification =
        Notification.Builder(this, CHANNEL_ID)
            .setSmallIcon(android.R.drawable.stat_notify_error)
            .setContentTitle("Export failed")
            .setContentText(message)
            .setContentIntent(openApp())
            .setAutoCancel(true)
            .build()
}
