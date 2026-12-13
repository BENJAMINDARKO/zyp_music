package com.benjamindarko.monochrome

import androidx.media3.common.C
import androidx.media3.common.audio.AudioProcessor.AudioFormat
import com.ryanheise.just_audio.DjTransitionProcessor
import com.ryanheise.just_audio.DjTransitionProcessor.Echo
import com.ryanheise.just_audio.DjTransitionProcessor.Move
import com.ryanheise.just_audio.DjTransitionProcessor.Scratch
import com.ryanheise.just_audio.DjTransitionProcessor.Spin
import com.ryanheise.just_audio.DjTransitionProcessor.Wash
import org.junit.Assert.assertArrayEquals
import org.junit.Assert.assertTrue
import org.junit.Test
import java.nio.ByteBuffer
import java.nio.ByteOrder
import kotlin.math.PI
import kotlin.math.abs
import kotlin.math.log10
import kotlin.math.sin
import kotlin.math.sqrt

class DjTransitionProcessorTest {
    private val rate = 44100

    private fun processor() = DjTransitionProcessor().apply {
        bufferMs = 0.0
        configure(AudioFormat(rate, 2, C.ENCODING_PCM_16BIT))
        flush()
    }

    private fun tone(hz: Double, seconds: Double) = ShortArray((seconds * rate).toInt()) {
        (8000 * sin(2 * PI * hz * it / rate)).toInt().toShort()
    }

    /** Runs mono samples through both channels in small chunks; returns the left. */
    private fun DjTransitionProcessor.run(samples: ShortArray): ShortArray {
        val out = ShortArray(samples.size)
        var i = 0
        while (i < samples.size) {
            val n = minOf(1000, samples.size - i)
            val b = ByteBuffer.allocateDirect(n * 4).order(ByteOrder.nativeOrder())
            for (k in 0 until n) { b.putShort(samples[i + k]); b.putShort(samples[i + k]) }
            b.flip()
            queueInput(b)
            val o = getOutput()
            for (k in 0 until n) { out[i + k] = o.short; o.short }
            i += n
        }
        return out
    }

    private fun db(x: ShortArray, from: Double, to: Double): Double {
        val a = (from * rate).toInt(); val b = (to * rate).toInt()
        var e = 0.0
        for (i in a until b) e += x[i].toDouble() * x[i]
        return 20 * log10(sqrt(e / (b - a)) + 1e-9)
    }

    private fun now(ms: Double = 0.0) = System.nanoTime() + (ms * 1e6).toLong()

    @Test
    fun atRestAudioIsUntouched() {
        val x = tone(440.0, 0.5)
        assertArrayEquals(x, processor().run(x))
    }

    @Test
    fun bassCutRemovesBassAndLeavesTheRest() {
        for ((hz, expected) in listOf(60.0 to -24.0, 3000.0 to 0.0)) {
            val p = processor()
            p.post(Move(now(), 50.0, bassDb = -26.0))
            val x = tone(hz, 1.0)
            val change = db(p.run(x), 0.5, 1.0) - db(x, 0.5, 1.0)
            assertTrue("$hz Hz changed by $change dB", abs(change - expected) < 3)
        }
    }

    @Test
    fun filterSweepsBothWays() {
        fun change(filter: Double, hz: Double): Double {
            val p = processor()
            p.post(Move(now(), 100.0, filter = filter))
            val x = tone(hz, 1.0)
            return db(p.run(x), 0.5, 1.0) - db(x, 0.5, 1.0)
        }
        assertTrue(change(0.8, 100.0) < -30)
        assertTrue(abs(change(0.8, 8000.0)) < 2)
        assertTrue(change(-0.8, 8000.0) < -30)
        assertTrue(abs(change(-0.8, 60.0)) < 2)
    }

    @Test
    fun movesWaitForTheirTimeAllowingForTheOutputBuffer() {
        val p = processor()
        p.bufferMs = 300.0
        p.clock = { 0L }
        p.post(Move(800_000_000L, 5.0, bassDb = -26.0)) // heard at 800 ms = frame at 500 ms
        val x = tone(60.0, 1.0)
        val y = p.run(x)
        assertTrue(abs(db(y, 0.3, 0.49) - db(x, 0.3, 0.49)) < 0.2)
        assertTrue(db(y, 0.6, 1.0) - db(x, 0.6, 1.0) < -20)
    }

    @Test
    fun echoOutSilencesTheSongAndRepeatsFade() {
        val p = processor()
        p.post(Move(now(), 0.0, echo = Echo(captureMs = 1000.0, delayMs = 300.0, feedback = 0.6)))
        val x = tone(1000.0, 4.0)
        val y = p.run(x)
        val song = db(x, 0.2, 0.9)
        val first = db(y, 1.05, 1.3) - song
        val later = db(y, 2.0, 2.3) - song
        val last = db(y, 3.6, 3.9) - song
        assertTrue("first repeat $first dB", first > -6)
        assertTrue("later $later", later < first - 8)
        assertTrue("last $last", last < -28)
    }

    @Test
    fun resetBringsTheSongBackExactly() {
        val p = processor()
        p.post(Move(now(), 0.0, bassDb = -26.0, filter = 0.7))
        p.post(Move(now(), 0.0, echo = Echo(100.0, 200.0, 0.6)))
        p.run(tone(440.0, 0.5))
        p.post(Move(now(), 40.0, reset = true))
        p.run(tone(440.0, 0.5))
        val x = tone(440.0, 0.5)
        assertArrayEquals(x, p.run(x))
    }

    @Test
    fun noClicksWhenABassSwapRuns() {
        val p = processor()
        p.post(Move(now(100.0), 500.0, bassDb = -26.0, filter = 0.5))
        val y = p.run(tone(80.0, 1.0))
        val biggest = (1 until y.size).maxOf { abs(y[it] - y[it - 1]) }
        assertTrue("jump of $biggest", biggest < 250) // an 80 Hz tone moves 91 a sample
    }

    /** Something like music: many tones at once, loud. */
    private fun chord(seconds: Double) = ShortArray((seconds * rate).toInt()) { i ->
        listOf(110.0, 330.0, 523.0, 880.0, 1760.0, 3520.0)
            .sumOf { 4000 * sin(2 * PI * it * i / rate) }.toInt().toShort()
    }

    @Test
    fun reverbWashCutsTheSongAndRingsOut() {
        val p = processor()
        p.post(Move(now(), 0.0, wash = Wash(captureMs = 1500.0)))
        val x = chord(5.0)
        val y = p.run(x)
        val song = db(x, 0.2, 0.9)
        val during = db(y, 1.0, 1.5) - song
        val ring = db(y, 1.55, 1.8) - song
        val last = db(y, 4.4, 4.6) - song
        println("wash: during $during ring $ring last $last")
        assertTrue("during $during", during > -9 && during < 3)
        assertTrue("ring $ring", ring > -14 && ring < 1)
        assertTrue("last $last", last < ring - 30)
        val clipped = y.count { abs(it.toInt()) >= 32767 }
        assertTrue("$clipped clipped", clipped == 0)
    }

    @Test
    fun backspinPlaysBackwardsThenStops() {
        val p = processor()
        p.clock = { 0L }
        p.post(Move(2_000_000_000L, 0.0, spin = Spin(900.0)))
        // A rising tone: played backwards it must fall.
        val x = ShortArray(4 * rate) {
            val t = it.toDouble() / rate
            (8000 * sin(2 * PI * (200 * t + 100 * t * t))).toInt().toShort()
        }
        val y = p.run(x)
        assertArrayEquals(x.copyOf(2 * rate), y.copyOf(2 * rate))
        fun crossings(from: Double, to: Double) =
            ((from * rate).toInt() until (to * rate).toInt())
                .count { (y[it] < 0) != (y[it + 1] < 0) } / (to - from) / 2
        val early = crossings(2.08, 2.2)
        val late = crossings(2.6, 2.72)
        println("spin: $early Hz then $late Hz")
        assertTrue("early $early", early > 1000) // 600 Hz song, spun fast
        assertTrue("late $late", late < early / 2)
        assertTrue(y.drop((2.91 * rate).toInt()).all { it.toInt() == 0 })
    }

    @Test
    fun scratchUsesTheSongItselfThenStops() {
        val p = processor()
        p.clock = { 0L }
        p.post(Move(2_000_000_000L, 0.0, scratch = Scratch(2000.0, 4)))
        val x = chord(5.0)
        val y = p.run(x)
        assertArrayEquals(x.copyOf(2 * rate), y.copyOf(2 * rate))
        val change = db(y, 2.1, 3.8) - db(x, 2.1, 3.8)
        println("scratch: $change dB against the song")
        assertTrue("$change dB", change > -6 && change < 3)
        assertTrue(y.drop((4.01 * rate).toInt()).all { it.toInt() == 0 })
    }

    @Test
    fun scratchTurnsRoundOnTheBeat() {
        val p = processor()
        p.clock = { 0L }
        p.post(Move(2_000_000_000L, 0.0, scratch = Scratch(2000.0, 4)))
        val y = p.run(chord(5.0))
        // Half a second to the beat: the hand stops at each end of its travel.
        val turns = listOf(0.25, 0.5, 0.75, 1.0, 1.125, 1.25, 1.375, 1.5, 1.625, 1.75, 1.875)
        for (t in turns) {
            val still = db(y, 2 + t - 0.0015, 2 + t + 0.0015)
            val moving = db(y, 2 + t - 0.075, 2 + t - 0.05)
            assertTrue("at $t: $still against $moving dB", still < moving - 6)
        }
    }

    @Test
    fun backspinPostedLateStillStaysWithinWhatWasHeard() {
        val p = processor()
        p.clock = { 0L }
        p.post(Move(200_000_000L, 0.0, spin = Spin(900.0)))
        val y = p.run(chord(2.0))
        assertTrue(y.drop((1.11 * rate).toInt()).all { it.toInt() == 0 })
        assertTrue(db(y, 0.25, 0.5) > 40)
    }

    @Test
    fun resetAfterAWashOrASpinBringsTheSongBackExactly() {
        for (m in listOf(Move(0L, 0.0, wash = Wash(200.0)), Move(0L, 0.0, spin = Spin(900.0)))) {
            val p = processor()
            p.post(m)
            p.run(tone(440.0, 0.5))
            p.post(Move(now(), 40.0, reset = true))
            val back = p.run(tone(440.0, 0.5))
            assertTrue((1 until back.size).maxOf { abs(back[it] - back[it - 1]) } < 8000)
            val x = tone(440.0, 0.5)
            assertArrayEquals(x, p.run(x))
        }
    }

    /** The effects must run far faster than the music does, even on a slow phone. */
    @Test
    fun washIsCheapEnough() {
        val p = processor()
        p.post(Move(now(), 0.0, wash = Wash(1000.0)))
        val x = chord(10.0)
        val t = System.nanoTime()
        p.run(x)
        val ms = (System.nanoTime() - t) / 1e6
        println("wash: 10 s of audio in $ms ms")
        assertTrue("$ms ms", ms < 2000)
    }
}
