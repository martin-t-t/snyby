package io.github.snyby.snyby

import android.Manifest
import android.app.Activity
import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.app.Service
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.content.pm.ServiceInfo
import android.net.wifi.WifiManager
import android.os.Build
import android.os.IBinder
import android.os.PowerManager
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

/**
 * Downloads, torrents and syncs that go on when SnyBy leaves the screen
 * (lib/app/background_work.dart). The work itself is Dart code in the app's
 * engine: this service only keeps the app running, with a quiet notification
 * that says what it does.
 */
object BackgroundWork {
    private const val PERMISSION_REQUEST = 7301
    private var channel: MethodChannel? = null
    private var engine: FlutterEngine? = null

    fun register(activity: Activity, flutterEngine: FlutterEngine) {
        val app = activity.applicationContext
        val ch = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "snyby/background_work")
        channel = ch
        if (engine !== flutterEngine) {
            engine = flutterEngine
            flutterEngine.addEngineLifecycleListener(
                object : FlutterEngine.EngineLifecycleListener {
                    override fun onPreEngineRestart() = stop(app)

                    // SnyBy swiped away: nothing works any more, so the
                    // notification must not stay.
                    override fun onEngineWillDestroy() {
                        stop(app)
                        if (engine === flutterEngine) {
                            engine = null
                            channel = null
                        }
                    }
                },
            )
        }
        ch.setMethodCallHandler { call, result ->
            when (call.method) {
                "start" -> {
                    val started = start(app, call.arguments as? String ?: "")
                    if (started) askToNotify(activity)
                    result.success(started)
                }
                "update" -> {
                    BackgroundWorkService.running?.show(call.arguments as? String ?: "")
                    result.success(null)
                }
                "stop" -> {
                    stop(app)
                    result.success(null)
                }
                else -> result.notImplemented()
            }
        }
    }

    /** Android ended the service: Dart stops what may not go on without it. */
    fun ended() {
        channel?.invokeMethod("stopped", null)
    }

    // startService, not startForegroundService: SnyBy is on the screen, and
    // Android then doesn't crash the app when it refuses the foreground part.
    private fun start(app: Context, text: String): Boolean = try {
        app.startService(
            Intent(app, BackgroundWorkService::class.java)
                .putExtra(BackgroundWorkService.TEXT, text),
        ) != null
    } catch (e: IllegalStateException) {
        false // in the background already
    } catch (e: SecurityException) {
        false
    }

    private fun stop(app: Context) {
        app.stopService(Intent(app, BackgroundWorkService::class.java))
    }

    /** Android 13+: asked once. Refused, the work goes on without its notification. */
    private fun askToNotify(activity: Activity) {
        if (Build.VERSION.SDK_INT < 33 || activity.isFinishing) return
        val permission = Manifest.permission.POST_NOTIFICATIONS
        if (activity.checkSelfPermission(permission) == PackageManager.PERMISSION_GRANTED) return
        val prefs = activity.getSharedPreferences("background_work", Context.MODE_PRIVATE)
        if (prefs.getBoolean("asked", false)) return
        activity.requestPermissions(arrayOf(permission), PERMISSION_REQUEST)
    }

    /** From the activity: the user answered the dialog. */
    fun onPermissionResult(context: Context, code: Int, answers: IntArray) {
        // Empty: another dialog was up, or it was closed. Asked another time.
        if (code != PERMISSION_REQUEST || answers.isEmpty()) return
        context.getSharedPreferences("background_work", Context.MODE_PRIVATE)
            .edit().putBoolean("asked", true).apply()
    }
}

class BackgroundWorkService : Service() {
    companion object {
        const val TEXT = "text"
        private const val CHANNEL = "io.github.snyby.work"
        private const val ID = 7302

        /** Android's own limit for this kind of service, per day. */
        private const val LONGEST_MS = 6L * 60 * 60 * 1000

        /** The service, once it is in the foreground (main thread only). */
        var running: BackgroundWorkService? = null
            private set
    }

    private var wakeLock: PowerManager.WakeLock? = null
    private var wifiLock: WifiManager.WifiLock? = null

    override fun onBind(intent: Intent?): IBinder? = null

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        val text = intent?.getStringExtra(TEXT) ?: ""
        try {
            startForeground(ID, notification(text), ServiceInfo.FOREGROUND_SERVICE_TYPE_DATA_SYNC)
        } catch (e: IllegalStateException) {
            // Not on the screen any more, or the day's 6 hours are used up.
            end()
            return START_NOT_STICKY
        } catch (e: SecurityException) {
            end()
            return START_NOT_STICKY
        }
        running = this
        holdLocks()
        return START_NOT_STICKY
    }

    fun show(text: String) {
        getSystemService(NotificationManager::class.java).notify(ID, notification(text))
    }

    // Android 15+: 6 hours a day, then the service must stop at once.
    override fun onTimeout(startId: Int, fgsType: Int) = end()

    private fun end() {
        running = null
        stopSelf()
        BackgroundWork.ended()
    }

    override fun onDestroy() {
        running = null
        wakeLock?.let { if (it.isHeld) it.release() }
        wifiLock?.let { if (it.isHeld) it.release() }
        super.onDestroy()
    }

    /** With the screen off, the processor and the Wi-Fi stay awake. */
    private fun holdLocks() {
        if (wakeLock == null) {
            wakeLock = getSystemService(PowerManager::class.java)
                .newWakeLock(PowerManager.PARTIAL_WAKE_LOCK, "snyby:work")
                .apply {
                    setReferenceCounted(false)
                    acquire(LONGEST_MS)
                }
        }
        if (wifiLock == null) {
            val wifi = applicationContext.getSystemService(Context.WIFI_SERVICE) as WifiManager
            @Suppress("DEPRECATION")
            wifiLock = wifi.createWifiLock(WifiManager.WIFI_MODE_FULL_HIGH_PERF, "snyby:work")
                .apply {
                    setReferenceCounted(false)
                    acquire()
                }
        }
    }

    private fun notification(text: String): Notification {
        getSystemService(NotificationManager::class.java).createNotificationChannel(
            NotificationChannel(CHANNEL, "Downloads and sync", NotificationManager.IMPORTANCE_LOW)
                .apply { setShowBadge(false) },
        )
        val open = packageManager.getLaunchIntentForPackage(packageName)?.let {
            PendingIntent.getActivity(this, 0, it, PendingIntent.FLAG_IMMUTABLE)
        }
        return Notification.Builder(this, CHANNEL)
            .setSmallIcon(android.R.drawable.stat_sys_download)
            .setContentTitle("SnyBy")
            .setContentText(text)
            .setContentIntent(open)
            .setCategory(Notification.CATEGORY_PROGRESS)
            .setOngoing(true)
            .setOnlyAlertOnce(true)
            .setShowWhen(false)
            .build()
    }
}
