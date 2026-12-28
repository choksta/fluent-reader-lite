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
import android.os.PowerManager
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

    private fun existingPendingIntent(c: Context): PendingIntent? {
        val intent = Intent(c, BgCheckReceiver::class.java).setAction(ACTION)
        val flags = PendingIntent.FLAG_NO_CREATE or
            (if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.M) PendingIntent.FLAG_IMMUTABLE else 0)
        return PendingIntent.getBroadcast(c, 0, intent, flags)
    }

    fun ensureScheduled(c: Context) {
        val scheduled = state(c).getBoolean("scheduled", false)
        // The system drops alarms on force-stop / package update while the
        // persisted flag stays true, so check the alarm itself is still there.
        val alarmAlive = existingPendingIntent(c) != null
        if (isEnabled(c)) {
            if (!scheduled || !alarmAlive) schedule(c, true)
        } else if (scheduled) {
            cancel(c)
        }
    }

    fun checkAndNotify(context: Context) {
        val dbFile = context.getDatabasePath("frlite.db")
        if (!dbFile.exists()) return
        val sources = ArrayList<Triple<String, String, Long>>()
        try {
            val db = SQLiteDatabase.openDatabase(dbFile.path, null, SQLiteDatabase.OPEN_READONLY)
            db.use { d ->
                val c = d.rawQuery("SELECT sid, url, latest FROM sources WHERE hidden = 0", null)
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
        val st = state(context)
        var changed = 0
        var firstTitle: String? = null
        val seenEdits = st.edit()
        for ((sid, url, latest) in sources) {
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
                // Remember what we already alerted for: while the user does
                // not open the app, `latest` in the DB never moves, so
                // comparing with it alone re-alerted every hour.
                val seen = st.getLong("seen_$sid", 0L)
                if (newest > latest && newest > seen) {
                    changed++
                    seenEdits.putLong("seen_$sid", newest)
                    if (firstTitle == null) firstTitle = newestItemTitle(body)
                }
            } catch (_: Throwable) {
                // One unreachable source must not block the rest.
            }
        }
        seenEdits.apply()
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
        // Allow the text to be wrapped in CDATA: some feeds publish
        // <pubDate><![CDATA[...]]></pubDate>, which the plain pattern missed.
        val p = Pattern.compile(
            "<$tag[^>]*>\\s*(?:<!\\[CDATA\\[)?\\s*([^<]*?)\\s*(?:\\]\\]>)?\\s*</$tag>",
            Pattern.CASE_INSENSITIVE,
        )
        val m = p.matcher(body)
        while (m.find()) {
            val v = m.group(1)?.trim()
            if (!v.isNullOrEmpty()) out.add(v)
        }
        return out
    }

    private fun newestDate(body: String): Long? {
        var newest: Long? = null
        var raws = datesIn(body, "pubDate")
        if (raws.isEmpty()) raws = datesIn(body, "published")
        if (raws.isEmpty()) raws = datesIn(body, "updated")
        if (raws.isEmpty()) raws = datesIn(body, "dc:date")
        for (raw in raws) {
            val d = parseDate(raw) ?: continue
            if (newest == null || d > newest) newest = d
        }
        return newest
    }

    private fun titleOf(block: String): String? {
        val t = Pattern.compile(
            "<title[^>]*>(?:<!\\[CDATA\\[)?(.*?)(?:\\]\\]>)?</title>",
            Pattern.DOTALL or Pattern.CASE_INSENSITIVE,
        ).matcher(block)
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

    /** Title of the entry with the newest date (not just the first entry). */
    private fun newestItemTitle(body: String): String? {
        val itemM = Pattern.compile("<item[ >].*?</item>", Pattern.DOTALL).matcher(body)
        val entryM = Pattern.compile("<entry[ >].*?</entry>", Pattern.DOTALL).matcher(body)
        var best: String? = null
        var bestDate = Long.MIN_VALUE
        fun consider(block: String) {
            val d = newestDate(block) ?: return
            if (d > bestDate) {
                bestDate = d
                best = block
            }
        }
        var found = false
        while (itemM.find()) {
            found = true
            consider(itemM.group(0))
        }
        if (!found) {
            while (entryM.find()) {
                found = true
                consider(entryM.group(0))
            }
        }
        val block = best ?: return null
        return titleOf(block)
    }

    private fun notify(context: Context, count: Int, title: String?) {
        val nm = context.getSystemService(Context.NOTIFICATION_SERVICE) as? NotificationManager ?: return
        if (Build.VERSION.SDK_INT >= 33 &&
            context.checkSelfPermission(Manifest.permission.POST_NOTIFICATIONS) !=
            PackageManager.PERMISSION_GRANTED
        ) {
            return
        }
        val zh = Locale.getDefault().language.startsWith("zh")
        if (Build.VERSION.SDK_INT >= 26) {
            val ch = NotificationChannel(
                CHANNEL_ID,
                if (zh) "新文章" else "New articles",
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
        val text = if (zh) {
            if (!title.isNullOrEmpty()) "有 $count 个订阅源有新文章：$title"
            else "有 $count 个订阅源有新文章"
        } else {
            if (!title.isNullOrEmpty()) "$count feeds have new articles: $title"
            else "$count feeds have new articles"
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
        if (intent.action == Intent.ACTION_BOOT_COMPLETED ||
            intent.action == Intent.ACTION_MY_PACKAGE_REPLACED
        ) {
            // Both clear the alarm behind our back; re-arm from the real
            // state instead of trusting the persisted flag.
            BgCheck.ensureScheduled(context)
            return
        }
        if (!BgCheck.isEnabled(context)) return
        val pending = goAsync()
        Thread {
            val pm = context.getSystemService(Context.POWER_SERVICE) as? PowerManager
            val lock = pm?.newWakeLock(
                PowerManager.PARTIAL_WAKE_LOCK, "frlite:bgcheck"
            )
            try {
                lock?.acquire(10 * 60 * 1000L)
                BgCheck.checkAndNotify(context.applicationContext)
            } catch (_: Throwable) {
            } finally {
                try {
                    lock?.release()
                } catch (_: Throwable) {
                }
                pending.finish()
            }
        }.start()
    }
}
