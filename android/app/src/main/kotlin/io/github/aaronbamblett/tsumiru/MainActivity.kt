package io.github.aaronbamblett.tsumiru

import android.content.ClipData
import android.content.ClipboardManager
import android.content.Context
import android.graphics.Bitmap
import android.graphics.Canvas
import android.graphics.Color
import android.graphics.PorterDuff
import android.graphics.Rect
import android.os.Build
import android.os.Environment
import android.os.StatFs
import android.os.storage.StorageManager
import android.view.WindowManager
import androidx.core.content.ContextCompat
import androidx.core.content.FileProvider
import androidx.core.view.WindowCompat
import androidx.core.view.WindowInsetsCompat
import androidx.core.view.WindowInsetsControllerCompat
import ca.mpreg.imagedecoder.ImageDecoder
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.io.FileOutputStream
import java.util.concurrent.Executors

import dev.darttools.flutter_android_volume_keydown.FlutterAndroidVolumeKeydownActivity;

private const val JPEG_MAX_SIDE = 65_500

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
                    "transcodeAvif" -> {
                        val src = call.argument<String>("src")
                        val dst = call.argument<String>("dst")
                        val maxPixels = call.argument<Int>("maxPixels")
                        if (src == null || dst == null || maxPixels == null || maxPixels <= 0) {
                            result.error("INVALID_ARGS", "src, dst and a positive maxPixels are required", null)
                            return@setMethodCallHandler
                        }
                        backgroundExecutor.execute {
                            val success = transcodeAvif(File(src), File(dst), maxPixels)
                            runOnUiThread { result.success(success) }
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
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "tsumiru/storage")
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "listVolumes" -> {
                        backgroundExecutor.execute {
                            val volumes = listStorageVolumes()
                            runOnUiThread { result.success(volumes) }
                        }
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
                        val path = call.argument<String>("path")
                        if (path == null) {
                            result.error("COPY_FAILED", "Path is required", null)
                            return@setMethodCallHandler
                        }
                        backgroundExecutor.execute {
                            try {
                                val source = File(path)
                                val canonical = source.canonicalPath
                                val underInternal =
                                    canonical.startsWith("${filesDir.canonicalPath}${File.separator}") ||
                                        canonical.startsWith("${cacheDir.canonicalPath}${File.separator}")
                                val target = if (underInternal) {
                                    source
                                } else {
                                    val shareDir = File(cacheDir, "clipboard_share")
                                    if (shareDir.exists()) {
                                        shareDir.listFiles()?.forEach { it.delete() }
                                    } else {
                                        shareDir.mkdirs()
                                    }
                                    val staged = File(shareDir, source.name)
                                    source.copyTo(staged, overwrite = true)
                                    staged
                                }
                                val uri = FileProvider.getUriForFile(
                                    this, "$packageName.fileprovider", target
                                )
                                runOnUiThread {
                                    try {
                                        val clip = ClipData.newUri(contentResolver, "image", uri)
                                        val cm = getSystemService(Context.CLIPBOARD_SERVICE)
                                            as ClipboardManager
                                        cm.setPrimaryClip(clip)
                                        result.success(true)
                                    } catch (e: Exception) {
                                        result.error("COPY_FAILED", e.message, null)
                                    }
                                }
                            } catch (e: Exception) {
                                runOnUiThread { result.error("COPY_FAILED", e.message, null) }
                            }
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
            "keepsPassedStrips" -> result.success(decoder.keepsPassedStrips())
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

    private fun listStorageVolumes(): List<Map<String, Any>> {
        val volumes = mutableListOf<Map<String, Any>>()
        val internalOffline = File(filesDir, "offline")
        val internalStats = try {
            StatFs(filesDir.path)
        } catch (_: Throwable) {
            null
        }
        volumes.add(
            mapOf(
                "id" to "internal",
                "isExternal" to false,
                "label" to "Internal storage",
                "path" to internalOffline.absolutePath,
                "freeBytes" to (internalStats?.availableBytes ?: 0L),
                "totalBytes" to (internalStats?.totalBytes ?: 0L),
            )
        )
        val storageManager =
            getSystemService(Context.STORAGE_SERVICE) as? StorageManager ?: return volumes
        val externalDirs = ContextCompat.getExternalFilesDirs(this, null)
        for (i in 1 until externalDirs.size) {
            val dir = externalDirs[i] ?: continue
            if (Environment.getExternalStorageState(dir) != Environment.MEDIA_MOUNTED) {
                continue
            }
            val volume = try {
                storageManager.getStorageVolume(dir)
            } catch (_: Throwable) {
                null
            } ?: continue
            if (!volume.isRemovable || volume.isPrimary || volume.isEmulated) {
                continue
            }
            if (!isWritableStorageDir(dir)) continue
            val stats = try {
                StatFs(dir.path)
            } catch (_: Throwable) {
                null
            }
            volumes.add(
                mapOf(
                    "id" to (volume.uuid ?: dir.absolutePath),
                    "isExternal" to true,
                    "label" to volume.getDescription(this),
                    "path" to File(dir, "offline").absolutePath,
                    "freeBytes" to (stats?.availableBytes ?: 0L),
                    "totalBytes" to (stats?.totalBytes ?: 0L),
                )
            )
        }
        return volumes
    }

    private fun isWritableStorageDir(dir: File): Boolean {
        return try {
            if (!dir.exists() && !dir.mkdirs()) return false
            val probe = File(dir, ".tsumiru-write-probe")
            probe.writeText("ok")
            probe.delete()
            true
        } catch (_: Throwable) {
            false
        }
    }

    private fun transcodeAvif(src: File, dst: File, maxPixels: Int): Boolean {
        val temp = try {
            File.createTempFile("transcode", ".tmp", dst.absoluteFile.parentFile)
        } catch (e: Throwable) {
            return false
        }
        var decoded: Bitmap? = null
        return try {
            val bitmap = src.inputStream().use { input ->
                ImageDecoder.open(input).use { decoder ->
                    val pixels = decoder.width.toLong() * decoder.height
                    val longestSide = maxOf(decoder.width, decoder.height)
                    var sampleSize = 1
                    while (pixels > maxPixels.toLong() * sampleSize * sampleSize ||
                        longestSide > JPEG_MAX_SIDE * sampleSize
                    ) {
                        sampleSize *= 2
                    }
                    decoder.decodeToBitmap(Rect(0, 0, decoder.width, decoder.height), sampleSize)
                }
            }
            decoded = bitmap

            // JPEG has no alpha, so transparent pixels would turn black
            Canvas(bitmap).drawColor(Color.WHITE, PorterDuff.Mode.DST_OVER)
            val compressed = FileOutputStream(temp).use { out ->
                bitmap.compress(Bitmap.CompressFormat.JPEG, 95, out)
            }
            compressed && temp.length() > 0L && temp.renameTo(dst)
        } catch (e: Throwable) {
            false
        } finally {
            decoded?.recycle()
            temp.delete()
        }
    }
}
