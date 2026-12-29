package me.hyliu.fluent_reader_lite

import android.Manifest
import android.app.AlarmManager
import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.database.sqlite.SQLiteDatabase
import android.os.Build
import android.os.SystemClock
import java.net.HttpURLConnection
import java.net.URL
import java.text.SimpleDateFormat
import java.util.Locale
import java.util.TimeZone
import java.util.regex.Pattern

/**
 * Hourly background check for new feed items. Deliberately lightweight and
 * dependency-free: an inexact AlarmManager alarm fires a BroadcastReceiver
 * which reads the sources table read-only, fetches each feed over HTTP, and
 * compares the newest pubDate with the stored `latest` timestamp. It never
 * writes to the database — opening the app runs the normal sync and stores
 * the new items. A notification is posted only when a feed has newer items.
 */
object BgCheck {
    private const val ACTION = "me.hyliu.fluent_reader_lite.BG_CHECK"
    private const val INTERVAL_MS = 60 * 60 * 1000L
    private const val CHANNEL_ID = "new_articles"
    private const val NOTIFY_ID = 1001
    private const val MAX_BODY = 400_000

    private fun prefs(c: Context) =
        c.getSharedPreferences("FlutterSharedPreferences", Context.MODE_PRIVATE)

    private fun state(c: Context) =
        c.getSharedPreferences("frlite_bg", Context.MODE_PRIVATE)

    fun isEnabled(c: Context): Boolean = prefs(c).getBoolean("flutter.bgCheck", true)

    private fun pendingIntent(c: Context): PendingIntent {
        val intent = Intent(c, BgCheckReceiver::class.java).setAction(ACTION)
        val flags = PendingIntent.FLAG_UPDATE_CURRENT or
            (if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.M) PendingIntent.FLAG_IMMUTABLE else 0)
        return PendingIntent.getBroadcast(c, 0, intent, flags)
    }

    fun schedule(c: Context, force: Boolean = false) {
        val am = c.getSystemService(Context.ALARM_SERVICE) as? AlarmManager ?: return
        val pi = pendingIntent(c)
        am.cancel(pi)
        // `force` comes from the settings toggle: Flutter's SharedPreferences
        // write is async, so reading flutter.bgCheck here can still see the old
        // value right after the user flips the switch.
        if (!force && !isEnabled(c)) {
            state(c).edit().putBoolean("scheduled", false).apply()
            return
        }
        am.setInexactRepeating(
            AlarmManager.ELAPSED_REALTIME_WAKEUP,
            SystemClock.elapsedRealtime() + INTERVAL_MS,
            INTERVAL_MS,
            pi,
        )
        state(c).edit().putBoolean("scheduled", true).apply()
    }

    fun cancel(c: Context) {
        val am = c.getSystemService(Context.ALARM_SERVICE) as? AlarmManager
        am?.cancel(pendingIntent(c))
        state(c).edit().putBoolean("scheduled", false).apply()
    }

    fun ensureScheduled(c: Context) {
        val scheduled = state(c).getBoolean("scheduled", false)
        if (isEnabled(c) && !scheduled) schedule(c)
        else if (!isEnabled(c) && scheduled) cancel(c)
    }

    fun checkAndNotify(context: Context) {
        val dbFile = context.getDatabasePath("frlite.db")
        if (!dbFile.exists()) return
        val sources = ArrayList<Triple<String, String, Long>>()
        try {
            val db = SQLiteDatabase.openDatabase(dbFile.path, null, SQLiteDatabase.OPEN_READONLY)
            db.use { d ->
                val c = d.rawQuery("SELECT sid, url, latest FROM sources", null)
                c.use { cur ->
                    while (cur.moveToNext()) {
                        val sid = cur.getString(0) ?: continue
                        val url = cur.getString(1) ?: continue
                        if (url.isEmpty()) continue
                        sources.add(Triple(sid, url, cur.getLong(2)))
                    }
                }
            }
        } catch (_: Throwable) {
            return
        }
        var changed = 0
        var firstTitle: String? = null
        for ((_, url, latest) in sources) {
            if (latest <= 0) continue
            try {
                val conn = URL(url).openConnection() as HttpURLConnection
                conn.connectTimeout = 8000
                conn.readTimeout = 8000
                conn.instanceFollowRedirects = true
                conn.setRequestProperty(
                    "User-Agent",
                    "Mozilla/5.0 (compatible; FluentReaderLite/1.1; +https://github.com/yang991178/fluent-reader-lite)",
                )
                conn.setRequestProperty(
                    "Accept",
                    "application/rss+xml, application/atom+xml, application/xml, text/xml, */*",
                )
                val code = conn.responseCode
                if (code !in 200..299) {
                    conn.disconnect()
                    continue
                }
                val body = conn.inputStream.use { readLimited(it) }
                conn.disconnect()
                val newest = newestDate(body) ?: continue
                if (newest > latest) {
                    changed++
                    if (firstTitle == null) firstTitle = firstItemTitle(body)
                }
            } catch (_: Throwable) {
                // One unreachable source must not block the rest.
            }
        }
        if (changed > 0) notify(context, changed, firstTitle)
    }

    private fun readLimited(input: java.io.InputStream): String {
        val buf = ByteArray(16 * 1024)
        val out = java.io.ByteArrayOutputStream()
        while (out.size() < MAX_BODY) {
            val n = input.read(buf)
            if (n <= 0) break
            out.write(buf, 0, minOf(n, MAX_BODY - out.size()))
        }
        return out.toByteArray().toString(Charsets.UTF_8)
    }

    private val DATE_PATTERNS = listOf(
        "EEE, dd MMM yyyy HH:mm:ss Z",
        "EEE, dd MMM yyyy HH:mm:ss zzz",
        "EEE, dd MMM yyyy HH:mm Z",
        "yyyy-MM-dd'T'HH:mm:ss'Z'",
        "yyyy-MM-dd'T'HH:mm:ssXXX",
        "yyyy-MM-dd'T'HH:mm:ss.SSSXXX",
        "yyyy-MM-dd'T'HH:mm:ss",
        "yyyy-MM-dd HH:mm:ss",
    )

    private fun parseDate(raw: String): Long? {
        val s = raw.trim()
        if (s.isEmpty()) return null
        for (p in DATE_PATTERNS) {
            try {
                val f = SimpleDateFormat(p, Locale.ENGLISH)
                f.isLenient = true
                if (p.endsWith("'Z'")) f.timeZone = TimeZone.getTimeZone("UTC")
                val d = f.parse(s) ?: continue
                return d.time
            } catch (_: Throwable) {
                // try next pattern
            }
        }
        return null
    }

    private fun datesIn(body: String, tag: String): List<String> {
        val out = ArrayList<String>()
        val p = Pattern.compile("<$tag[^>]*>([^<]+)</$tag>", Pattern.CASE_INSENSITIVE)
        val m = p.matcher(body)
        while (m.find()) {
            m.group(1)?.let { out.add(it.trim()) }
        }
        return out
    }

    private fun newestDate(body: String): Long? {
        var newest: Long? = null
        var raws = datesIn(body, "pubDate")
        if (raws.isEmpty()) raws = datesIn(body, "published")
        if (raws.isEmpty()) raws = datesIn(body, "updated")
        for (raw in raws) {
            val d = parseDate(raw) ?: continue
            if (newest == null || d > newest) newest = d
        }
        return newest
    }

    private fun firstItemTitle(body: String): String? {
        val item = Pattern.compile("<item[ >].*?</item>", Pattern.DOTALL).matcher(body)
        val entry = Pattern.compile("<entry[ >].*?</entry>", Pattern.DOTALL).matcher(body)
        val block = when {
            item.find() -> item.group(0)
            entry.find() -> entry.group(0)
            else -> return null
        }
        val t = Pattern.compile(
            "<title[^>]*>(?:<!\\[CDATA\\[)?(.*?)(?:\\]\\]>)?</title>",
            Pattern.DOTALL or Pattern.CASE_INSENSITIVE,
        ).matcher(block!!)
        if (!t.find()) return null
        val title = t.group(1)
            ?.replace(Regex("<[^>]+>"), "")
            ?.replace("&amp;", "&")
            ?.replace("&lt;", "<")
            ?.replace("&gt;", ">")
            ?.replace("&quot;", "\"")
            ?.replace("&#39;", "'")
            ?.trim()
            ?: return null
        return if (title.length > 40) title.take(40) + "…" else title
    }

    private fun notify(context: Context, count: Int, title: String?) {
        val nm = context.getSystemService(Context.NOTIFICATION_SERVICE) as? NotificationManager ?: return
        if (Build.VERSION.SDK_INT >= 33 &&
            context.checkSelfPermission(Manifest.permission.POST_NOTIFICATIONS) !=
            PackageManager.PERMISSION_GRANTED
        ) {
            return
        }
        if (Build.VERSION.SDK_INT >= 26) {
            val ch = NotificationChannel(
                CHANNEL_ID,
                "新文章",
                NotificationManager.IMPORTANCE_DEFAULT,
            )
            nm.createNotificationChannel(ch)
        }
        val launch = context.packageManager.getLaunchIntentForPackage(context.packageName)
            ?: Intent().setPackage(context.packageName)
        launch.flags = Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_CLEAR_TOP
        val piFlags = PendingIntent.FLAG_UPDATE_CURRENT or
            (if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.M) PendingIntent.FLAG_IMMUTABLE else 0)
        val pi = PendingIntent.getActivity(context, 0, launch, piFlags)
        val text = if (!title.isNullOrEmpty()) {
            "有 $count 个订阅源有新文章：$title"
        } else {
            "有 $count 个订阅源有新文章"
        }
        val builder = if (Build.VERSION.SDK_INT >= 26) {
            Notification.Builder(context, CHANNEL_ID)
        } else {
            @Suppress("DEPRECATION")
            Notification.Builder(context)
        }
        builder
            .setSmallIcon(android.R.drawable.ic_dialog_info)
            .setContentTitle("Fluent Reader")
            .setContentText(text)
            .setStyle(Notification.BigTextStyle().bigText(text))
            .setAutoCancel(true)
            .setOnlyAlertOnce(true)
            .setContentIntent(pi)
        try {
            nm.notify(NOTIFY_ID, builder.build())
        } catch (_: Throwable) {
            // Permission revoked or notifications disabled — ignore.
        }
    }
}

class BgCheckReceiver : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent) {
        if (intent.action == Intent.ACTION_BOOT_COMPLETED) {
            BgCheck.schedule(context)
            return
        }
        if (!BgCheck.isEnabled(context)) return
        val pending = goAsync()
        Thread {
            try {
                BgCheck.checkAndNotify(context.applicationContext)
            } catch (_: Throwable) {
            } finally {
                pending.finish()
            }
        }.start()
    }
}
