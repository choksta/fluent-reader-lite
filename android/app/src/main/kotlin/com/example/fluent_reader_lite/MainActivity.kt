package me.hyliu.fluent_reader_lite

import android.graphics.Color
import android.os.Build
import android.os.Bundle
import androidx.core.view.WindowCompat
import io.flutter.embedding.android.FlutterActivity

class MainActivity : FlutterActivity() {
    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        applyEdgeToEdge()
    }

    // The Flutter engine re-applies system-bar appearance from Dart after the
    // first frame, which can undo the contrast flag. Re-assert on every resume.
    override fun onResume() {
        super.onResume()
        applyEdgeToEdge()
    }

    private fun applyEdgeToEdge() {
        // Per Google's system-bar guidance: content draws behind both bars and
        // the gesture handle stays transparent. Android 15+ enforces this, but
        // doing it explicitly also covers the first frame and older devices.
        WindowCompat.setDecorFitsSystemWindows(window, false)

        @Suppress("DEPRECATION")
        run {
            window.statusBarColor = Color.TRANSPARENT
            window.navigationBarColor = Color.TRANSPARENT
        }

        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
            // Android 10+ paints a translucent scrim over the navigation bar to
            // guarantee contrast; that scrim is what makes the gesture bar look
            // like a solid strip over the content.
            window.isNavigationBarContrastEnforced = false
            window.isStatusBarContrastEnforced = false
        }
    }
}
