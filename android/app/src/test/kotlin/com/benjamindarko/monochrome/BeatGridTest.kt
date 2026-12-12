package com.benjamindarko.monochrome

import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test
import kotlin.math.abs
import kotlin.random.Random

class BeatGridTest {
    private val frameRate = 44100.0 / 256

    /** Kick on every beat, heavier on the one, hats between, over noise. */
    private fun song(bpm: Double, firstBarSec: Double, seconds: Int = 40): Pair<DoubleArray, DoubleArray> {
        val r = Random(7)
        val n = (seconds * frameRate).toInt()
        val onset = DoubleArray(n) { r.nextDouble() * 0.3 }
        val low = DoubleArray(n) { r.nextDouble() * 0.1 }
        val beat = 60.0 / bpm
        var k = 0
        while (true) {
            val f = ((firstBarSec + k * beat) * frameRate).toInt()
            val hat = ((firstBarSec + (k + 0.5) * beat) * frameRate).toInt()
            if (hat >= n) break
            onset[f] += 3.0
            low[f] += if (k % 4 == 0) 3.0 else 1.5
            onset[hat] += 1.5
            k++
        }
        return onset to low
    }

    @Test
    fun findsTempoBeatAndBarFromARoundedHint() {
        for ((bpm, start) in listOf(97.63 to 0.31, 112.4 to 1.2, 127.5 to 0.05)) {
            val (onset, low) = song(bpm, start)
            val fit = BeatGrid.fit(onset, low, 60 * frameRate / Math.round(bpm))!!
            assertEquals(bpm, 60 * frameRate / fit.periodFrames, 0.1)
            val bar = 4 * fit.periodFrames
            var off = (fit.barFrame - start * frameRate) % bar
            if (off > bar / 2) off -= bar
            if (off < -bar / 2) off += bar
            assertTrue("bar off by ${off / frameRate * 1000} ms", abs(off / frameRate) < 0.015)
            assertTrue("confidence ${fit.confidence}", fit.confidence > 3)
        }
    }

    @Test
    fun noiseHasLowConfidence() {
        val r = Random(3)
        val n = (40 * frameRate).toInt()
        val fit = BeatGrid.fit(DoubleArray(n) { r.nextDouble() }, DoubleArray(n) { r.nextDouble() }, 90.0)!!
        assertTrue("confidence ${fit.confidence}", fit.confidence < 1.6)
    }

    @Test
    fun tooLittleAudioGivesNothing() {
        assertEquals(null, BeatGrid.fit(DoubleArray(100), DoubleArray(100), 90.0))
    }
}
