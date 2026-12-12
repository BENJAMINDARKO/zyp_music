package com.benjamindarko.monochrome

import kotlin.math.PI
import kotlin.math.cos
import kotlin.math.floor
import kotlin.math.hypot
import kotlin.math.sin

/**
 * Finds where the beats fall in a stretch of audio whose tempo is already
 * roughly known.
 */
object BeatGrid {
    /**
     * [beatFrame] is the first beat and [barFrame] the first bar line, in
     * (fractional) frames. [confidence] is how much stronger the onsets on
     * the grid are than the average: about 1 is no beat at all.
     */
    data class Fit(
        val periodFrames: Double,
        val beatFrame: Double,
        val barFrame: Double,
        val confidence: Double,
    )

    private const val SEARCH = 0.03 // either side of the hint
    private const val STEP = 0.0004
    private const val PHASES = 96

    /** [onset] is the onset strength per frame, [low] the same for bass only. */
    fun fit(onset: DoubleArray, low: DoubleArray, hintPeriod: Double): Fit? {
        val n = onset.size
        if (hintPeriod < 4 || n < hintPeriod * 8) return null
        val w = DoubleArray(n) { onset[it] + low[it] }
        val mean = w.average()
        if (mean <= 0) return null

        // Tempo: the period whose beat and subdivisions carry the most onset energy.
        var period = hintPeriod
        var best = -1.0
        var d = -SEARCH
        while (d <= SEARCH) {
            val p = hintPeriod * (1 + d)
            val s = wave(w, p) + 0.7 * wave(w, p / 2) + 0.4 * wave(w, p / 4)
            if (s > best) { best = s; period = p }
            d += STEP
        }

        // Phase: slide a comb of beats across the onsets.
        fun comb(v: DoubleArray, start: Double, step: Double): Double {
            var acc = 0.0
            var count = 0
            var t = start
            while (t < n - 2) {
                val i = floor(t).toInt()
                val f = t - i
                acc += v[i] * (1 - f) + v[i + 1] * f
                count++
                t += step
            }
            return if (count == 0) 0.0 else acc / count
        }
        var beat = 0.0
        var strength = -1.0
        for (k in 0 until PHASES) {
            val start = period * k / PHASES
            val s = comb(w, start, period)
            if (s > strength) { strength = s; beat = start }
        }

        // Bar line: the beat of the four with the heaviest bass onsets.
        var bar = beat
        var heaviest = -1.0
        for (k in 0 until 4) {
            val s = comb(low, beat + k * period, 4 * period)
            if (s > heaviest) { heaviest = s; bar = beat + k * period }
        }
        return Fit(period, beat, bar, strength / mean)
    }

    private fun wave(v: DoubleArray, period: Double): Double {
        // Rotate a unit vector; cheaper than sin and cos per frame.
        val c = cos(2 * PI / period)
        val s = sin(2 * PI / period)
        var x = 1.0; var y = 0.0; var re = 0.0; var im = 0.0
        for (a in v) {
            re += a * x; im += a * y
            val nx = x * c - y * s
            y = x * s + y * c
            x = nx
        }
        return hypot(re, im)
    }
}
