/*
 * The MIT License (MIT)
 *
 * Copyright (c) 2014 Hans-Werner Hilse <software@haveyouseenthiscat.de>
 *
 * Permission is hereby granted, free of charge, to any person obtaining a copy of
 * this software and associated documentation files (the "Software"), to deal in
 * the Software without restriction, including without limitation the rights to
 * use, copy, modify, merge, publish, distribute, sublicense, and/or sell copies of
 * the Software, and to permit persons to whom the Software is furnished to do so,
 * subject to the following conditions:
 *
 * The above copyright notice and this permission notice shall be included in all
 * copies or substantial portions of the Software.
 *
 * THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR
 * IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY, FITNESS
 * FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE AUTHORS OR
 * COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER LIABILITY, WHETHER
 * IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM, OUT OF OR IN
 * CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE SOFTWARE.
 *
 * Full-refresh routines ported from device/epd/ controllers in KOReader's android-luajit-launcher.
 */

package io.github.aaronbamblett.tsumiru

import android.annotation.SuppressLint
import android.app.Activity
import android.content.Context
import android.view.Choreographer
import android.view.View
import java.lang.reflect.Method

object EinkRefresh {
    private const val QUALCOMM_FULL_MODE = 32 + 64 + 2
    private const val RK3026_FULL_ENUM = "EPD_FULL"

    private var qualcommResolved = false
    private var qualcommRefreshScreen: Method? = null

    private var rk3566Resolved = false
    private var rk3566FullFrame: Method? = null

    private var rk3026Resolved = false
    private var rk3026RequestEpdMode: Method? = null
    private var rk3026FullEnum: Any? = null

    private var ntxResolved = false
    private var ntxPostInvalidateDelayed: Method? = null

    private var lenovoResolved = false
    private var lenovoScreenRefresh: Method? = null

    @SuppressLint("WrongConstant")
    fun isAvailable(context: Context): Boolean {
        return try {
            when (einkRefreshSpec().kind) {
                EinkRefreshKind.QUALCOMM -> resolveQualcommMethod() != null
                EinkRefreshKind.RK3566 ->
                    resolveRk3566Method() != null && context.getSystemService("eink") != null
                EinkRefreshKind.RK3026 -> {
                    resolveRk3026()
                    rk3026RequestEpdMode != null && rk3026FullEnum != null
                }
                EinkRefreshKind.NTX -> resolveNtxMethod() != null
                EinkRefreshKind.LENOVO ->
                    resolveLenovoMethod() != null && context.getSystemService("eink") != null
                EinkRefreshKind.NONE -> false
            }
        } catch (_: Throwable) {
            false
        }
    }

    fun fullRefresh(activity: Activity, onComplete: (Boolean) -> Unit) {
        val spec = einkRefreshSpec()
        if (spec.kind == EinkRefreshKind.NONE) {
            onComplete(false)
            return
        }
        Choreographer.getInstance().postFrameCallback {
            if (activity.isFinishing ||
                activity.isDestroyed ||
                activity.window?.decorView?.windowVisibility != View.VISIBLE
            ) {
                onComplete(false)
                return@postFrameCallback
            }
            val ok = try {
                performRefresh(activity, spec)
            } catch (_: Throwable) {
                false
            }
            onComplete(ok)
        }
    }

    private fun performRefresh(activity: Activity, spec: EinkRefreshSpec): Boolean {
        return when (spec.kind) {
            EinkRefreshKind.QUALCOMM -> refreshQualcomm(activity)
            EinkRefreshKind.RK3566 -> refreshRk3566(activity)
            EinkRefreshKind.RK3026 -> refreshRk3026(activity)
            EinkRefreshKind.NTX -> refreshNtx(activity, spec)
            EinkRefreshKind.LENOVO -> refreshLenovo(activity)
            EinkRefreshKind.NONE -> false
        }
    }

    private fun refreshQualcomm(activity: Activity): Boolean {
        val decorView = activity.window?.decorView ?: return false
        if (decorView.width <= 0 || decorView.height <= 0) return false
        val method = resolveQualcommMethod() ?: return false
        method.invoke(decorView, 0, 0, decorView.width, decorView.height, QUALCOMM_FULL_MODE)
        return true
    }

    @SuppressLint("WrongConstant")
    private fun refreshRk3566(activity: Activity): Boolean {
        val manager = activity.getSystemService("eink") ?: return false
        val method = resolveRk3566Method() ?: return false
        method.invoke(manager)
        return true
    }

    private fun refreshRk3026(activity: Activity): Boolean {
        val decorView = activity.window?.decorView ?: return false
        resolveRk3026()
        val method = rk3026RequestEpdMode ?: return false
        val enumVal = rk3026FullEnum ?: return false
        method.invoke(decorView, enumVal, true)
        return true
    }

    private fun refreshNtx(activity: Activity, spec: EinkRefreshSpec): Boolean {
        val decorView = activity.window?.decorView ?: return false
        if (decorView.width <= 0 || decorView.height <= 0) return false
        val method = resolveNtxMethod() ?: return false
        method.invoke(decorView, spec.ntxDelayMs, 0, 0, decorView.width, decorView.height, spec.ntxMode)
        return true
    }

    @SuppressLint("WrongConstant")
    private fun refreshLenovo(activity: Activity): Boolean {
        val manager = activity.getSystemService("eink") ?: return false
        val method = resolveLenovoMethod() ?: return false
        method.invoke(manager, true, 1)
        return true
    }

    private fun resolveQualcommMethod(): Method? {
        if (!qualcommResolved) {
            qualcommResolved = true
            qualcommRefreshScreen = try {
                View::class.java.getMethod(
                    "refreshScreen",
                    Int::class.javaPrimitiveType,
                    Int::class.javaPrimitiveType,
                    Int::class.javaPrimitiveType,
                    Int::class.javaPrimitiveType,
                    Int::class.javaPrimitiveType,
                )
            } catch (_: Throwable) {
                null
            }
        }
        return qualcommRefreshScreen
    }

    private fun resolveRk3566Method(): Method? {
        if (!rk3566Resolved) {
            rk3566Resolved = true
            rk3566FullFrame = try {
                val cls = Class.forName("android.os.EinkManager")
                findZeroArgMethod(cls, "sendOneFullFrame")
                    ?: findZeroArgMethod(cls, "fullRefreshNoDelay")
                    ?: findZeroArgMethod(cls, "sendOneFullFrame", declared = true)
            } catch (_: Throwable) {
                null
            }
        }
        return rk3566FullFrame
    }

    private fun findZeroArgMethod(
        cls: Class<*>,
        name: String,
        declared: Boolean = false,
    ): Method? = runCatching {
        val method = if (declared) cls.getDeclaredMethod(name) else cls.getMethod(name)
        if (declared) method.isAccessible = true
        method
    }.getOrNull()

    private fun resolveRk3026() {
        if (rk3026Resolved) return
        rk3026Resolved = true
        try {
            @Suppress("UNCHECKED_CAST")
            val enumCls = Class.forName("android.view.View\$EINK_MODE") as Class<Enum<*>>
            rk3026RequestEpdMode = View::class.java.getMethod(
                "requestEpdMode",
                enumCls,
                Boolean::class.javaPrimitiveType,
            )
            rk3026FullEnum = enumCls.enumConstants?.firstOrNull { it.name == RK3026_FULL_ENUM }
        } catch (_: Throwable) {
            rk3026RequestEpdMode = null
            rk3026FullEnum = null
        }
    }

    private fun resolveNtxMethod(): Method? {
        if (!ntxResolved) {
            ntxResolved = true
            ntxPostInvalidateDelayed = try {
                View::class.java.getMethod(
                    "postInvalidateDelayed",
                    Long::class.javaPrimitiveType,
                    Int::class.javaPrimitiveType,
                    Int::class.javaPrimitiveType,
                    Int::class.javaPrimitiveType,
                    Int::class.javaPrimitiveType,
                    Int::class.javaPrimitiveType,
                )
            } catch (_: Throwable) {
                null
            }
        }
        return ntxPostInvalidateDelayed
    }

    private fun resolveLenovoMethod(): Method? {
        if (!lenovoResolved) {
            lenovoResolved = true
            lenovoScreenRefresh = try {
                Class.forName("android.os.EinkManager").getMethod(
                    "screenRefresh",
                    Boolean::class.javaPrimitiveType,
                    Int::class.javaPrimitiveType,
                )
            } catch (_: Throwable) {
                null
            }
        }
        return lenovoScreenRefresh
    }
}
