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
 * (L-R). Only the mid's 120 Hz – 7 kHz band is removed, so the bass,
 * kick drum and the air of the cymbals stay. The side is lifted a little
 * as the voice goes, so the instrumental doesn't drop in loudness.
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
        private const val HIGH_CUT_HZ = 7000.0
        /** How much the side is lifted at full removal (about +3 dB). */
        private const val SIDE_MAKEUP = 0.41
    }

    @Volatile private var vocalReductionFactor = sharedFactor

    private var isActive = false
    private var inputEnded = false
    private var buffer: ByteBuffer = AudioProcessor.EMPTY_BUFFER
    private var outputBuffer: ByteBuffer = AudioProcessor.EMPTY_BUFFER

    private var current = 0.0
    private var rampStep = 0.0

    // Two biquads in series on the mid: high-pass then low-pass = the voice band.
    private val hp = Biquad()
    private val lp = Biquad()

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
        hp.highPass(LOW_CUT_HZ, rate)
        lp.lowPass(HIGH_CUT_HZ, rate)
        rampStep = 1.0 / (RAMP_SECONDS * rate)
        vocalReductionFactor = sharedFactor
        current = vocalReductionFactor.toDouble()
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

        if (target == 0.0 && current == 0.0) {
            // Off: copy the audio as it is, and keep the filters warm so
            // turning it on mid-song doesn't click.
            val start = inputBuffer.position()
            while (inputBuffer.remaining() >= 4) {
                val l = inputBuffer.short.toDouble()
                val r = inputBuffer.short.toDouble()
                lp.process(hp.process((l + r) * 0.5))
            }
            inputBuffer.position(start)
            buffer.put(inputBuffer)
        } else {
            while (inputBuffer.remaining() >= 4) {
                if (current < target) current = minOf(current + rampStep, target)
                else if (current > target) current = maxOf(current - rampStep, target)

                val l = inputBuffer.short.toDouble()
                val r = inputBuffer.short.toDouble()
                val mid = (l + r) * 0.5
                val side = (l - r) * 0.5
                val voice = lp.process(hp.process(mid))
                val newMid = mid - current * voice
                val newSide = side * (1.0 + SIDE_MAKEUP * current)
                buffer.putShort(limit(newMid + newSide))
                buffer.putShort(limit(newMid - newSide))
            }
            // A partial frame can't be processed; drop it like ExoPlayer would.
            inputBuffer.position(inputBuffer.limit())
        }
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
        hp.clear(); lp.clear()
        // After a seek, carry on at the set level instead of letting the
        // voice back in for a moment.
        current = vocalReductionFactor.toDouble()
    }

    override fun reset() {
        flush()
        buffer = AudioProcessor.EMPTY_BUFFER
        isActive = false
        activeProcessors.remove(this)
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
