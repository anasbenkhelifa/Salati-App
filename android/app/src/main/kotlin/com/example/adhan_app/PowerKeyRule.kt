package com.example.adhan_app

/**
 * Whether a SCREEN_OFF during the adhan means "the user pressed power to
 * silence it" or just "the screen timed out".
 *
 * Android can't tell the two apart. Many phones light the screen when the
 * adhan's notification appears (wake on notification), then let it time out
 * on the lock screen after ~5–10 s: treating that timeout as a power press
 * silenced adhans after a few seconds, seemingly at random (it depended on
 * whether the screen woke just before or just after playback began).
 */
object PowerKeyRule {
    /** A deliberate press to silence a self-woken screen comes quickly. */
    const val QUICK_PRESS_MS = 4_000L

    /** An unlock this soon after the screen lit is automatic (no lock / face). */
    const val AUTO_UNLOCK_MS = 1_000L

    /** USER_PRESENT at [presentAt] after the screen lit at [screenOnAt] (elapsedRealtime). */
    fun isDeliberateUnlock(screenOnAt: Long, presentAt: Long): Boolean =
        presentAt > 0 && (screenOnAt <= 0 || presentAt - screenOnAt >= AUTO_UNLOCK_MS)

    /**
     * @param screenOnAtAlarm the screen was already on when the alarm fired
     *        (someone is using the phone)
     * @param userUnlocked the user unlocked (USER_PRESENT) since the screen
     *        last turned on
     * @param msSinceScreenOn time since the screen last turned on during the
     *        adhan, or null if it hasn't turned on since the alarm
     */
    fun shouldStop(screenOnAtAlarm: Boolean, userUnlocked: Boolean, msSinceScreenOn: Long?): Boolean {
        if (userUnlocked) return true          // unlocked, then turned it off
        if (screenOnAtAlarm) return true       // phone in use: power press
        if (msSinceScreenOn == null) return true
        // The screen came on by itself (or the user glanced at it): only a
        // quick press counts; a later SCREEN_OFF is the lock-screen timeout.
        // Volume keys and the Stop action still silence it at any time.
        return msSinceScreenOn < QUICK_PRESS_MS
    }
}
