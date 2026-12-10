package me.hyliu.fluent_reader_lite

import android.graphics.Color
import android.os.Build
import android.os.Bundle
import androidx.core.view.WindowCompat
import io.flutter.embedding.android.FlutterActivity

class MainActivity : FlutterActivity() {
    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)

        // Edge-to-edge, per Google's system-bar guidance: content draws behind
        // both bars and the gesture handle stays transparent. Android 15+
        // enforces this anyway, but doing it here also covers the window before
        // Flutter's first frame and older devices where SystemChrome can race.
        WindowCompat.setDecorFitsSystemWindows(window, false)

        @Suppress("DEPRECATION")
        run {
            window.statusBarColor = Color.TRANSPARENT
            window.navigationBarColor = Color.TRANSPARENT
        }

        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
            // Android 10+ paints a translucent scrim over the gesture bar to
            // guarantee contrast. That scrim is the "white/black pill" that
            // makes the bar look un-immersive, so turn it off.
            window.isNavigationBarContrastEnforced = false
            window.isStatusBarContrastEnforced = false
        }
    }
}
