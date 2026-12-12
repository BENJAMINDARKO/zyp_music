package com.ryanheise.just_audio

import androidx.media3.common.C
import androidx.media3.common.audio.AudioProcessor
import androidx.media3.common.audio.AudioProcessor.AudioFormat
import java.nio.ByteBuffer
import java.nio.ByteOrder
import kotlin.math.PI
import kotlin.math.abs
import kotlin.math.cos
import kotlin.math.exp
import kotlin.math.log10
import kotlin.math.max
import kotlin.math.pow
import kotlin.math.sin
import kotlin.math.sqrt

/** One second-order filter, normalised so a0 is 1. */
class Biquad(val b0: Double, val b1: Double, val b2: Double, val a1: Double, val a2: Double) {
    /** The filter's gain at [hz], in dB. */
    fun gainDbAt(hz: Double, sampleRate: Double): Double {
        val w = 2.0 * PI * hz / sampleRate
        val c1 = cos(w); val c2 = cos(2 * w)
        val s1 = sin(w); val s2 = sin(2 * w)
        val nr = b0 + b1 * c1 + b2 * c2; val ni = b1 * s1 + b2 * s2
        val dr = 1.0 + a1 * c1 + a2 * c2; val di = a1 * s1 + a2 * s2
        return 10.0 * log10((nr * nr + ni * ni) / (dr * dr + di * di))
    }
}

/**
 * Works out the filters for a 16 band curve.
 *
 * Neighbouring bands overlap, so using the sliders' values directly gives a
 * louder, lumpier curve than the one on screen. The gains are solved instead,
 * so the whole chain measures what each slider says at its frequency.
 */
object EqualizerDesign {
    val FREQS = doubleArrayOf(
        31.0, 45.0, 63.0, 90.0, 125.0, 180.0, 250.0, 355.0,
        500.0, 710.0, 1000.0, 1400.0, 2000.0, 4000.0, 8000.0, 16000.0
    )
    const val BASS_MAX_DB = 9.0
    private const val BASS_HZ = 100.0
    private const val MAX_FILTER_DB = 18.0
    private val FLAT = Biquad(1.0, 0.0, 0.0, 0.0, 0.0)

    /** The band filters, then the bass boost. [bass] is 0 to 1. */
    fun filters(gains: FloatArray, bass: Float, sampleRate: Double): Array<Biquad> {
        val n = FREQS.size
        val target = DoubleArray(n) { if (it < gains.size) gains[it].toDouble() else 0.0 }
        // Bands at or above what the song can hold would be unstable.
        val usable = (0 until n).filter { FREQS[it] < sampleRate * 0.45 }
        val solved = DoubleArray(n)
        if (usable.any { target[it] != 0.0 }) {
            usable.forEach { solved[it] = target[it] }
            // A filter's shape changes a little with its gain, so refine twice.
            repeat(3) {
                val m = Array(usable.size) { row ->
                    DoubleArray(usable.size + 1) { col ->
                        if (col == usable.size) target[usable[row]]
                        else {
                            val g = solved[usable[col]]
                            val probe = if (abs(g) < 1.0) 1.0 else g
                            peak(usable[col], probe, sampleRate)
                                .gainDbAt(FREQS[usable[row]], sampleRate) / probe
                        }
                    }
                }
                val x = solve(m)
                for (i in usable.indices) {
                    solved[usable[i]] = x[i].coerceIn(-MAX_FILTER_DB, MAX_FILTER_DB)
                }
            }
        }
        return Array(n + 1) { i ->
            when {
                i == n -> if (bass > 0f) lowShelf(bass * BASS_MAX_DB, sampleRate) else FLAT
                i !in usable || solved[i] == 0.0 -> FLAT
                else -> peak(i, solved[i], sampleRate)
            }
        }
    }

    /** Each band is as wide as the gap to its neighbours. */
    private fun octaves(i: Int): Double {
        val lo = if (i > 0) FREQS[i - 1] else FREQS[0] * FREQS[0] / FREQS[1]
        val hi = if (i < FREQS.size - 1) FREQS[i + 1] else FREQS[i] * FREQS[i] / FREQS[i - 1]
        return log10(hi / lo) / log10(2.0) / 2.0
    }

    private fun peak(i: Int, gainDb: Double, sampleRate: Double): Biquad {
        val w0 = 2.0 * PI * FREQS[i] / sampleRate
        val span = 2.0.pow(octaves(i))
        val alpha = sin(w0) / (2.0 * (sqrt(span) / (span - 1.0)))
        val a = 10.0.pow(gainDb / 40.0)
        val a0 = 1.0 + alpha / a
        val mid = -2.0 * cos(w0) / a0
        return Biquad((1.0 + alpha * a) / a0, mid, (1.0 - alpha * a) / a0, mid, (1.0 - alpha / a) / a0)
    }

    private fun lowShelf(gainDb: Double, sampleRate: Double): Biquad {
        val a = 10.0.pow(gainDb / 40.0)
        val w0 = 2.0 * PI * BASS_HZ / sampleRate
        val c = cos(w0)
        val r = 2.0 * sqrt(a) * sin(w0) / 2.0 * sqrt(2.0)
        val a0 = (a + 1) + (a - 1) * c + r
        return Biquad(
            a * ((a + 1) - (a - 1) * c + r) / a0,
            2 * a * ((a - 1) - (a + 1) * c) / a0,
            a * ((a + 1) - (a - 1) * c - r) / a0,
            -2 * ((a - 1) + (a + 1) * c) / a0,
            ((a + 1) + (a - 1) * c - r) / a0
        )
    }

    /** Gaussian elimination on an augmented matrix. */
    private fun solve(m: Array<DoubleArray>): DoubleArray {
        val n = m.size
        for (c in 0 until n) {
            val p = (c until n).maxByOrNull { abs(m[it][c]) }!!
            val t = m[c]; m[c] = m[p]; m[p] = t
            for (r in c + 1 until n) {
                val f = m[r][c] / m[c][c]
                for (k in c..n) m[r][k] -= f * m[c][k]
            }
        }
        val x = DoubleArray(n)
        for (r in n - 1 downTo 0) {
            var v = m[r][n]
            for (k in r + 1 until n) v -= m[r][k] * x[k]
            x[r] = v / m[r][r]
        }
        return x
    }
}

class AdvancedEqualizerProcessor : AudioProcessor {
    private class Config(
        val enabled: Boolean, val gains: FloatArray, val preamp: Float,
        val bass: Float, val virtualizer: Float, val limiter: Boolean,
    )

    companion object {
        private val activeProcessors =
            java.util.concurrent.CopyOnWriteArrayList<AdvancedEqualizerProcessor>()

        /** Just under full scale. */
        private const val CEILING = 32600.0
        private const val RELEASE_SECONDS = 0.12

        /** Longer than half a cycle of the lowest note, so a steady bass keeps its shape. */
        private const val HOLD_SECONDS = 0.025
        private const val PREAMP_SECONDS = 0.02
        private const val MAX_EXTRA_WIDTH = 1.2

        /** The listener's settings, so a player made later (a crossfade) starts with them. */
        @Volatile private var shared: Config? = null

        fun broadcastConfig(enabled: Boolean, gains: FloatArray, preamp: Float, bass: Float, virtualizer: Float, limiter: Boolean) {
            shared = Config(enabled, gains.copyOf(), preamp, bass, virtualizer, limiter)
            for (proc in activeProcessors) {
                proc.updateConfig(enabled, gains, preamp, bass, virtualizer, limiter)
            }
        }
    }

    /** Everything the audio thread needs, swapped in one go. */
    private class Sound(
        val enabled: Boolean, val filters: Array<Biquad>, val preamp: Double,
        val width: Double, val limiter: Boolean,
    )

    private var isActive = false
    @Volatile private var inputEnded = false
    private var buffer: ByteBuffer = AudioProcessor.EMPTY_BUFFER
    private var outputBuffer: ByteBuffer = AudioProcessor.EMPTY_BUFFER
    private var sampleRate = 44100.0
    private var channelCount = 2

    // Nothing is changed until the listener's settings arrive.
    @Volatile private var config = Config(false, FloatArray(16), 0f, 0f, 0f, true)
    @Volatile private var sound: Sound? = null

    // Per channel, per filter: x1, x2, y1, y2.
    private val history = Array(2) { DoubleArray((EqualizerDesign.FREQS.size + 1) * 4) }
    private var wasEnabled = false
    private var preampNow = 1.0
    private var limiterGain = 1.0
    private var limiterHold = 0

    fun updateConfig(enabled: Boolean, gains: FloatArray, preamp: Float, bass: Float, virtualizer: Float, limiter: Boolean) {
        config = Config(enabled, gains.copyOf(), preamp, bass, virtualizer, limiter)
        design()
    }

    private fun design() {
        val c = config
        sound = Sound(
            c.enabled,
            EqualizerDesign.filters(c.gains, c.bass / 100f, sampleRate),
            10.0.pow(c.preamp / 20.0),
            1.0 + c.virtualizer / 100.0 * MAX_EXTRA_WIDTH,
            c.limiter,
        )
    }

    override fun configure(inputAudioFormat: AudioFormat): AudioFormat {
        val channels = inputAudioFormat.channelCount
        if (channels < 1 || channels > 2 || inputAudioFormat.encoding != C.ENCODING_PCM_16BIT) {
            // Pass through. Throwing here would make ExoPlayer refuse the song.
            isActive = false
            activeProcessors.remove(this)
            return AudioFormat.NOT_SET
        }
        channelCount = channels
        sampleRate = inputAudioFormat.sampleRate.toDouble()
        isActive = true
        inputEnded = false
        activeProcessors.addIfAbsent(this)
        shared?.let { config = it }
        design()
        return inputAudioFormat
    }

    override fun isActive(): Boolean = isActive

    override fun queueInput(inputBuffer: ByteBuffer) {
        if (!inputBuffer.hasRemaining()) return
        val remaining = inputBuffer.remaining()
        if (buffer.capacity() < remaining) {
            buffer = ByteBuffer.allocateDirect(remaining).order(ByteOrder.nativeOrder())
        } else {
            buffer.clear()
        }

        val s = sound
        if (s == null || !s.enabled) {
            wasEnabled = false
            buffer.put(inputBuffer)
        } else {
            if (!wasEnabled) {
                // What the filters remember is from before they were off.
                clearHistory()
                preampNow = 1.0
                wasEnabled = true
            }
            process(inputBuffer, s)
        }
        buffer.flip()
        outputBuffer = buffer
    }

    private fun process(input: ByteBuffer, s: Sound) {
        val release = 1.0 - exp(-1.0 / (RELEASE_SECONDS * sampleRate))
        val hold = (HOLD_SECONDS * sampleRate).toInt()
        val glide = 1.0 - exp(-1.0 / (PREAMP_SECONDS * sampleRate))
        val stereo = channelCount == 2
        while (input.hasRemaining()) {
            preampNow += (s.preamp - preampNow) * glide
            var left = filter(input.short * preampNow, s.filters, history[0])
            var right = if (stereo) filter(input.short * preampNow, s.filters, history[1]) else left

            if (stereo && s.width != 1.0) {
                val mid = (left + right) / 2.0
                val side = (left - right) / 2.0 * s.width
                left = mid + side
                right = mid - side
            }

            if (s.limiter) {
                // Turns down as far as the peak needs at once, then eases back.
                // Both sides move together so the picture does not shift.
                val peak = max(abs(left), abs(right))
                if (limiterHold > 0) limiterHold-- else limiterGain += (1.0 - limiterGain) * release
                if (peak * limiterGain >= CEILING * 0.98) limiterHold = hold
                if (peak * limiterGain > CEILING) limiterGain = CEILING / peak
                left *= limiterGain
                right *= limiterGain
            }

            buffer.putShort(toShort(left))
            if (stereo) buffer.putShort(toShort(right))
        }
    }

    private fun filter(sample: Double, filters: Array<Biquad>, h: DoubleArray): Double {
        var x = sample
        var k = 0
        for (f in filters) {
            val y = f.b0 * x + f.b1 * h[k] + f.b2 * h[k + 1] - f.a1 * h[k + 2] - f.a2 * h[k + 3]
            h[k + 1] = h[k]; h[k] = x
            h[k + 3] = h[k + 2]; h[k + 2] = y
            x = y
            k += 4
        }
        return x
    }

    private fun toShort(v: Double): Short = Math.round(v).coerceIn(-32768L, 32767L).toShort()

    private fun clearHistory() {
        for (h in history) h.fill(0.0)
        limiterGain = 1.0
        limiterHold = 0
    }

    override fun getOutput(): ByteBuffer {
        val output = outputBuffer
        outputBuffer = AudioProcessor.EMPTY_BUFFER
        return output
    }

    override fun queueEndOfStream() {
        inputEnded = true
    }

    override fun isEnded(): Boolean = inputEnded && outputBuffer === AudioProcessor.EMPTY_BUFFER

    override fun flush() {
        outputBuffer = AudioProcessor.EMPTY_BUFFER
        inputEnded = false
        clearHistory()
        config.let { preampNow = 10.0.pow(it.preamp / 20.0) }
    }

    override fun reset() {
        flush()
        buffer = AudioProcessor.EMPTY_BUFFER
        isActive = false
        activeProcessors.remove(this)
    }
}
