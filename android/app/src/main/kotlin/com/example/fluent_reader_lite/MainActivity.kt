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
