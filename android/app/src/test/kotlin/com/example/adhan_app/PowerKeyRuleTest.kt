package com.example.adhan_app

import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

class PowerKeyRuleTest {
    @Test
    fun lockScreenTimeoutAfterNotificationWakeKeepsPlaying() {
        // Screen off at the alarm; the notification lit it; it timed out ~8 s later
        assertFalse(PowerKeyRule.shouldStop(screenOnAtAlarm = false, userUnlocked = false, msSinceScreenOn = 8_000))
    }

    @Test
    fun quickPowerPressOnALitScreenStops() {
        assertTrue(PowerKeyRule.shouldStop(screenOnAtAlarm = false, userUnlocked = false, msSinceScreenOn = 1_500))
    }

    @Test
    fun unlockedThenScreenOffStops() {
        assertTrue(PowerKeyRule.shouldStop(screenOnAtAlarm = false, userUnlocked = true, msSinceScreenOn = 30_000))
    }

    @Test
    fun phoneInUseAtTheAlarmPowerPressStops() {
        assertTrue(PowerKeyRule.shouldStop(screenOnAtAlarm = true, userUnlocked = false, msSinceScreenOn = 20_000))
    }

    @Test
    fun screenNeverLitSinceTheAlarmStops() {
        assertTrue(PowerKeyRule.shouldStop(screenOnAtAlarm = false, userUnlocked = false, msSinceScreenOn = null))
    }

    @Test
    fun autoUnlockRightAsTheScreenLightsIsNotDeliberate() {
        // No screen lock / face unlock: USER_PRESENT ~200 ms after SCREEN_ON
        assertFalse(PowerKeyRule.isDeliberateUnlock(screenOnAt = 10_000, presentAt = 10_200))
        // A real unlock takes the user a moment
        assertTrue(PowerKeyRule.isDeliberateUnlock(screenOnAt = 10_000, presentAt = 13_000))
        assertFalse(PowerKeyRule.isDeliberateUnlock(screenOnAt = 10_000, presentAt = 0))
    }
}
