package app.salati.wear.ui

import androidx.compose.runtime.Composable
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.platform.LocalContext
import androidx.wear.compose.material.Colors
import androidx.wear.compose.material.MaterialTheme
import androidx.wear.compose.navigation.SwipeDismissableNavHost
import androidx.wear.compose.navigation.composable
import androidx.wear.compose.navigation.rememberSwipeDismissableNavController
import app.salati.wear.data.WearSettings

internal val Accent = Color(0xFFE3B65C) // gold, the phone app's accent
internal val Dimmed = Color(0xFF8E9299)

private val SalatiColors = Colors(
    primary = Accent,
    primaryVariant = Color(0xFFB8893A),
    secondary = Color(0xFF6FB3D2),
    onPrimary = Color.Black,
    onSecondary = Color.Black,
)

private object Routes {
    const val TODAY = "today"
    const val SETTINGS = "settings"
    const val METHOD = "method"
}

@Composable
fun SalatiWearApp() {
    val context = LocalContext.current
    val settings = remember { WearSettings(context) }
    // Bumped on every settings change (also from LocationUpdater), so screens re-read them.
    var version by remember { mutableIntStateOf(0) }
    DisposableEffect(settings) {
        val stop = settings.observe { version++ }
        onDispose { stop() }
    }

    val navController = rememberSwipeDismissableNavController()
    MaterialTheme(colors = SalatiColors) {
        SwipeDismissableNavHost(navController = navController, startDestination = Routes.TODAY) {
            composable(Routes.TODAY) {
                TodayScreen(settings, version, onOpenSettings = { navController.navigate(Routes.SETTINGS) })
            }
            composable(Routes.SETTINGS) {
                SettingsScreen(settings, version, onPickMethod = { navController.navigate(Routes.METHOD) })
            }
            composable(Routes.METHOD) {
                MethodScreen(settings, version, onPicked = { navController.popBackStack() })
            }
        }
    }
}
