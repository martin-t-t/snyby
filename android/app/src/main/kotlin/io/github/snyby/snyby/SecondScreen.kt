package io.github.snyby.snyby

import android.app.Activity
import android.app.Presentation
import android.content.Context
import android.graphics.Color
import android.graphics.drawable.ColorDrawable
import android.hardware.display.DisplayManager
import android.os.Build
import android.os.Bundle
import android.os.Handler
import android.os.Looper
import android.util.Log
import android.view.Display
import android.view.WindowManager
import io.flutter.FlutterInjector
import io.flutter.embedding.android.FlutterView
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.embedding.engine.FlutterEngineGroup
import io.flutter.embedding.engine.dart.DartExecutor
import io.flutter.plugin.common.MethodChannel

/**
 * The second screen (0.9): on a device with a second display, such as the
 * AYN Thor's bottom screen, a second Flutter engine (`secondScreenMain` in
 * lib/main.dart) shows the player controls there, in a [Presentation].
 *
 * The two engines share nothing: this class relays the state the app sends
 * ("send") to the second engine, and the commands the second engine sends
 * back to the app ("command").
 */
class SecondScreen(
    private val activity: Activity,
    main: FlutterEngine,
) : DisplayManager.DisplayListener {
    private val channel = MethodChannel(main.dartExecutor.binaryMessenger, "snyby/second_screen")
    private val displays = activity.getSystemService(DisplayManager::class.java)
    private val handler = Handler(Looper.getMainLooper())
    private val prefs = activity.getSharedPreferences("second_screen", Context.MODE_PRIVATE)
    private var engine: FlutterEngine? = null
    private var remote: MethodChannel? = null
    private var presentation: RemotePresentation? = null
    private var wanted = false

    init {
        channel.setMethodCallHandler { call, result ->
            when (call.method) {
                "available" -> result.success(target() != null)
                "model" -> result.success("${Build.MANUFACTURER} ${Build.MODEL}".trim())
                "show" -> {
                    wanted = true
                    show()
                    result.success(presentation != null)
                }
                "hide" -> {
                    wanted = false
                    hide()
                    result.success(null)
                }
                "send" -> {
                    remote?.invokeMethod("state", call.arguments)
                    result.success(null)
                }
                else -> result.notImplemented()
            }
        }
        displays.registerDisplayListener(this, handler)
    }

    /** The display SnyBy itself is on (the AYN menu can move it to the bottom screen). */
    @Suppress("DEPRECATION")
    private fun ownDisplay(): Int =
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
            activity.display?.displayId ?: Display.DEFAULT_DISPLAY
        } else {
            activity.windowManager.defaultDisplay.displayId
        }

    /**
     * A display that takes a presentation, is on, is not private, and is not
     * the one SnyBy is on: the controls never cover SnyBy itself.
     */
    private fun target(): Display? {
        val own = ownDisplay()
        return displays.getDisplays(DisplayManager.DISPLAY_CATEGORY_PRESENTATION)
            .firstOrNull { usable(it, own) }
    }

    private fun usable(d: Display, own: Int): Boolean =
        d.isValid &&
            d.displayId != own &&
            d.state == Display.STATE_ON &&
            d.flags and Display.FLAG_PRIVATE == 0

    private fun secondEngine(): FlutterEngine {
        engine?.let { return it }
        val bundle = FlutterInjector.instance().flutterLoader().findAppBundlePath()
        // No plugins: the second screen only draws and talks over its channel
        // (audio_service and the others belong to the main engine).
        val e = FlutterEngineGroup(activity).createAndRunEngine(
            FlutterEngineGroup.Options(activity)
                .setDartEntrypoint(DartExecutor.DartEntrypoint(bundle, "secondScreenMain"))
                .setAutomaticallyRegisterPlugins(false),
        )
        remote = MethodChannel(e.dartExecutor.binaryMessenger, "snyby/second_screen/remote").apply {
            setMethodCallHandler { call, result ->
                when (call.method) {
                    "command" -> channel.invokeMethod("command", call.arguments)
                    "ready" -> channel.invokeMethod("ready", null)
                    // How far the screen is dimmed, kept between starts.
                    "dim" -> {
                        result.success(prefs.getInt("dim", 0))
                        return@setMethodCallHandler
                    }
                    "setDim" -> prefs.edit().putInt("dim", call.arguments as? Int ?: 0).apply()
                }
                result.success(null)
            }
        }
        engine = e
        return e
    }

    private fun show() {
        if (presentation != null || activity.isFinishing) return
        val display = target() ?: return
        val p = RemotePresentation(activity, display, secondEngine())
        p.setOnDismissListener { if (presentation === p) presentation = null }
        try {
            p.show()
            presentation = p
        } catch (e: WindowManager.InvalidDisplayException) {
            Log.w("SnyBy", "second screen: display ${display.displayId} refused the presentation", e)
        }
    }

    private fun hide() {
        val p = presentation ?: return
        presentation = null
        p.dismiss()
    }

    /**
     * SnyBy went to the background (false) or came back (true): the second
     * engine stops drawing while its screen is hidden with the app.
     */
    fun foreground(on: Boolean) {
        val e = engine ?: return
        if (presentation == null) return
        if (on) e.lifecycleChannel.appIsResumed() else e.lifecycleChannel.appIsPaused()
    }

    fun destroy() {
        hide()
        displays.unregisterDisplayListener(this)
        channel.setMethodCallHandler(null)
        remote?.setMethodCallHandler(null)
        remote = null
        engine?.destroy()
        engine = null
    }

    override fun onDisplayAdded(displayId: Int) {
        if (wanted) show()
        channel.invokeMethod("displays", null)
    }

    override fun onDisplayRemoved(displayId: Int) {
        if (presentation?.display?.displayId == displayId) hide()
        channel.invokeMethod("displays", null)
    }

    /**
     * A display changed: turned off, its mode changed in the AYN menu, or
     * SnyBy moved. Android dismisses a presentation whose display changes
     * size; the controls go where they may, and come back once they can.
     */
    override fun onDisplayChanged(displayId: Int) {
        val shown = presentation?.display
        if (shown != null && !usable(shown, ownDisplay())) hide()
        if (wanted && presentation == null) show()
        channel.invokeMethod("displays", null)
    }
}

/** The second engine's view, full screen on the second display. */
class RemotePresentation(
    context: Context,
    display: Display,
    private val engine: FlutterEngine,
) : Presentation(context, display) {
    private var view: FlutterView? = null

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        window?.setBackgroundDrawable(ColorDrawable(Color.BLACK))
        // Taps work, but keys (the Thor's buttons) stay with the app above.
        window?.addFlags(WindowManager.LayoutParams.FLAG_NOT_FOCUSABLE)
        val v = FlutterView(context)
        setContentView(v)
        v.attachToFlutterEngine(engine)
        engine.lifecycleChannel.appIsResumed()
        view = v
    }

    override fun onStop() {
        view?.detachFromFlutterEngine()
        view = null
        engine.lifecycleChannel.appIsPaused()
        super.onStop()
    }
}
