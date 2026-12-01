package app.salati.wear.ui

import android.Manifest
import android.app.AlarmManager
import android.content.ActivityNotFoundException
import android.content.Intent
import android.net.Uri
import android.os.Build
import android.provider.Settings
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.dp
import androidx.wear.compose.foundation.lazy.ScalingLazyColumn
import androidx.wear.compose.foundation.lazy.rememberScalingLazyListState
import androidx.wear.compose.material.Chip
import androidx.wear.compose.material.ChipDefaults
import androidx.wear.compose.material.ListHeader
import androidx.wear.compose.material.MaterialTheme
import androidx.wear.compose.material.PositionIndicator
import androidx.wear.compose.material.Scaffold
import androidx.wear.compose.material.Switch
import androidx.wear.compose.material.Text
import androidx.wear.compose.material.TimeText
import androidx.wear.compose.material.ToggleChip
import app.salati.wear.R
import app.salati.wear.alerts.PrayerAlerts
import app.salati.wear.calc.Madhab
import app.salati.wear.data.Formats
import app.salati.wear.data.LocationUpdater
import app.salati.wear.data.WearRefresh
import app.salati.wear.data.WearSettings

@Composable
fun SettingsScreen(settings: WearSettings, version: Int, onPickMethod: () -> Unit) {
    val context = LocalContext.current
    val location = remember(version) { settings.location }
    val method = remember(version) { settings.method }
    val madhab = remember(version) { settings.madhab }
    val alertsEnabled = remember(version) { settings.alertsEnabled }
    var locationStatus by remember { mutableStateOf<String?>(null) }
    var alertStatus by remember { mutableStateOf<String?>(null) }

    fun updateLocation() {
        locationStatus = context.getString(R.string.location_updating)
        LocationUpdater.refresh(context) { result ->
            locationStatus = when (result) {
                LocationUpdater.Result.UPDATED -> null
                LocationUpdater.Result.NO_FIX -> context.getString(R.string.location_no_fix)
                LocationUpdater.Result.NO_PERMISSION -> context.getString(R.string.location_permission_denied)
            }
        }
    }

    val locationPermission = rememberLauncherForActivityResult(ActivityResultContracts.RequestPermission()) { granted ->
        if (granted) updateLocation() else locationStatus = context.getString(R.string.location_permission_denied)
    }

    fun setAlerts(enabled: Boolean) {
        alertStatus = null
        settings.alertsEnabled = enabled
        PrayerAlerts.schedule(context)
    }

    val notificationPermission = rememberLauncherForActivityResult(ActivityResultContracts.RequestPermission()) { granted ->
        if (granted) setAlerts(true) else alertStatus = context.getString(R.string.notifications_denied)
    }

    val alarmManager = remember { context.getSystemService(AlarmManager::class.java) }
    val listState = rememberScalingLazyListState()

    Scaffold(
        timeText = { TimeText() },
        positionIndicator = { PositionIndicator(scalingLazyListState = listState) },
    ) {
        ScalingLazyColumn(
            modifier = Modifier.fillMaxSize(),
            state = listState,
            verticalArrangement = Arrangement.spacedBy(4.dp),
        ) {
            item { ListHeader { Text(stringResource(R.string.settings)) } }

            // Location
            item {
                Chip(
                    label = { Text(stringResource(R.string.location)) },
                    secondaryLabel = {
                        Text(
                            locationStatus
                                ?: location?.let { Formats.coordinates(it.latitude, it.longitude) }
                                ?: stringResource(R.string.location_not_set),
                            maxLines = 2,
                        )
                    },
                    onClick = {
                        if (LocationUpdater.hasPermission(context)) {
                            updateLocation()
                        } else {
                            locationPermission.launch(Manifest.permission.ACCESS_COARSE_LOCATION)
                        }
                    },
                    colors = if (location == null) ChipDefaults.primaryChipColors() else ChipDefaults.secondaryChipColors(),
                    modifier = Modifier.fillMaxWidth(),
                )
            }
            item { Note(stringResource(R.string.location_note)) }

            // Calculation method
            item {
                Chip(
                    label = { Text(stringResource(R.string.calculation_method)) },
                    secondaryLabel = { Text(Formats.methodName(context, method), maxLines = 2) },
                    onClick = onPickMethod,
                    colors = ChipDefaults.secondaryChipColors(),
                    modifier = Modifier.fillMaxWidth(),
                )
            }

            // Asr school
            item {
                val hanafi = madhab == Madhab.HANAFI
                ToggleChip(
                    checked = hanafi,
                    onCheckedChange = { checked ->
                        settings.madhab = if (checked) Madhab.HANAFI else Madhab.SHAFI
                        WearRefresh.all(context)
                    },
                    label = { Text(stringResource(R.string.asr_school)) },
                    secondaryLabel = { Text(Formats.madhabName(context, madhab), maxLines = 2) },
                    toggleControl = { Switch(checked = hanafi) },
                    modifier = Modifier.fillMaxWidth(),
                )
            }

            // Optional alerts
            item {
                ToggleChip(
                    checked = alertsEnabled,
                    onCheckedChange = { checked ->
                        when {
                            !checked -> setAlerts(false)
                            Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU &&
                                !PrayerAlerts.canPostNotifications(context) ->
                                notificationPermission.launch(Manifest.permission.POST_NOTIFICATIONS)
                            else -> setAlerts(true)
                        }
                    },
                    label = { Text(stringResource(R.string.prayer_alerts)) },
                    secondaryLabel = {
                        Text(alertStatus ?: stringResource(R.string.prayer_alerts_hint), maxLines = 3)
                    },
                    toggleControl = { Switch(checked = alertsEnabled) },
                    modifier = Modifier.fillMaxWidth(),
                )
            }
            if (alertsEnabled && alarmManager != null && !PrayerAlerts.canScheduleExact(alarmManager)) {
                item {
                    Chip(
                        label = { Text(stringResource(R.string.allow_exact_alarms), maxLines = 2) },
                        onClick = {
                            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
                                try {
                                    context.startActivity(
                                        Intent(
                                            Settings.ACTION_REQUEST_SCHEDULE_EXACT_ALARM,
                                            Uri.parse("package:${context.packageName}"),
                                        ),
                                    )
                                } catch (e: ActivityNotFoundException) {
                                    // Not offered on this watch: alerts stay inexact.
                                }
                            }
                        },
                        colors = ChipDefaults.secondaryChipColors(),
                        modifier = Modifier.fillMaxWidth(),
                    )
                }
            }
            item { Note(stringResource(R.string.time_format_note)) }
        }
    }
}

@Composable
internal fun Note(text: String) {
    Text(
        text = text,
        style = MaterialTheme.typography.caption3,
        color = Dimmed,
        textAlign = TextAlign.Center,
        modifier = Modifier.padding(horizontal = 12.dp, vertical = 2.dp),
    )
}
