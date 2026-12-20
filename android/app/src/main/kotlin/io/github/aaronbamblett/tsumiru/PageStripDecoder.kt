package io.github.aaronbamblett.tsumiru

import android.app.Activity
import android.app.ActivityManager
import android.content.ComponentCallbacks2
import android.content.Context
import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.graphics.BitmapRegionDecoder
import android.graphics.ImageDecoder
import android.graphics.Rect
import android.os.Build
import java.io.File
import java.io.FileOutputStream
import java.nio.ByteBuffer
import java.util.LinkedHashMap
import java.util.concurrent.ExecutorService
import java.util.concurrent.Executors

const val STRIP_ERROR_TOO_LARGE = "IMAGE_TOO_LARGE"
const val STRIP_ERROR_DECODE_FAILED = "DECODE_FAILED"
const val STRIP_ERROR_IO = "IO_ERROR"

class PageStripError(val code: String, message: String?) : Exception(message)

// Thrown inside OnHeaderDecodedListener to abort the decode once the size is known.
private class HeaderAbort : RuntimeException()

private data class PageKey(val path: String, val length: Long, val lastModified: Long)

private sealed interface PageEntry {
    val width: Int
    val height: Int
    fun bytes(): Long
    fun recycle()
}

private class FullPage(val bitmap: Bitmap) : PageEntry {
    override val width get() = bitmap.width
    override val height get() = bitmap.height
    override fun bytes() = bitmap.allocationByteCount.toLong()
    override fun recycle() = bitmap.recycle()
}

private class RegionPage(val decoder: BitmapRegionDecoder) : PageEntry {
    override val width get() = decoder.width
    override val height get() = decoder.height
    override fun bytes() = 0L
    override fun recycle() = decoder.recycle()
}

class PageStripDecoder(activity: Activity) {
    private val appActivity = activity
    private val executor: ExecutorService = Executors.newSingleThreadExecutor()
    private val probeExecutor: ExecutorService = Executors.newSingleThreadExecutor()
    private val lowRamDevice =
        (activity.getSystemService(Context.ACTIVITY_SERVICE) as ActivityManager).isLowRamDevice
    private val pages = LinkedHashMap<PageKey, PageEntry>(4, 0.75f, true)
    private var cachedBytes = 0L

    fun isLowRam(): Boolean = lowRamDevice

    fun probe(path: String, callback: (Result<Map<String, Any>?>) -> Unit) {
        probeExecutor.execute {
            val result = try {
                Result.success(probeLocked(path))
            } catch (e: PageStripError) {
                Result.failure(e)
            } catch (e: Exception) {
                Result.failure(PageStripError(STRIP_ERROR_DECODE_FAILED, e.message))
            }
            appActivity.runOnUiThread { callback(result) }
        }
    }

    fun decodeStripFile(
        path: String,
        outPath: String,
        top: Int,
        height: Int,
        callback: (Result<Map<String, Int>?>) -> Unit,
    ) {
        executor.execute {
            val result = try {
                Result.success(decodeStripLocked(path, outPath, top, height))
            } catch (e: OutOfMemoryError) {
                clearLocked()
                Result.failure(PageStripError(STRIP_ERROR_TOO_LARGE, "Out of memory"))
            } catch (e: PageStripError) {
                Result.failure(e)
            } catch (e: Exception) {
                Result.failure(PageStripError(STRIP_ERROR_DECODE_FAILED, e.message))
            }
            appActivity.runOnUiThread { callback(result) }
        }
    }

    fun clearMemoryCache(callback: (Result<Unit>) -> Unit) {
        executor.execute {
            clearLocked()
            appActivity.runOnUiThread { callback(Result.success(Unit)) }
        }
    }

    fun onTrimMemory(level: Int) {
        if (level >= ComponentCallbacks2.TRIM_MEMORY_RUNNING_CRITICAL) {
            executor.execute { clearLocked() }
        }
    }

    fun destroy() {
        executor.execute { clearLocked() }
        executor.shutdown()
        probeExecutor.shutdown()
    }

    private fun ceilingBytes(): Long {
        var cap = if (lowRamDevice) 64L * 1024 * 1024 else 128L * 1024 * 1024
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.O) {
            cap = minOf(cap, Runtime.getRuntime().maxMemory() / 3)
        }
        return cap
    }

    private fun clearLocked() {
        pages.values.forEach { it.recycle() }
        pages.clear()
        cachedBytes = 0L
    }

    private fun evictEldestLocked() {
        val eldest = pages.entries.iterator().next()
        val bytes = eldest.value.bytes()
        eldest.value.recycle()
        cachedBytes -= bytes
        pages.remove(eldest.key)
    }

    private fun probeLocked(path: String): Map<String, Any>? {
        val file = File(path)
        if (!file.exists()) throw PageStripError(STRIP_ERROR_IO, "File does not exist")
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.P) return null
        val bounds = decodeBounds(path) ?: return null
        return mapOf(
            "width" to bounds.first,
            "height" to bounds.second,
            "isAnimated" to (bounds.third || isApng(path)),
        )
    }

    private fun decodeStripLocked(
        path: String,
        outPath: String,
        top: Int,
        height: Int,
    ): Map<String, Int>? {
        if (top < 0 || height <= 0) throw PageStripError(STRIP_ERROR_DECODE_FAILED, "Bad strip bounds")
        val file = File(path)
        if (!file.exists()) throw PageStripError(STRIP_ERROR_IO, "File does not exist")
        val key = PageKey(path, file.length(), file.lastModified())
        pages.keys.filter { it.path == path && it != key }.forEach {
            val stale = pages.remove(it)
            if (stale != null) {
                cachedBytes -= stale.bytes()
                stale.recycle()
            }
        }
        var entry = pages[key]
        if (entry == null) {
            val bounds = decodeBounds(path) ?: return null
            entry = openLocked(path, bounds.first, bounds.second)
            if (entry == null) {
                if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P) {
                    throw PageStripError(STRIP_ERROR_TOO_LARGE, "No region decoder for page")
                }
                return null
            }
            while (pages.size >= 2) evictEldestLocked()
            pages[key] = entry
            cachedBytes += entry.bytes()
            while (pages.size > 1 && cachedBytes > ceilingBytes()) evictEldestLocked()
        }
        if (top + height > entry.height) throw PageStripError(STRIP_ERROR_DECODE_FAILED, "Bad strip bounds")
        return writeStrip(entry, top, height, outPath)
    }

    private fun openLocked(path: String, width: Int, height: Int): PageEntry? {
        val pageBytes = width.toLong() * height * 4
        val ceiling = ceilingBytes()
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P && pageBytes <= ceiling) {
            while (pages.isNotEmpty() && cachedBytes + pageBytes > ceiling) evictEldestLocked()
            try {
                return FullPage(decodeFull(path))
            } catch (e: OutOfMemoryError) {
                clearLocked()
            } catch (e: Exception) {
                throw PageStripError(STRIP_ERROR_DECODE_FAILED, e.message)
            }
        }
        return openRegion(path)
    }

    private fun decodeFull(path: String): Bitmap {
        val source = ImageDecoder.createSource(File(path))
        var bitmap = ImageDecoder.decodeBitmap(source) { decoder, _, _ ->
            decoder.allocator = ImageDecoder.ALLOCATOR_SOFTWARE
        }
        if (bitmap.config != Bitmap.Config.ARGB_8888) {
            val converted = try {
                bitmap.copy(Bitmap.Config.ARGB_8888, false)
            } finally {
                bitmap.recycle()
            }
            bitmap = converted
                ?: throw PageStripError(STRIP_ERROR_DECODE_FAILED, "Cannot convert pixels")
        }
        return bitmap
    }

    private fun openRegion(path: String): RegionPage? {
        val decoder = try {
            BitmapRegionDecoder.newInstance(path, false)
        } catch (e: Exception) {
            null
        } ?: return null
        return try {
            RegionPage(decoder).also {
                if (it.width <= 0 || it.height <= 0) throw IllegalStateException("Empty page")
            }
        } catch (e: Exception) {
            decoder.recycle()
            null
        }
    }

    private fun writeStrip(
        entry: PageEntry,
        top: Int,
        height: Int,
        outPath: String,
    ): Map<String, Int> {
        val strip = when (entry) {
            is FullPage -> Bitmap.createBitmap(entry.bitmap, 0, top, entry.width, height)
            is RegionPage -> {
                val options = BitmapFactory.Options().apply {
                    inPreferredConfig = Bitmap.Config.ARGB_8888
                    inScaled = false
                }
                entry.decoder.decodeRegion(Rect(0, top, entry.width, top + height), options)
                    ?: throw PageStripError(STRIP_ERROR_DECODE_FAILED, "Region decode failed")
            }
        }
        try {
            if (strip.config != Bitmap.Config.ARGB_8888) {
                throw PageStripError(STRIP_ERROR_DECODE_FAILED, "Unexpected strip pixels")
            }
            val rowBytes = strip.rowBytes
            val buffer = ByteBuffer.allocateDirect(rowBytes * strip.height)
            strip.copyPixelsToBuffer(buffer)
            buffer.flip()
            try {
                File(outPath).parentFile?.mkdirs()
                FileOutputStream(outPath).channel.use { channel ->
                    while (buffer.hasRemaining()) channel.write(buffer)
                }
            } catch (e: Exception) {
                File(outPath).delete()
                throw PageStripError(STRIP_ERROR_IO, e.message)
            }
            return mapOf("width" to strip.width, "height" to strip.height, "rowBytes" to rowBytes)
        } finally {
            if (strip !== (entry as? FullPage)?.bitmap) strip.recycle()
        }
    }

    private fun decodeBounds(path: String): Triple<Int, Int, Boolean>? {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P) return decodeBoundsHeader(path)
        val options = BitmapFactory.Options().apply { inJustDecodeBounds = true }
        BitmapFactory.decodeFile(path, options)
        return if (options.outWidth > 0 && options.outHeight > 0) {
            Triple(options.outWidth, options.outHeight, false)
        } else {
            null
        }
    }

    private fun decodeBoundsHeader(path: String): Triple<Int, Int, Boolean>? {
        var header: Triple<Int, Int, Boolean>? = null
        var mime: String? = null
        try {
            val source = ImageDecoder.createSource(File(path))
            ImageDecoder.decodeBitmap(source) { _, info, _ ->
                header = Triple(info.size.width, info.size.height, info.isAnimated)
                mime = info.mimeType
                throw HeaderAbort()
            }
        } catch (e: HeaderAbort) {
        } catch (e: Exception) {
            return null
        }
        val (width, height, animated) = header?.takeIf { it.first > 0 && it.second > 0 } ?: return null
        return Triple(width, height, animated || (mime == "image/png" && isApng(path)))
    }

    private fun isApng(path: String): Boolean {
        try {
            java.io.DataInputStream(java.io.BufferedInputStream(java.io.FileInputStream(File(path)))).use { stream ->
                val signature = ByteArray(8)
                stream.readFully(signature)
                if (String(signature, Charsets.ISO_8859_1) != "\u0089PNG\r\n\u001a\n") return false
                while (true) {
                    val length = stream.readInt()
                    val type = ByteArray(4)
                    stream.readFully(type)
                    when (String(type, Charsets.US_ASCII)) {
                        "acTL" -> return true
                        "IDAT", "IEND" -> return false
                    }
                    if (length < 0 || length > Int.MAX_VALUE - 4 || stream.skipBytes(length + 4) < length + 4) return false
                }
            }
        } catch (e: Exception) {
            return false
        }
    }
}
