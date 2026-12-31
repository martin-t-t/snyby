package io.github.snyby.snyby

import android.Manifest
import android.app.Activity
import android.content.ContentResolver
import android.content.ContentUris
import android.content.Context
import android.content.pm.PackageManager
import android.graphics.Bitmap
import android.net.Uri
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.provider.MediaStore
import android.util.Size
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.ByteArrayOutputStream
import java.io.File
import java.io.FileNotFoundException
import java.util.concurrent.Executors

/**
 * The music already on this device (0.9.12), as Android's MediaStore lists
 * it: the counterpart of the iPhone's `MediaLibraryChannel`, with the same
 * methods (lib/library/device_music_library.dart). Only read: nothing here
 * changes, moves or deletes a song.
 *
 * A song's id is `<row>-<size>-<modified>`: MediaStore may number its rows
 * anew, and an old id must not turn into another song.
 */
object MediaLibrary {
    private const val PERMISSION_REQUEST = 7302
    private const val PREFS = "snyby_media_library"
    private const val ASKED = "asked"
    private val extensions = setOf(
        "mp3", "m4a", "flac", "ogg", "opus", "wav", "aac", "wma", "mp4", "oga",
        "mka", "aif", "aiff", "ape", "wv", "m4b",
    )
    private val songs: Uri = MediaStore.Audio.Media.EXTERNAL_CONTENT_URI
    private val permission =
        if (Build.VERSION.SDK_INT >= 33) Manifest.permission.READ_MEDIA_AUDIO
        else Manifest.permission.READ_EXTERNAL_STORAGE

    // Two: the song about to play need not wait for one copied ahead.
    private val worker = Executors.newFixedThreadPool(2)
    private val main = Handler(Looper.getMainLooper())

    /** Whether SnyBy is on screen: Android only asks then. */
    var visible = false

    /** The answer to the permission dialog now shown. */
    private var asking: MethodChannel.Result? = null

    fun register(activity: Activity, engine: FlutterEngine) {
        val context = activity.applicationContext
        // The dialog of an activity that is gone gets no answer.
        answer(context)
        MethodChannel(engine.dartExecutor.binaryMessenger, "snyby/media_library")
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "authorizationStatus" -> result.success(status(context))
                    "requestAuthorization" -> ask(activity, result)
                    "songs" -> run(result) { list(context.contentResolver) }
                    "lastModified" -> run(result) {
                        if (Build.VERSION.SDK_INT >= 30) {
                            MediaStore.getGeneration(context, MediaStore.VOLUME_EXTERNAL)
                        } else {
                            null
                        }
                    }
                    "export" -> {
                        val id = call.argument<String>("persistentID")
                        val dest = call.argument<String>("destPath")
                        if (id == null || dest == null) {
                            result.error("bad_arguments", "no song or no path", null)
                        } else {
                            run(result) { copy(context.contentResolver, id, File(dest)) }
                        }
                    }
                    "artwork" -> {
                        val id = call.argument<String>("persistentID")
                        val max = call.argument<Int>("maxSize") ?: 512
                        if (id == null) {
                            result.success(null)
                        } else {
                            run(result) { artwork(context.contentResolver, id, max) }
                        }
                    }
                    else -> result.notImplemented()
                }
            }
    }

    /** From the activity: the user answered the dialog (or it was closed). */
    fun onPermissionResult(context: Context, code: Int, answers: IntArray) {
        if (code != PERMISSION_REQUEST) return
        // Empty: closed without an answer, asked again another time.
        if (answers.isNotEmpty()) {
            context.getSharedPreferences(PREFS, Context.MODE_PRIVATE)
                .edit().putBoolean(ASKED, true).apply()
        }
        answer(context)
    }

    private fun answer(context: Context) {
        val result = asking ?: return
        asking = null
        result.success(status(context))
    }

    private fun status(context: Context): String {
        if (context.checkSelfPermission(permission) == PackageManager.PERMISSION_GRANTED) {
            return "authorized"
        }
        val asked = context.getSharedPreferences(PREFS, Context.MODE_PRIVATE)
            .getBoolean(ASKED, false)
        return if (asked) "denied" else "notDetermined"
    }

    private fun ask(activity: Activity, result: MethodChannel.Result) {
        val now = status(activity)
        // In the background nobody would see it: asked at a later sync.
        if (now != "notDetermined" || !visible || asking != null) {
            result.success(now)
            return
        }
        asking = result
        activity.requestPermissions(arrayOf(permission), PERMISSION_REQUEST)
    }

    /** [work] off the main thread, its value or error given to [result]. */
    private fun run(result: MethodChannel.Result, work: () -> Any?) {
        worker.execute {
            try {
                val value = work()
                main.post { result.success(value) }
            } catch (e: Exception) {
                main.post { result.error("media_library", e.message ?: e.toString(), null) }
            }
        }
    }

    private fun list(resolver: ContentResolver): List<Map<String, Any?>> {
        val recent = Build.VERSION.SDK_INT >= 30
        val columns = mutableListOf(
            MediaStore.Audio.Media._ID,
            MediaStore.Audio.Media.SIZE,
            MediaStore.Audio.Media.DATE_MODIFIED,
            MediaStore.Audio.Media.TITLE,
            MediaStore.Audio.Media.ARTIST,
            MediaStore.Audio.Media.ALBUM,
            MediaStore.Audio.Media.TRACK,
            MediaStore.Audio.Media.DURATION,
        )
        var where = "${MediaStore.Audio.Media.IS_MUSIC} != 0"
        if (recent) {
            columns += MediaStore.Audio.Media.ALBUM_ARTIST
            // Protected songs are never used.
            where += " AND (${MediaStore.Audio.Media.IS_DRM} IS NULL" +
                " OR ${MediaStore.Audio.Media.IS_DRM} = 0)"
        }
        val found = mutableListOf<Map<String, Any?>>()
        val cursor = resolver.query(songs, columns.toTypedArray(), where, null, null)
            ?: throw IllegalStateException("the music on this device cannot be read")
        cursor.use { c ->
            // Android's word for a missing tag is "<unknown>".
            fun text(i: Int) =
                c.getString(i)?.takeIf { it != MediaStore.UNKNOWN_STRING } ?: ""
            while (c.moveToNext()) {
                // Disc 2 track 3 is 2003.
                val track = c.getInt(6) % 1000
                found.add(mapOf(
                    "persistentID" to "${c.getLong(0)}-${c.getLong(1)}-${c.getLong(2)}",
                    "title" to text(3),
                    "artist" to text(4),
                    "albumTitle" to text(5),
                    "trackNumber" to track.takeIf { it > 0 },
                    "playbackDuration" to c.getLong(7),
                    "albumArtist" to (if (recent) text(8) else ""),
                ))
            }
        }
        return found
    }

    /** The song [id], its size and its extension; throws when it is gone. */
    private fun find(resolver: ContentResolver, id: String): Pair<Uri, String> {
        val row = id.substringBefore('-').toLongOrNull()
            ?: throw FileNotFoundException("no song $id")
        val uri = ContentUris.withAppendedId(songs, row)
        val columns = arrayOf(
            MediaStore.Audio.Media.SIZE,
            MediaStore.Audio.Media.DATE_MODIFIED,
            MediaStore.Audio.Media.DISPLAY_NAME,
            MediaStore.Audio.Media.MIME_TYPE,
        )
        resolver.query(uri, columns, null, null, null)?.use { c ->
            if (c.moveToFirst() && "$row-${c.getLong(0)}-${c.getLong(1)}" == id) {
                val name = c.getString(2) ?: ""
                return Pair(uri, extension(name, c.getString(3) ?: ""))
            }
        }
        throw FileNotFoundException("song $id is not on this device any more")
    }

    private fun extension(name: String, mime: String): String {
        val own = name.substringAfterLast('.', "").lowercase()
        if (own in extensions) return own
        return when (mime.lowercase()) {
            "audio/mpeg" -> "mp3"
            "audio/mp4", "audio/m4a", "audio/x-m4a" -> "m4a"
            "audio/flac", "audio/x-flac" -> "flac"
            "audio/ogg", "application/ogg" -> "ogg"
            "audio/opus" -> "opus"
            "audio/x-wav", "audio/wav" -> "wav"
            else -> "mka"
        }
    }

    /**
     * Copies the song as it is next to [dest], with its own extension.
     * Under another name until it is whole: a cut copy is never played.
     */
    private fun copy(resolver: ContentResolver, id: String, dest: File): String {
        val (uri, extension) = find(resolver, id)
        val whole = File(dest.parentFile, "${dest.nameWithoutExtension}.$extension")
        val part = File(dest.parentFile, "${dest.nameWithoutExtension}.part")
        try {
            val input = resolver.openInputStream(uri)
                ?: throw FileNotFoundException("song $id cannot be opened")
            input.use { from -> part.outputStream().use { to -> from.copyTo(to, 256 * 1024) } }
            if (!part.renameTo(whole)) throw IllegalStateException("the copy could not be named")
        } finally {
            part.delete()
        }
        return whole.path
    }

    private fun artwork(resolver: ContentResolver, id: String, max: Int): ByteArray? {
        return try {
            val (uri, _) = find(resolver, id)
            val picture = resolver.loadThumbnail(uri, Size(max, max), null)
            val out = ByteArrayOutputStream()
            picture.compress(Bitmap.CompressFormat.JPEG, 90, out)
            picture.recycle()
            out.toByteArray()
        } catch (e: java.io.IOException) {
            null // no picture in it, or the song is gone
        }
    }
}
