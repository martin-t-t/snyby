package io.github.snyby.snyby

import android.app.Activity
import android.content.Intent
import android.net.Uri
import android.provider.Settings
import androidx.core.content.FileProvider
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.File

/** Shares a downloaded update (in the cache folder) with Android's installer. */
class UpdateFileProvider : FileProvider()

/**
 * Updates (0.9): the app downloads the release's signed APK and checks its
 * SHA-256 (lib/app/updates.dart); this hands it to Android's installer,
 * which asks the user to confirm. The first time, Android must let SnyBy
 * install apps: its setting opens instead.
 */
object Updates {
    fun register(activity: Activity, engine: FlutterEngine) {
        MethodChannel(engine.dartExecutor.binaryMessenger, "snyby/install")
            .setMethodCallHandler { call, result ->
                if (call.method != "install") {
                    result.notImplemented()
                    return@setMethodCallHandler
                }
                val path = call.arguments as? String
                if (path == null) {
                    result.error("bad_path", "no APK path", null)
                    return@setMethodCallHandler
                }
                try {
                    if (!activity.packageManager.canRequestPackageInstalls()) {
                        activity.startActivity(
                            Intent(
                                Settings.ACTION_MANAGE_UNKNOWN_APP_SOURCES,
                                Uri.parse("package:${activity.packageName}"),
                            ),
                        )
                        result.success("needs_permission")
                        return@setMethodCallHandler
                    }
                    val uri = FileProvider.getUriForFile(
                        activity,
                        "${activity.packageName}.updates",
                        File(path),
                    )
                    activity.startActivity(
                        Intent(Intent.ACTION_VIEW)
                            .setDataAndType(uri, "application/vnd.android.package-archive")
                            .addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION),
                    )
                    result.success("started")
                } catch (e: Exception) {
                    result.error("install_failed", e.message, null)
                }
            }
    }
}
