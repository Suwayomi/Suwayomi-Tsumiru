package io.github.aaronbamblett.tsumiru

import android.content.ClipData
import android.content.ClipboardManager
import android.content.Context
import android.graphics.Bitmap
import android.graphics.Canvas
import android.graphics.Color
import android.graphics.ImageDecoder
import android.os.Build
import android.view.WindowManager
import androidx.core.content.FileProvider
import androidx.core.view.WindowCompat
import androidx.core.view.WindowInsetsCompat
import androidx.core.view.WindowInsetsControllerCompat
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.io.FileOutputStream
import java.util.concurrent.Executors

import dev.darttools.flutter_android_volume_keydown.FlutterAndroidVolumeKeydownActivity;

private const val MAX_TRANSCODE_PIXELS = 16_000_000L

class MainActivity: FlutterAndroidVolumeKeydownActivity() {
    private val backgroundExecutor = Executors.newFixedThreadPool(3)
    private var pageStripDecoder: PageStripDecoder? = null
    private var statusBarRequestId = 0
    private var pendingStatusBarHidden: Boolean? = null

    private fun applyStatusBarHidden(hidden: Boolean, requestId: Int) {
        fun apply() {
            val controller = WindowCompat.getInsetsController(window, window.decorView)
            if (Build.VERSION.SDK_INT < Build.VERSION_CODES.Q) {
                // Flutter's edge-to-edge mode is a no-op before Android 10.
                WindowCompat.setDecorFitsSystemWindows(window, false)
                controller.show(WindowInsetsCompat.Type.navigationBars())
            }
            if (hidden) {
                controller.systemBarsBehavior =
                    WindowInsetsControllerCompat.BEHAVIOR_SHOW_TRANSIENT_BARS_BY_SWIPE
                controller.hide(WindowInsetsCompat.Type.statusBars())
            } else {
                controller.show(WindowInsetsCompat.Type.statusBars())
            }
        }
        apply()
        // Re-apply after the pending layout pass so API 30+ ViewRootImpl
        // legacy flag reconciliation from SystemUiMode.edgeToEdge cannot
        // undo an explicit status-bar hide.
        window.decorView.post {
            if (requestId == statusBarRequestId && !isDestroyed && !isFinishing) {
                apply()
            }
        }
    }

    override fun onWindowFocusChanged(hasFocus: Boolean) {
        super.onWindowFocusChanged(hasFocus)
        if (hasFocus) {
            val pending = pendingStatusBarHidden ?: return
            pendingStatusBarHidden = null
            applyStatusBarHidden(pending, statusBarRequestId)
        }
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        AppUpdateChannel.register(this, flutterEngine)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "tsumiru/image_transcoder")
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "sdkInt" -> result.success(Build.VERSION.SDK_INT)
                    "transcodeFileToJpeg" -> {
                        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.S) {
                            result.success(false)
                            return@setMethodCallHandler
                        }

                        val path = call.argument<String>("path")
                        if (path == null) {
                            result.error("INVALID_ARGS", "Path cannot be null", null)
                            return@setMethodCallHandler
                        }

                        val sourceFile = File(path)
                        if (!sourceFile.exists()) {
                            result.error("FILE_NOT_FOUND", "File does not exist: $path", null)
                            return@setMethodCallHandler
                        }

                        backgroundExecutor.execute {
                            val tempFile = File(sourceFile.parentFile, "${sourceFile.name}.tmp")
                            var decoded: Bitmap? = null
                            var flattened: Bitmap? = null
                            var success = false
                            try {
                                val source = ImageDecoder.createSource(sourceFile)
                                val bitmap = ImageDecoder.decodeBitmap(source) { decoder, info, _ ->
                                    // Software allocation bypasses Codec2 hardware limits
                                    decoder.allocator = ImageDecoder.ALLOCATOR_SOFTWARE
                                    val pixels = info.size.width.toLong() * info.size.height
                                    if (pixels > MAX_TRANSCODE_PIXELS) {
                                        var sampleSize = 2
                                        while (pixels > MAX_TRANSCODE_PIXELS * sampleSize * sampleSize) {
                                            sampleSize *= 2
                                        }
                                        decoder.setTargetSampleSize(sampleSize)
                                    }
                                }
                                decoded = bitmap

                                // JPEG has no alpha, so transparent pixels would turn black
                                val opaque = if (bitmap.hasAlpha()) {
                                    flattenOnWhite(bitmap).also { flattened = it }
                                } else {
                                    bitmap
                                }

                                FileOutputStream(tempFile).use { out ->
                                    opaque.compress(Bitmap.CompressFormat.JPEG, 92, out)
                                }
                                success = tempFile.length() > 0L && tempFile.renameTo(sourceFile)
                            } catch (e: Throwable) {
                                success = false
                            } finally {
                                decoded?.recycle()
                                flattened?.recycle()
                                if (tempFile.exists()) {
                                    tempFile.delete()
                                }
                                runOnUiThread { result.success(success) }
                            }
                        }
                    }
                    else -> result.notImplemented()
                }
            }
        pageStripDecoder = PageStripDecoder(this)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "tsumiru/page_strips")
            .setMethodCallHandler { call, result ->
                handleStripFileCall(call, result)
            }
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "tsumiru/display_cutout")
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "setDrawUnderCutout" -> {
                        val enable = call.argument<Boolean>("enable") ?: false
                        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P) {
                            runOnUiThread {
                                val attrs = window.attributes
                                attrs.layoutInDisplayCutoutMode = if (enable) {
                                    WindowManager.LayoutParams.LAYOUT_IN_DISPLAY_CUTOUT_MODE_SHORT_EDGES
                                } else {
                                    WindowManager.LayoutParams.LAYOUT_IN_DISPLAY_CUTOUT_MODE_DEFAULT
                                }
                                window.attributes = attrs
                            }
                        }
                        result.success(null)
                    }
                    else -> result.notImplemented()
                }
            }
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "tsumiru/system_ui")
            .setMethodCallHandler { call, result ->
                if (call.method != "setStatusBarHidden") {
                    result.notImplemented()
                    return@setMethodCallHandler
                }

                val hidden = call.argument<Any>("hidden") as? Boolean
                if (hidden == null) {
                    result.error("INVALID_ARGS", "Hidden must be a Boolean", null)
                    return@setMethodCallHandler
                }

                runOnUiThread {
                    val requestId = ++statusBarRequestId
                    pendingStatusBarHidden = if (hasWindowFocus()) null else hidden
                    applyStatusBarHidden(hidden, requestId)
                    result.success(null)
                }
            }
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "tsumiru/eink")
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "deviceInfo" -> result.success(mapOf(
                        "brand" to Build.BRAND,
                        "manufacturer" to Build.MANUFACTURER,
                        "model" to Build.MODEL,
                        "device" to Build.DEVICE,
                        "product" to Build.PRODUCT,
                        "hardware" to Build.HARDWARE,
                        "eink" to isKnownEinkDevice().toString(),
                        "refresh" to if (EinkRefresh.isAvailable(this)) {
                            einkRefreshSpec().kind.wireName
                        } else {
                            EinkRefreshKind.NONE.wireName
                        }
                    ))
                    "fullRefresh" -> EinkRefresh.fullRefresh(this) { ok ->
                        result.success(ok)
                    }
                    else -> result.notImplemented()
                }
            }
        // Copy a reader page image to the system clipboard (Komikku parity —
        // ClipData.newUri on a FileProvider content:// URI, no re-encode).
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "tsumiru/clipboard")
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "copyImage" -> {
                        try {
                            val path = call.argument<String>("path")!!
                            val uri = FileProvider.getUriForFile(
                                this, "$packageName.fileprovider", File(path)
                            )
                            val clip = ClipData.newUri(contentResolver, "image", uri)
                            val cm = getSystemService(Context.CLIPBOARD_SERVICE)
                                as ClipboardManager
                            cm.setPrimaryClip(clip)
                            result.success(true)
                        } catch (e: Exception) {
                            result.error("COPY_FAILED", e.message, null)
                        }
                    }
                    else -> result.notImplemented()
                }
            }
    }

    private fun handleStripFileCall(
        call: io.flutter.plugin.common.MethodCall,
        result: MethodChannel.Result,
    ) {
        val decoder = pageStripDecoder
        if (decoder == null) {
            result.error(STRIP_ERROR_IO, "Decoder is gone", null)
            return
        }
        when (call.method) {
            "probe" -> {
                val path = call.argument<String>("path")
                if (path == null) {
                    result.error("INVALID_ARGS", "Path is required", null)
                    return
                }
                decoder.probe(path) { probe ->
                    probe.fold(
                        { result.success(it) },
                        { result.error((it as? PageStripError)?.code ?: "DECODE_FAILED", it.message, null) },
                    )
                }
            }
            "decodeStripFile" -> {
                val path = call.argument<String>("path")
                val outPath = call.argument<String>("outPath")
                val top = call.argument<Int>("top")
                val height = call.argument<Int>("height")
                if (path == null || outPath == null || top == null || height == null) {
                    result.error("INVALID_ARGS", "path, outPath, top and height are required", null)
                    return
                }
                decoder.decodeStripFile(path, outPath, top, height) { strip ->
                    strip.fold(
                        { result.success(it) },
                        { result.error((it as? PageStripError)?.code ?: "DECODE_FAILED", it.message, null) },
                    )
                }
            }
            "clearMemoryCache" -> {
                decoder.clearMemoryCache { result.success(null) }
            }
            "isLowRam" -> result.success(decoder.isLowRam())
            else -> result.notImplemented()
        }
    }

    override fun onTrimMemory(level: Int) {
        super.onTrimMemory(level)
        pageStripDecoder?.onTrimMemory(level)
    }

    override fun onDestroy() {
        pageStripDecoder?.destroy()
        pageStripDecoder = null
        super.onDestroy()
    }

    private fun flattenOnWhite(bitmap: Bitmap): Bitmap {
        val flat = Bitmap.createBitmap(bitmap.width, bitmap.height, Bitmap.Config.ARGB_8888)
        val canvas = Canvas(flat)
        canvas.drawColor(Color.WHITE)
        canvas.drawBitmap(bitmap, 0f, 0f, null)
        return flat
    }
}
