package io.github.aaronbamblett.tsumiru

import android.content.ActivityNotFoundException
import android.content.Context
import android.content.Intent
import android.os.Build
import androidx.core.content.FileProvider
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.File

object AppUpdateChannel {
    private const val EXPECTED_PACKAGE = "io.github.aaronbamblett.tsumiru"

    fun register(context: Context, engine: FlutterEngine) {
        MethodChannel(engine.dartExecutor.binaryMessenger, "tsumiru/app_update")
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "isAvailable" ->
                        result.success(context.packageName == EXPECTED_PACKAGE)
                    "supportedAbis" ->
                        result.success(Build.SUPPORTED_ABIS.toList())
                    "install" -> {
                        try {
                            val path = call.argument<String>("path")
                                ?: return@setMethodCallHandler result.error(
                                    "INVALID_ARGS", "Path is required", null
                                )
                            if (context.packageName != EXPECTED_PACKAGE) {
                                return@setMethodCallHandler result.error(
                                    "WRONG_PACKAGE", "Unexpected package", null
                                )
                            }
                            val base = File(context.cacheDir, "app_update")
                                .canonicalFile
                            val target = try {
                                File(path).canonicalFile
                            } catch (e: Exception) {
                                return@setMethodCallHandler result.error(
                                    "INVALID_PATH", e.message, null
                                )
                            }
                            if (target.parentFile != base || !target.isFile) {
                                return@setMethodCallHandler result.error(
                                    "INVALID_PATH",
                                    "APK outside the update directory",
                                    null
                                )
                            }
                            val uri = FileProvider.getUriForFile(
                                context,
                                "${context.packageName}.fileprovider",
                                target
                            )
                            val intent = Intent(Intent.ACTION_VIEW).apply {
                                setDataAndType(
                                    uri,
                                    "application/vnd.android.package-archive"
                                )
                                addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
                                addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                                addFlags(Intent.FLAG_ACTIVITY_CLEAR_TASK)
                            }
                            context.startActivity(intent)
                            result.success(true)
                        } catch (e: ActivityNotFoundException) {
                            result.error("NO_INSTALLER", e.message, null)
                        } catch (e: Exception) {
                            result.error("INSTALL_FAILED", e.message, null)
                        }
                    }
                    else -> result.notImplemented()
                }
            }
    }
}
