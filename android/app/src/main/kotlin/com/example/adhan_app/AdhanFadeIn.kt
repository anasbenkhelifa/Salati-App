package com.example.adhan_app

import kotlin.math.pow

/**
 * "Gentle start" (`flutter.adhan_fade_in`): the adhan player's own gain
 * rises from [START_GAIN] to full over [DURATION_MS] after playback starts.
 *
 * This is MediaPlayer.setVolume (the player's gain), not the stream volume,
 * so it composes with the max-volume override (which raises STREAM_ALARM)
 * and never trips the volume-key stop detection (which watches stream
 * volumes). Pure logic, unit-tested on the JVM.
 */
object AdhanFadeIn {
    const val PREF_KEY = "flutter.adhan_fade_in"
    const val START_GAIN = 0.1f
    const val DURATION_MS = 8_000L
    /** Ramp update interval (80 steps over 8 s: inaudible stepping). */
    const val STEP_MS = 100L

    /**
     * Player gain [elapsedMs] after playback started. The ramp is linear in
     * decibels (START_GAIN = -20 dB up to 0 dB), which the ear hears as an
     * even rise; a linear-amplitude ramp would jump early and crawl at the
     * end. Before the start it is [startGain]; at or past [durationMs] it is
     * exactly 1 (never left slightly quiet). A non-positive duration means
     * no fade.
     */
    fun gainAt(
        elapsedMs: Long,
        durationMs: Long = DURATION_MS,
        startGain: Float = START_GAIN,
    ): Float {
        if (durationMs <= 0L || elapsedMs >= durationMs) return 1f
        val start = startGain.coerceIn(0.001f, 1f)
        if (elapsedMs <= 0L) return start
        val progress = elapsedMs.toDouble() / durationMs.toDouble()
        // start * (1/start)^progress
        val gain = start.toDouble() * (1.0 / start).pow(progress)
        return gain.toFloat().coerceIn(start, 1f)
    }

    /** Whether the ramp still has steps to run at [elapsedMs]. */
    fun isRunning(elapsedMs: Long, durationMs: Long = DURATION_MS): Boolean =
        durationMs > 0L && elapsedMs < durationMs
}
