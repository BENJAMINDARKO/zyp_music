package com.benjamindarko.monochrome

import androidx.media3.common.C
import androidx.media3.common.audio.AudioProcessor.AudioFormat
import com.ryanheise.just_audio.AdvancedEqualizerProcessor
import com.ryanheise.just_audio.EqualizerDesign
import org.junit.Assert.assertArrayEquals
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test
import java.nio.ByteBuffer
import java.nio.ByteOrder
import kotlin.math.PI
import kotlin.math.abs
import kotlin.math.log10
import kotlin.math.sin
import kotlin.math.sqrt

class EqualizerProcessorTest {
    private fun tone(hz: Double, rate: Int, level: Double, seconds: Double = 1.0) =
        ShortArray((rate * seconds).toInt()) { (level * sin(2 * PI * hz * it / rate)).toInt().toShort() }

    /** Runs a mono [song] through a fresh equaliser. */
    private fun run(
        song: ShortArray, rate: Int = 44100, gains: FloatArray = FloatArray(16), preamp: Float = 0f,
        bass: Float = 0f, width: Float = 0f, limiter: Boolean = true, enabled: Boolean = true, channels: Int = 1,
    ): ShortArray {
        val p = AdvancedEqualizerProcessor()
        p.configure(AudioFormat(rate, channels, C.ENCODING_PCM_16BIT))
        p.updateConfig(enabled, gains, preamp, bass, width, limiter)
        p.flush()
        val out = ArrayList<Short>()
        for (from in song.indices step 2048) {
            val part = song.copyOfRange(from, minOf(from + 2048, song.size))
            val b = ByteBuffer.allocateDirect(part.size * 2).order(ByteOrder.nativeOrder())
            part.forEach { b.putShort(it) }
            b.flip()
            p.queueInput(b)
            val o = p.output
            while (o.hasRemaining()) out.add(o.short)
        }
        p.reset()
        return out.toShortArray()
    }

    private fun db(out: ShortArray, into: ShortArray): Double {
        fun rms(s: ShortArray) = sqrt(s.drop(s.size / 2).sumOf { it.toDouble() * it } / (s.size - s.size / 2))
        return 20 * log10(rms(out) / rms(into))
    }

    @Test fun flatChangesNothing() {
        val song = tone(440.0, 44100, 20000.0)
        assertArrayEquals(song, run(song))
        assertArrayEquals(song, run(song, gains = FloatArray(16) { 6f }, bass = 100f, enabled = false))
    }

    @Test fun everyBandPlaysAsLoudAsItsSlider() {
        val curves = listOf(
            FloatArray(16) { 6f }, FloatArray(16) { -6f },
            floatArrayOf(5f, 5f, 4f, 4f, 3f, 1f, 0f, -1f, -1f, 0f, 0f, 0f, 0f, 1f, 1f, 1f),
            floatArrayOf(-10f, -8f, -6f, -4f, -2f, -1f, 0f, 0f, 1f, 1f, 2f, 3f, 3f, 3f, 0f, -4f),
        )
        for (rate in listOf(44100, 48000)) for (curve in curves) for (i in 0 until 16) {
            val song = tone(EqualizerDesign.FREQS[i], rate, 4000.0)
            assertEquals("${EqualizerDesign.FREQS[i]} Hz at $rate", curve[i].toDouble(), db(run(song, rate, curve), song), 0.5)
        }
    }

    @Test fun bassBoostLiftsTheLowEndOnly() {
        val low = tone(40.0, 44100, 4000.0); val high = tone(2000.0, 44100, 4000.0)
        assertEquals(9.0, db(run(low, bass = 100f), low), 1.0)
        assertEquals(0.0, db(run(high, bass = 100f), high), 0.2)
    }

    @Test fun theLimiterKeepsTheShapeInsteadOfClipping() {
        val song = tone(100.0, 44100, 30000.0)
        val out = run(song, preamp = 12f)
        assertTrue(out.maxOf { abs(it.toInt()) } <= 32600)
        val clipped = run(song, preamp = 12f, limiter = false)
        fun stuck(s: ShortArray) = s.toList().zipWithNext().count { (a, b) -> a == b && abs(a.toInt()) > 32000 }
        assertTrue("clipping holds at full scale", stuck(clipped) > 10 * (stuck(out) + 1))
    }

    @Test fun songsWithALowSampleRateStayStable() {
        for (rate in listOf(16000, 22050, 24000, 32000)) {
            val song = tone(300.0, rate, 4000.0)
            assertEquals(0.0, db(run(song, rate, FloatArray(16).also { it[15] = 12f; it[14] = 12f }), song), 1.5)
        }
    }

    @Test fun widthMovesOnlyTheDifferenceBetweenSides() {
        val mono = ShortArray(8000) { (5000 * sin(it / 2 / 10.0)).toInt().toShort() }
        assertArrayEquals(mono, run(mono, width = 100f, channels = 2))
        val wide = ShortArray(8000) { (if (it % 2 == 0) 5000 else -5000).toShort() }
        assertEquals(11000, run(wide, width = 100f, channels = 2).last().let { abs(it.toInt()) })
    }
}
