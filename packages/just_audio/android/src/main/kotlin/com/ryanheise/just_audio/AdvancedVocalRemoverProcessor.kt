package com.ryanheise.just_audio

import androidx.media3.common.C
import androidx.media3.common.audio.AudioProcessor
import androidx.media3.common.audio.AudioProcessor.AudioFormat
import java.nio.ByteBuffer
import java.nio.ByteOrder
import kotlin.math.PI
import kotlin.math.abs
import kotlin.math.cos
import kotlin.math.sin

/**
 * Turns down the lead vocal by removing what sits in the centre of a
 * stereo mix, within the voice's frequency range only.
 *
 * The song is split into mid (L+R, where a lead vocal is mixed) and side
 * (L-R), and each into three bands. Only the mid's voice band is turned
 * down, so the bass, the kick drum and the air of the cymbals stay. The
 * split is Linkwitz-Riley: its bands add up in step, where subtracting a
 * filtered copy of the voice left most of it behind.
 *
 * With the mid gone the two channels hold the same sound with opposite
 * signs, which cancels to silence on a mono speaker. Towards full removal
 * the right channel's sign is turned, so both play it together.
 *
 * A song that isn't 16-bit stereo (mono, surround, float) passes through
 * untouched: this processor never stops a song from playing.
 */
class AdvancedVocalRemoverProcessor : AudioProcessor {
    companion object {
        private val activeProcessors = java.util.concurrent.CopyOnWriteArrayList<AdvancedVocalRemoverProcessor>()

        /** Told the channel count each time a player starts a new audio format. */
        @Volatile var onChannelCount: ((Int) -> Unit)? = null

        /** The listener's setting, so a player made later (a crossfade) starts with it. */
        @Volatile private var sharedFactor = 0.0f

        fun broadcastVocalReduction(factor: Float) {
            val f = if (factor.isNaN()) 0.0f else factor.coerceIn(0.0f, 1.0f)
            sharedFactor = f
            for (proc in activeProcessors) proc.vocalReductionFactor = f
        }

        fun currentVocalReduction(): Float = sharedFactor

        private const val RAMP_SECONDS = 0.05
        private const val LOW_CUT_HZ = 120.0
        /** High enough to take the singer's "s" sounds too. */
        private const val HIGH_CUT_HZ = 9000.0
        /** How much the side is lifted at full removal (about +3 dB). */
        private const val SIDE_MAKEUP = 0.41
    }

    @Volatile private var vocalReductionFactor = sharedFactor

    private var isActive = false
    private var inputEnded = false
    private var buffer: ByteBuffer = AudioProcessor.EMPTY_BUFFER
    private var outputBuffer: ByteBuffer = AudioProcessor.EMPTY_BUFFER

    private var current = 0.0
    /** 0 = the untouched song, 1 = the split one. They differ in phase, so switching is a fade. */
    private var wet = 0.0
    private var rampStep = 0.0

    private val mid = VoiceSplit()
    private val side = VoiceSplit()

    override fun configure(inputAudioFormat: AudioFormat): AudioFormat {
        onChannelCount?.let { cb -> try { cb(inputAudioFormat.channelCount) } catch (_: Throwable) {} }
        val usable = inputAudioFormat.channelCount == 2 &&
            inputAudioFormat.encoding == C.ENCODING_PCM_16BIT &&
            inputAudioFormat.sampleRate > 0
        if (!usable) {
            // Pass through. Throwing here would make ExoPlayer refuse the song.
            isActive = false
            activeProcessors.remove(this)
            return AudioFormat.NOT_SET
        }
        val rate = inputAudioFormat.sampleRate.toDouble()
        mid.configure(LOW_CUT_HZ, HIGH_CUT_HZ, rate)
        side.configure(LOW_CUT_HZ, HIGH_CUT_HZ, rate)
        rampStep = 1.0 / (RAMP_SECONDS * rate)
        vocalReductionFactor = sharedFactor
        current = vocalReductionFactor.toDouble()
        wet = if (current > 0.0) 1.0 else 0.0
        isActive = true
        inputEnded = false
        activeProcessors.addIfAbsent(this)
        return inputAudioFormat
    }

    override fun isActive(): Boolean = isActive

    override fun queueInput(inputBuffer: ByteBuffer) {
        val size = inputBuffer.remaining()
        if (size == 0) return
        if (buffer.capacity() < size) {
            buffer = ByteBuffer.allocateDirect(size).order(ByteOrder.nativeOrder())
        } else {
            buffer.clear()
        }
        val target = vocalReductionFactor.toDouble()

        if (target == 0.0 && current == 0.0 && wet == 0.0) {
            // Off: copy the audio as it is, and keep the filters warm so
            // turning it on mid-song doesn't click.
            val start = inputBuffer.position()
            while (inputBuffer.remaining() >= 4) {
                val l = inputBuffer.short.toDouble()
                val r = inputBuffer.short.toDouble()
                mid.process((l + r) * 0.5)
                side.process((l - r) * 0.5)
            }
            inputBuffer.position(start)
            buffer.put(inputBuffer)
        } else {
            while (inputBuffer.remaining() >= 4) {
                if (current < target) current = minOf(current + rampStep, target)
                else if (current > target) current = maxOf(current - rampStep, target)

                val l = inputBuffer.short.toDouble()
                val r = inputBuffer.short.toDouble()
                // Fade to the untouched song only once the voice is back.
                val wetTarget = if (target > 0.0 || current > 0.0) 1.0 else 0.0
                if (wet < wetTarget) wet = minOf(wet + rampStep, wetTarget)
                else if (wet > wetTarget) wet = maxOf(wet - rampStep, wetTarget)

                mid.process((l + r) * 0.5)
                side.process((l - r) * 0.5)
                val voiceMid = mid.voice * (1.0 - current)
                val lift = 1.0 + SIDE_MAKEUP * current
                val voiceSide = side.voice * lift
                val restSide = side.rest * lift
                // Stays a normal stereo picture until most of the voice is gone.
                val turn = current * current * current * current
                val newL = mid.rest + voiceMid + restSide + voiceSide
                val newR = mid.rest + voiceMid - restSide - voiceSide * (1.0 - 2.0 * turn)
                buffer.putShort(limit(l + wet * (newL - l)))
                buffer.putShort(limit(r + wet * (newR - r)))
            }
        }
        // Whatever is left of an odd-sized buffer is part of no frame.
        inputBuffer.position(inputBuffer.limit())
        buffer.flip()
        outputBuffer = buffer
    }

    /** Soft knee only near full scale, so loud masters aren't coloured. */
    private fun limit(x: Double): Short {
        val t = 30000.0
        val a = abs(x)
        val y = if (a <= t) a else t + (32767.0 - t) * kotlin.math.tanh((a - t) / (32767.0 - t))
        val s = if (x < 0) -y else y
        return s.toInt().coerceIn(-32768, 32767).toShort()
    }

    override fun getOutput(): ByteBuffer {
        val out = outputBuffer
        outputBuffer = AudioProcessor.EMPTY_BUFFER
        return out
    }

    override fun queueEndOfStream() { inputEnded = true }

    override fun isEnded(): Boolean = inputEnded && outputBuffer === AudioProcessor.EMPTY_BUFFER

    override fun flush() {
        outputBuffer = AudioProcessor.EMPTY_BUFFER
        inputEnded = false
        mid.clear(); side.clear()
        // After a seek, carry on at the set level instead of letting the
        // voice back in for a moment.
        current = vocalReductionFactor.toDouble()
        wet = if (current > 0.0) 1.0 else 0.0
    }

    override fun reset() {
        flush()
        buffer = AudioProcessor.EMPTY_BUFFER
        isActive = false
        activeProcessors.remove(this)
    }

    /**
     * Splits a signal into the voice's band and the rest, with two 4th-order
     * Linkwitz-Riley crossovers. The two parts add up to the signal at the
     * same loudness at every frequency.
     */
    private class VoiceSplit {
        private val low1 = Biquad(); private val low2 = Biquad()
        private val up1 = Biquad(); private val up2 = Biquad()
        private val voice1 = Biquad(); private val voice2 = Biquad()
        private val high1 = Biquad(); private val high2 = Biquad()
        private val align = Biquad()

        var voice = 0.0; private set
        var rest = 0.0; private set

        fun configure(lowHz: Double, highHz: Double, rate: Double) {
            low1.lowPass(lowHz, rate); low2.lowPass(lowHz, rate)
            up1.highPass(lowHz, rate); up2.highPass(lowHz, rate)
            voice1.lowPass(highHz, rate); voice2.lowPass(highHz, rate)
            high1.highPass(highHz, rate); high2.highPass(highHz, rate)
            align.allPass(highHz, rate)
        }

        fun process(x: Double) {
            // The bass skips the upper crossover, so it gets its delay here.
            val low = align.process(low2.process(low1.process(x)))
            val up = up2.process(up1.process(x))
            voice = voice2.process(voice1.process(up))
            rest = low + high2.process(high1.process(up))
        }

        fun clear() {
            low1.clear(); low2.clear(); up1.clear(); up2.clear()
            voice1.clear(); voice2.clear(); high1.clear(); high2.clear()
            align.clear()
        }
    }

    private class Biquad {
        private var b0 = 1.0; private var b1 = 0.0; private var b2 = 0.0
        private var a1 = 0.0; private var a2 = 0.0
        private var z1 = 0.0; private var z2 = 0.0

        fun highPass(f: Double, rate: Double) = set(f, rate, high = true)
        fun lowPass(f: Double, rate: Double) = set(f, rate, high = false)

        private fun set(f: Double, rate: Double, high: Boolean) {
            val w0 = 2.0 * PI * minOf(f, rate * 0.45) / rate
            val alpha = sin(w0) / (2.0 * 0.70710678118)
            val c = cos(w0)
            val a0 = 1.0 + alpha
            if (high) {
                b0 = (1.0 + c) / 2.0 / a0; b1 = -(1.0 + c) / a0; b2 = b0
            } else {
                b0 = (1.0 - c) / 2.0 / a0; b1 = (1.0 - c) / a0; b2 = b0
            }
            a1 = -2.0 * c / a0
            a2 = (1.0 - alpha) / a0
            clear()
        }

        /** What a low-pass and a high-pass pair at [f] add up to. */
        fun allPass(f: Double, rate: Double) {
            set(f, rate, high = false)
            b0 = a2; b1 = a1; b2 = 1.0
        }

        fun clear() { z1 = 0.0; z2 = 0.0 }

        /** Transposed direct form II: stable and cheap. */
        fun process(x: Double): Double {
            val y = b0 * x + z1
            z1 = b1 * x - a1 * y + z2
            z2 = b2 * x - a2 * y
            return y
        }
    }
}
