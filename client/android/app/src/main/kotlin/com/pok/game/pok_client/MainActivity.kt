package com.pok.game.pok_client

import android.content.pm.PackageInfo
import android.content.pm.PackageManager
import android.os.Build
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import io.flutter.plugin.common.StandardMethodCodec
import java.io.File

class MainActivity : FlutterActivity() {
    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        val messenger = flutterEngine.dartExecutor.binaryMessenger
        MethodChannel(
            messenger, "pok/update", StandardMethodCodec.INSTANCE,
            messenger.makeBackgroundTaskQueue()
        ).setMethodCallHandler { call, result ->
            if (call.method != "verifyApk") {
                result.notImplemented()
                return@setMethodCallHandler
            }
            val valid = try {
                val path = call.argument<String>("path")
                val code = call.argument<Int>("versionCode")
                path != null && code != null && verifyApk(path, code)
            } catch (_: Exception) {
                false
            }
            result.success(valid)
        }
    }

    @Suppress("DEPRECATION")
    private fun verifyApk(path: String, expectedCode: Int): Boolean {
        val apk = File(path).canonicalFile
        if (!apk.isFile || apk.parentFile != cacheDir.canonicalFile) return false
        val modern = Build.VERSION.SDK_INT >= Build.VERSION_CODES.P
        val flags = if (modern) PackageManager.GET_SIGNING_CERTIFICATES else PackageManager.GET_SIGNATURES
        val candidate = packageManager.getPackageArchiveInfo(apk.path, flags) ?: return false
        val installed = packageManager.getPackageInfo(packageName, flags)
        fun PackageInfo.code() = if (modern) longVersionCode else versionCode.toLong()
        fun PackageInfo.signers() =
            (if (modern) signingInfo?.apkContentsSigners else signatures)?.toSet().orEmpty()

        val signers = candidate.signers()
        return candidate.packageName == packageName &&
            candidate.code() == expectedCode.toLong() && candidate.code() > installed.code() &&
            signers.isNotEmpty() && signers == installed.signers()
    }
}
