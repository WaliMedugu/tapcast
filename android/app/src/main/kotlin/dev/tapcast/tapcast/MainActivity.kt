package dev.tapcast.tapcast

import android.Manifest
import android.content.Intent
import android.content.pm.PackageManager
import android.media.projection.MediaProjectionManager
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.provider.Settings
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import kotlin.concurrent.thread

class MainActivity : FlutterActivity() {
    companion object {
        private const val CHANNEL = "tapcast/native"
        private const val REQUEST_CAPTURE = 7001
        private const val REQUEST_PERMISSIONS = 7002
    }

    private lateinit var channel: MethodChannel
    private val main = Handler(Looper.getMainLooper())
    private var pendingStart: Map<String, Any?>? = null
    private var pendingResult: MethodChannel.Result? = null

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        channel = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, CHANNEL)
        channel.setMethodCallHandler(::onCall)
        RecorderService.listener = { event -> channel.invokeMethod("recorderEvent", event) }
    }

    override fun onCreate(savedInstanceState: android.os.Bundle?) {
        super.onCreate(savedInstanceState)
        handleStopIntent(intent)
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        handleStopIntent(intent)
    }

    /** The notification's Stop opens the app and ends the recording in one tap. */
    private fun handleStopIntent(intent: Intent?) {
        if (intent?.action == RecorderService.ACTION_STOP_FROM_NOTIFICATION && RecorderService.state != "idle") {
            startService(recorderIntent(RecorderService.ACTION_STOP))
        }
    }

    override fun onDestroy() {
        RecorderService.listener = null
        super.onDestroy()
    }

    private fun onCall(call: MethodCall, result: MethodChannel.Result) {
        try {
            when (call.method) {
                "startRecording" -> startRecording(call.arguments(), result)
                "stopRecording" -> sendToRecorder(RecorderService.ACTION_STOP, result)
                "pauseRecording" -> sendToRecorder(RecorderService.ACTION_PAUSE, result)
                "resumeRecording" -> sendToRecorder(RecorderService.ACTION_RESUME, result)
                "recorderState" -> result.success(
                    mapOf("state" to RecorderService.state, "output" to RecorderService.output),
                )
                "isTapTrackingEnabled" -> result.success(TapTrackerService.isEnabled(this))
                "installedFromPlay" -> {
                    val installer = try {
                        if (Build.VERSION.SDK_INT >= 30) {
                            packageManager.getInstallSourceInfo(packageName).installingPackageName
                        } else {
                            @Suppress("DEPRECATION") packageManager.getInstallerPackageName(packageName)
                        }
                    } catch (_: Exception) {
                        null
                    }
                    result.success(installer == "com.android.vending")
                }
                "openStoreListing" -> {
                    try {
                        startActivity(
                            Intent(Intent.ACTION_VIEW, android.net.Uri.parse("market://details?id=$packageName"))
                                .setPackage("com.android.vending"),
                        )
                    } catch (_: android.content.ActivityNotFoundException) {
                        startActivity(
                            Intent(
                                Intent.ACTION_VIEW,
                                android.net.Uri.parse("https://play.google.com/store/apps/details?id=$packageName"),
                            ),
                        )
                    }
                    result.success(null)
                }
                "openUrl" -> {
                    try {
                        startActivity(Intent(Intent.ACTION_VIEW, android.net.Uri.parse(call.argument<String>("url")!!)))
                    } catch (_: android.content.ActivityNotFoundException) {
                    }
                    result.success(null)
                }
                "openAccessibilitySettings" -> {
                    startActivity(Intent(Settings.ACTION_ACCESSIBILITY_SETTINGS))
                    result.success(null)
                }
                "probeVideo" -> background(result) { MediaTools.probe(call.argument<String>("path")!!) }
                "thumbnail" -> background(result) {
                    MediaTools.writeThumbnail(call.argument<String>("path")!!, call.argument<String>("out")!!)
                    true
                }
                "saveToGallery" -> background(result) {
                    MediaTools.saveToGallery(this, call.argument<String>("path")!!, call.argument<String>("name")!!)
                }
                "encoderSupports" -> background(result) {
                    MediaTools.encoderSupports(
                        call.argument<Int>("width")!!, call.argument<Int>("height")!!, call.argument<Int>("fps")!!,
                    )
                }
                "openVideo" -> {
                    openVideo(call.argument<String>("uri")!!)
                    result.success(null)
                }
                "filmstrip" -> background(result) {
                    MediaTools.filmstrip(
                        call.argument<String>("path")!!, call.argument<String>("outDir")!!, call.argument<Int>("count") ?: 24,
                    )
                }
                "export" -> export(call, result)
                "cancelExport" -> {
                    ExportService.running?.cancelled = true
                    result.success(null)
                }
                else -> result.notImplemented()
            }
        } catch (e: Exception) {
            result.error("native", e.message, null)
        }
    }

    private fun <T> background(result: MethodChannel.Result, work: () -> T) {
        thread(name = "tapcast-io") {
            try {
                val value = work()
                main.post { result.success(value) }
            } catch (e: Exception) {
                main.post { result.error("native", e.message ?: e.toString(), null) }
            }
        }
    }

    // ---------------------------------------------------------------- recording

    private fun startRecording(args: Map<String, Any?>?, result: MethodChannel.Result) {
        if (RecorderService.state != "idle") {
            result.error("busy", "A recording is already running.", null)
            return
        }
        pendingStart = args ?: emptyMap()
        pendingResult = result
        val wanted = buildList {
            if (args?.get("mic") == true) add(Manifest.permission.RECORD_AUDIO)
            if (args?.get("webcam") == true) add(Manifest.permission.CAMERA)
            if (Build.VERSION.SDK_INT >= 33) add(Manifest.permission.POST_NOTIFICATIONS)
        }.filter { checkSelfPermission(it) != PackageManager.PERMISSION_GRANTED }
        if (wanted.isEmpty()) {
            requestCapture()
        } else {
            requestPermissions(wanted.toTypedArray(), REQUEST_PERMISSIONS)
        }
    }

    override fun onRequestPermissionsResult(requestCode: Int, permissions: Array<out String>, grantResults: IntArray) {
        super.onRequestPermissionsResult(requestCode, permissions, grantResults)
        if (requestCode != REQUEST_PERMISSIONS) return
        val micDenied = permissions.indices.any {
            permissions[it] == Manifest.permission.RECORD_AUDIO && grantResults[it] != PackageManager.PERMISSION_GRANTED
        }
        if (micDenied) {
            // Record without the microphone rather than not at all.
            pendingStart = pendingStart?.plus("mic" to false)
        }
        val cameraDenied = permissions.indices.any {
            permissions[it] == Manifest.permission.CAMERA && grantResults[it] != PackageManager.PERMISSION_GRANTED
        }
        if (cameraDenied) pendingStart = pendingStart?.plus("webcam" to false)
        requestCapture()
    }

    private fun requestCapture() {
        val manager = getSystemService(MediaProjectionManager::class.java)
        @Suppress("DEPRECATION")
        startActivityForResult(manager.createScreenCaptureIntent(), REQUEST_CAPTURE)
    }

    @Deprecated("FlutterActivity has no activity-result API")
    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        @Suppress("DEPRECATION")
        super.onActivityResult(requestCode, resultCode, data)
        if (requestCode != REQUEST_CAPTURE) return
        val result = pendingResult ?: return
        val args = pendingStart ?: emptyMap()
        pendingResult = null
        pendingStart = null
        if (resultCode != RESULT_OK || data == null) {
            result.success(false)
            return
        }
        val intent = recorderIntent(RecorderService.ACTION_START)
            .putExtra(RecorderService.EXTRA_RESULT_CODE, resultCode)
            .putExtra(RecorderService.EXTRA_RESULT_DATA, data)
            .putExtra(RecorderService.EXTRA_OUTPUT, args["output"] as String)
            .putExtra(RecorderService.EXTRA_MIC, args["mic"] == true)
            .putExtra(RecorderService.EXTRA_FPS, (args["fps"] as? Int) ?: 30)
            .putExtra(RecorderService.EXTRA_MAX_EDGE, (args["maxEdge"] as? Int) ?: 1920)
            .putExtra(RecorderService.EXTRA_COUNTDOWN, (args["countdown"] as? Int) ?: 3)
            .putExtra(RecorderService.EXTRA_WEBCAM, args["webcam"] == true)

        startForegroundService(intent)
        result.success(true)
        // Get out of the way so the user can open what they want to record.
        moveTaskToBack(true)
    }

    private fun openVideo(uriOrPath: String) {
        val uri = if (uriOrPath.startsWith("content://")) {
            android.net.Uri.parse(uriOrPath)
        } else {
            // Fall back to the gallery entry for a plain path.
            MediaTools.contentUriFor(this, uriOrPath) ?: return
        }
        startActivity(
            Intent(Intent.ACTION_VIEW).setDataAndType(uri, "video/mp4").addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION),
        )
    }

    private fun sendToRecorder(action: String, result: MethodChannel.Result) {
        if (RecorderService.state != "idle") startService(recorderIntent(action))
        result.success(null)
    }

    // ------------------------------------------------------------------- export

    private fun export(call: MethodCall, result: MethodChannel.Result) {
        if (ExportService.running != null || ExportService.pending != null) {
            result.error("busy", "An export is already running.", null)
            return
        }
        val params = ExportArgs.parse(call.arguments as? Map<*, *> ?: emptyMap<String, Any?>())
        var answered = false
        ExportService.onProgress = { progress -> channel.invokeMethod("exportProgress", progress) }
        ExportService.onDone = { path, uri ->
            if (!answered) {
                answered = true
                result.success(mapOf("path" to path, "uri" to uri))
            }
        }
        ExportService.onFailed = { code, message ->
            if (!answered) {
                answered = true
                result.error(code, message, null)
            }
        }
        ExportService.pending = params
        startForegroundService(Intent(this, ExportService::class.java))
    }
}
