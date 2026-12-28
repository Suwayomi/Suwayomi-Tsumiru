package io.github.aaronbamblett.tsumiru

import android.app.Activity
import android.app.ActivityManager
import android.content.ComponentCallbacks2
import android.content.Context
import android.graphics.Bitmap
import android.graphics.Rect
import android.os.Build
import ca.mpreg.imagedecoder.ImageDecoder
import java.io.File
import java.io.FileInputStream
import java.io.FileOutputStream
import java.io.IOException
import java.nio.ByteBuffer
import java.util.LinkedHashMap
import java.util.concurrent.ExecutorService
import java.util.concurrent.Executors

const val STRIP_ERROR_TOO_LARGE = "IMAGE_TOO_LARGE"
const val STRIP_ERROR_DECODE_FAILED = "DECODE_FAILED"
const val STRIP_ERROR_IO = "IO_ERROR"

class PageStripError(val code: String, message: String?) : Exception(message)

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

private class RegionPage(val decoder: ImageDecoder) : PageEntry {
    override val width get() = decoder.width
    override val height get() = decoder.height
    override fun bytes() = 0L
    override fun recycle() = decoder.close()
}

class PageStripDecoder(activity: Activity) {
    private val appActivity = activity
    private val executor: ExecutorService = Executors.newSingleThreadExecutor()
    private val probeExecutor: ExecutorService = Executors.newSingleThreadExecutor()
    private val activityManager = activity.getSystemService(Context.ACTIVITY_SERVICE) as ActivityManager
    private val lowRamDevice = activityManager.isLowRamDevice
    private val keepsStrips = run {
        val info = ActivityManager.MemoryInfo().also { activityManager.getMemoryInfo(it) }
        !lowRamDevice && info.totalMem > 5L * 1024 * 1024 * 1024
    }
    private val pages = LinkedHashMap<PageKey, PageEntry>(4, 0.75f, true)
    private var cachedBytes = 0L

    fun isLowRam(): Boolean = lowRamDevice

    fun keepsPassedStrips(): Boolean = keepsStrips

    fun probe(path: String, callback: (Result<Map<String, Any>?>) -> Unit) {
        probeExecutor.execute {
            val result = try {
                Result.success(probeLocked(path))
            } catch (e: PageStripError) {
                Result.failure(e)
            } catch (e: Throwable) {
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
            } catch (e: ImageDecoder.OutOfMemoryException) {
                clearLocked()
                Result.failure(PageStripError(STRIP_ERROR_TOO_LARGE, "Out of memory"))
            } catch (e: PageStripError) {
                Result.failure(e)
            } catch (e: Throwable) {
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

    private fun probeLocked(path: String): Map<String, Any> {
        if (!File(path).exists()) throw PageStripError(STRIP_ERROR_IO, "File does not exist")
        return openDecoder(path).use {
            mapOf("width" to it.width, "height" to it.height, "isAnimated" to it.isAnimated)
        }
    }

    private fun decodeStripLocked(
        path: String,
        outPath: String,
        top: Int,
        height: Int,
    ): Map<String, Int> {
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
            entry = openLocked(path)
            while (pages.size >= 2) evictEldestLocked()
            pages[key] = entry
            cachedBytes += entry.bytes()
            while (pages.size > 1 && cachedBytes > ceilingBytes()) evictEldestLocked()
        }
        if (top + height > entry.height) throw PageStripError(STRIP_ERROR_DECODE_FAILED, "Bad strip bounds")
        return writeStrip(entry, top, height, outPath)
    }

    private fun openLocked(path: String): PageEntry {
        val decoder = openDecoder(path)
        val pageBytes = decoder.width.toLong() * decoder.height * 4
        if (pageBytes > ceilingBytes()) return RegionPage(decoder)
        val full = try {
            while (pages.isNotEmpty() && cachedBytes + pageBytes > ceilingBytes()) evictEldestLocked()
            FullPage(toArgb(decoder.decodeToBitmap()))
        } catch (e: OutOfMemoryError) {
            clearLocked()
            null
        } catch (e: ImageDecoder.OutOfMemoryException) {
            clearLocked()
            null
        } catch (e: Throwable) {
            decoder.close()
            throw e
        }
        if (full == null) return RegionPage(decoder)
        decoder.close()
        return full
    }

    private fun openDecoder(path: String): ImageDecoder = try {
        FileInputStream(path).use { ImageDecoder.open(it) }
    } catch (e: IOException) {
        throw PageStripError(STRIP_ERROR_IO, e.message)
    }

    private fun toArgb(bitmap: Bitmap): Bitmap {
        if (bitmap.config == Bitmap.Config.ARGB_8888) return bitmap
        val converted = try {
            bitmap.copy(Bitmap.Config.ARGB_8888, false)
        } finally {
            bitmap.recycle()
        }
        return converted ?: throw PageStripError(STRIP_ERROR_DECODE_FAILED, "Cannot convert pixels")
    }

    private fun writeStrip(
        entry: PageEntry,
        top: Int,
        height: Int,
        outPath: String,
    ): Map<String, Int> {
        val strip = when (entry) {
            is FullPage -> Bitmap.createBitmap(entry.bitmap, 0, top, entry.width, height)
            is RegionPage -> toArgb(entry.decoder.decodeToBitmap(Rect(0, top, entry.width, top + height)))
        }
        try {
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
}
