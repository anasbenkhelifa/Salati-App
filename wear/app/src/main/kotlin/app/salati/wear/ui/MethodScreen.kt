package app.salati.wear.ui

import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.runtime.Composable
import androidx.compose.runtime.remember
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.unit.dp
import androidx.wear.compose.foundation.lazy.ScalingLazyColumn
import androidx.wear.compose.foundation.lazy.items
import androidx.wear.compose.foundation.lazy.rememberScalingLazyListState
import androidx.wear.compose.material.ListHeader
import androidx.wear.compose.material.PositionIndicator
import androidx.wear.compose.material.RadioButton
import androidx.wear.compose.material.Scaffold
import androidx.wear.compose.material.Text
import androidx.wear.compose.material.TimeText
import androidx.wear.compose.material.ToggleChip
import app.salati.wear.R
import app.salati.wear.calc.CalculationMethodId
import app.salati.wear.data.Formats
import app.salati.wear.data.WearRefresh
import app.salati.wear.data.WearSettings

/**
 * Calculation method picker. The phone's "automatic by country" choice isn't
 * offered: the watch has no offline country lookup, so it defaults to MWL.
 */
@Composable
fun MethodScreen(settings: WearSettings, version: Int, onPicked: () -> Unit) {
    val context = LocalContext.current
    val current = remember(version) { settings.method }
    val listState = rememberScalingLazyListState(initialCenterItemIndex = current.ordinal + 1)

    Scaffold(
        timeText = { TimeText() },
        positionIndicator = { PositionIndicator(scalingLazyListState = listState) },
    ) {
        ScalingLazyColumn(
            modifier = Modifier.fillMaxSize(),
            state = listState,
            verticalArrangement = Arrangement.spacedBy(4.dp),
        ) {
            item { ListHeader { Text(stringResource(R.string.calculation_method)) } }
            items(CalculationMethodId.entries) { method ->
                ToggleChip(
                    checked = method == current,
                    onCheckedChange = {
                        settings.method = method
                        WearRefresh.all(context)
                        onPicked()
                    },
                    label = { Text(Formats.methodName(context, method), maxLines = 3) },
                    toggleControl = { RadioButton(selected = method == current) },
                    modifier = Modifier.fillMaxWidth(),
                )
            }
        }
    }
}
