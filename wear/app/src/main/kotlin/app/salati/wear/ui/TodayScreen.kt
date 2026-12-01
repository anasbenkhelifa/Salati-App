package app.salati.wear.ui

import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.produceState
import androidx.compose.runtime.remember
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.wear.compose.foundation.lazy.ScalingLazyColumn
import androidx.wear.compose.foundation.lazy.items
import androidx.wear.compose.foundation.lazy.rememberScalingLazyListState
import androidx.wear.compose.material.Chip
import androidx.wear.compose.material.ChipDefaults
import androidx.wear.compose.material.MaterialTheme
import androidx.wear.compose.material.PositionIndicator
import androidx.wear.compose.material.Scaffold
import androidx.wear.compose.material.Text
import androidx.wear.compose.material.TimeText
import app.salati.wear.R
import app.salati.wear.calc.Prayer
import app.salati.wear.calc.PrayerTimeline
import app.salati.wear.data.Formats
import app.salati.wear.data.IcuHijriMonthProvider
import app.salati.wear.data.WearSettings
import kotlinx.coroutines.delay
import java.time.Duration
import java.time.Instant
import java.time.ZoneId

/** Today's five prayers, the next one highlighted, with a live countdown. */
@Composable
fun TodayScreen(settings: WearSettings, version: Int, onOpenSettings: () -> Unit) {
    val context = LocalContext.current
    val now by produceState(Instant.now()) {
        while (true) {
            delay(1000L - System.currentTimeMillis() % 1000L)
            value = Instant.now()
        }
    }
    val zone = ZoneId.systemDefault()
    val today = now.atZone(zone).toLocalDate()
    val config = remember(version) { settings.config() }
    val timeline = remember(config, today, zone) {
        config?.let { PrayerTimeline.build(it, today, zone, IcuHijriMonthProvider, daysAhead = 1) }
    }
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
            val next = timeline?.next(now)
            val day = timeline?.day(today)
            if (timeline == null || next == null || day == null) {
                item {
                    Text(
                        text = stringResource(R.string.no_location_title),
                        textAlign = TextAlign.Center,
                        modifier = Modifier.padding(horizontal = 8.dp),
                    )
                }
                item {
                    Chip(
                        label = { Text(stringResource(R.string.set_location)) },
                        onClick = onOpenSettings,
                        colors = ChipDefaults.primaryChipColors(),
                    )
                }
                return@ScalingLazyColumn
            }

            item {
                Column(horizontalAlignment = Alignment.CenterHorizontally) {
                    Text(
                        text = Formats.prayerName(context, next.prayer),
                        color = Accent,
                        fontWeight = FontWeight.Bold,
                        fontSize = 20.sp,
                    )
                    Text(
                        text = stringResource(R.string.in_time, Formats.countdown(Duration.between(now, next.time))),
                        style = MaterialTheme.typography.body1,
                    )
                }
            }
            items(Prayer.FIVE) { prayer ->
                val time = day[prayer]
                PrayerRow(
                    name = Formats.prayerName(context, prayer),
                    time = Formats.time(context, time, zone),
                    highlighted = time == next.time,
                    passed = !time.isAfter(now),
                )
            }
            item {
                Chip(
                    label = { Text(stringResource(R.string.settings)) },
                    onClick = onOpenSettings,
                    colors = ChipDefaults.secondaryChipColors(),
                    modifier = Modifier.padding(top = 4.dp),
                )
            }
        }
    }
}

@Composable
private fun PrayerRow(name: String, time: String, highlighted: Boolean, passed: Boolean) {
    val color = when {
        highlighted -> Color.Black
        passed -> Dimmed
        else -> MaterialTheme.colors.onSurface
    }
    Row(
        modifier = Modifier
            .fillMaxWidth()
            .background(
                color = if (highlighted) Accent else MaterialTheme.colors.surface,
                shape = RoundedCornerShape(50),
            )
            .padding(horizontal = 14.dp, vertical = 6.dp),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        val weight = if (highlighted) FontWeight.Bold else FontWeight.Normal
        Text(text = name, color = color, fontWeight = weight, modifier = Modifier.weight(1f))
        Text(text = time, color = color, fontWeight = weight)
    }
}
