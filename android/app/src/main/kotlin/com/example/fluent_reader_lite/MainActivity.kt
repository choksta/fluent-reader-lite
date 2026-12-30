package me.hyliu.fluent_reader_lite

import android.Manifest
import android.content.Intent
import android.content.pm.PackageManager
import android.provider.Settings
import android.graphics.Color
import android.os.Build
import android.os.Bundle
import androidx.core.view.WindowCompat
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

class MainActivity : FlutterActivity() {
    // Native file picker for OPML: no file_picker plugin (its AGP/AAR conflicts
    // broke this project before), just the platform document picker.
    private var pendingOpmlResult: MethodChannel.Result? = null
    private var pendingArticleResult: MethodChannel.Result? = null

    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        super.onActivityResult(requestCode, resultCode, data)
        if (requestCode == 2003) {
            val pending = pendingArticleResult ?: return
            pendingArticleResult = null
            pending.success(if (resultCode == RESULT_OK) data?.getStringExtra("result") else null)
            return
        }
        if (requestCode != 2002) return
        val result = pendingOpmlResult ?: return
        pendingOpmlResult = null
        val uri = if (resultCode == RESULT_OK) data?.data else null
        if (uri == null) {
            result.success(null)
            return
        }
        try {
            val maxChars = 2 * 1024 * 1024
            val text = StringBuilder()
            contentResolver.openInputStream(uri)?.bufferedReader()?.use { reader ->
                val buf = CharArray(16 * 1024)
                while (text.length < maxChars) {
                    val n = reader.read(buf, 0, minOf(buf.size, maxChars - text.length))
                    if (n <= 0) break
                    text.append(buf, 0, n)
                }
            }
            result.success(text.toString())
        } catch (e: Exception) {
            result.error("opml_read_failed", e.message, null)
        }
    }

    // FlutterActivity extends FragmentActivity, not ComponentActivity, so the
    // androidx.activity enableEdgeToEdge() extension does not apply here. This
    // is the equivalent official edge-to-edge setup for a FragmentActivity.
    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        applyEdgeToEdge()
        BgCheck.ensureScheduled(applicationContext)
        maybeAskNotificationPermission(false)
    }

    // The Flutter engine re-applies system-bar appearance from Dart after the
    // first frame, which can undo the contrast flag. Re-assert on every resume.
    override fun onResume() {
        super.onResume()
        applyEdgeToEdge()
        BgCheck.ensureScheduled(applicationContext)
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            "frlite/bgcheck",
        ).setMethodCallHandler { call, result ->
            when (call.method) {
                "setEnabled" -> {
                    val enabled = call.arguments as? Boolean ?: true
                    if (enabled) {
                        BgCheck.schedule(applicationContext, true)
                        maybeAskNotificationPermission(true)
                    } else {
                        BgCheck.cancel(applicationContext)
                    }
                    result.success(null)
                }
                "permissionGranted" -> {
                    val granted = Build.VERSION.SDK_INT < 33 ||
                        checkSelfPermission(Manifest.permission.POST_NOTIFICATIONS) ==
                        PackageManager.PERMISSION_GRANTED
                    result.success(granted)
                }
                "openNotificationSettings" -> {
                    if (Build.VERSION.SDK_INT >= 33) {
                        startActivity(
                            Intent(Settings.ACTION_APP_NOTIFICATION_SETTINGS)
                                .putExtra(Settings.EXTRA_APP_PACKAGE, packageName)
                        )
                    }
                    result.success(null)
                }
                "openNativeArticle" -> {
                    val args = call.arguments as? String
                    if (args == null) {
                        result.error("bad_args", "article args required", null)
                    } else if (pendingArticleResult != null) {
                        result.error("busy", "article already open", null)
                    } else {
                        pendingArticleResult = result
                        NativeArticleBridge.argsJson = args
                        startActivityForResult(
                            Intent(this, NativeArticleActivity::class.java), 2003
                        )
                    }
                }
                "pickOpmlText" -> {
                    if (pendingOpmlResult != null) {
                        result.error("already_pending", "OPML picker already open", null)
                    } else {
                        pendingOpmlResult = result
                        val intent = Intent(Intent.ACTION_OPEN_DOCUMENT)
                            .addCategory(Intent.CATEGORY_OPENABLE)
                            .setType("*/*")
                        startActivityForResult(intent, 2002)
                    }
                }
                else -> result.notImplemented()
            }
        }
    }

    private fun maybeAskNotificationPermission(force: Boolean) {
        if (Build.VERSION.SDK_INT < 33) return
        if (!BgCheck.isEnabled(this)) return
        val sp = getSharedPreferences("frlite_bg", MODE_PRIVATE)
        if (!force && sp.getBoolean("perm_asked", false)) return
        if (checkSelfPermission(Manifest.permission.POST_NOTIFICATIONS) ==
            PackageManager.PERMISSION_GRANTED
        ) return
        sp.edit().putBoolean("perm_asked", true).apply()
        requestPermissions(arrayOf(Manifest.permission.POST_NOTIFICATIONS), 1001)
    }

    private fun applyEdgeToEdge() {
        WindowCompat.setDecorFitsSystemWindows(window, false)

        @Suppress("DEPRECATION")
        run {
            window.statusBarColor = Color.TRANSPARENT
            window.navigationBarColor = Color.TRANSPARENT
        }

        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
            window.isNavigationBarContrastEnforced = false
            window.isStatusBarContrastEnforced = false
        }
    }
}
