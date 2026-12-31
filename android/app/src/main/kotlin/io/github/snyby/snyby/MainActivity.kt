package io.github.snyby.snyby

import android.view.View
import com.ryanheise.audioservice.AudioServiceActivity
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine

// AudioServiceActivity (audio_service) keeps the Flutter engine shared with
// the media session, so playback controls outside the app reach the player.
class MainActivity : AudioServiceActivity() {
    private var secondScreen: SecondScreen? = null

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        Updates.register(this, flutterEngine)
        BackgroundWork.register(this, flutterEngine)
        MediaLibrary.register(this, flutterEngine)
        secondScreen?.destroy()
        secondScreen = SecondScreen(this, flutterEngine)
    }

    override fun onStart() {
        super.onStart()
        MediaLibrary.visible = true
        // Android outlines the focused view (in green, around the whole app)
        // once buttons are used; SnyBy draws its own focus ring.
        findViewById<View>(FlutterActivity.FLUTTER_VIEW_ID)
            ?.defaultFocusHighlightEnabled = false
        secondScreen?.foreground(true)
    }

    override fun onStop() {
        MediaLibrary.visible = false
        secondScreen?.foreground(false)
        super.onStop()
    }

    override fun onRequestPermissionsResult(
        requestCode: Int,
        permissions: Array<String>,
        grantResults: IntArray,
    ) {
        super.onRequestPermissionsResult(requestCode, permissions, grantResults)
        BackgroundWork.onPermissionResult(this, requestCode, grantResults)
        MediaLibrary.onPermissionResult(this, requestCode, grantResults)
    }

    override fun cleanUpFlutterEngine(flutterEngine: FlutterEngine) {
        secondScreen?.destroy()
        secondScreen = null
        super.cleanUpFlutterEngine(flutterEngine)
    }
}
