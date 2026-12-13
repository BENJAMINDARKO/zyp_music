package com.ryanheise.just_audio

import androidx.media3.common.C
import androidx.media3.common.audio.AudioProcessor
import androidx.media3.common.audio.AudioProcessor.AudioFormat
import java.nio.ByteBuffer
import java.nio.ByteOrder
import java.util.concurrent.ConcurrentLinkedQueue
import kotlin.math.PI
import kotlin.math.abs
import kotlin.math.min
import kotlin.math.pow
import kotlin.math.sqrt
import kotlin.math.tan

/**
 * One player's DJ mixer channel: a bass knob, a filter knob, an echo, a
 * reverb and a backspin.
 *
 * Moves are posted ahead of time with [post] and then run against the audio
 * itself, frame by frame, so they stay smooth and on time however busy the
 * app is. With every control at rest the audio passes through unchanged.
 */
class DjTransitionProcessor : AudioProcessor {

    /**
     * A knob move, starting [startNanos] (monotonic clock) as heard.
     * [bassDb] is the low shelf's gain; [filter] runs from -1 (low-pass,
     * muffled) through 0 (off) to 1 (high-pass, thin). Null leaves a knob alone.
     */
    class Move(
        val startNanos: Long,
        val rampMs: Double,
        val bassDb: Double? = null,
        val filter: Double? = null,
        val echo: Echo? = null,
        val reset: Boolean = false,
        val wash: Wash? = null,
        val spin: Spin? = null,
        val scratch: Scratch? = null,
    )

    /**
     * Feeds the song into a delay for [captureMs], then silences the song
     * itself and leaves the repeats to fade.
     */
    class Echo(val captureMs: Double, val delayMs: Double, val feedback: Double)

    /**
     * Drowns the song in reverb over [captureMs], then silences the song
     * itself and leaves the reverb to ring out.
     */
    class Wash(val captureMs: Double)

    /**
     * Spins the record backwards for [lengthMs], then leaves silence. It plays
     * back what was heard since the move was posted, so post it well ahead.
     */
    class Spin(val lengthMs: Double)

    /**
     * Scratches the song's own last moments back and forth for [lengthMs],
     * which is [beats] of its beats, then leaves silence. The hand goes back
     * and forth once a beat in the first half and twice a beat in the second.
     * Post it at least half a second ahead, so there is something to scratch.
     */
    class Scratch(val lengthMs: Double, val beats: Int)

    /** A value that glides to its target over a number of frames. */
    private class Glide(var value: Double) {
        private var target = value
        private var step = 0.0
        private var left = 0

        fun to(v: Double, frames: Int) {
            target = v
            if (frames <= 0) { value = v; left = 0 } else { step = (v - value) / frames; left = frames }
        }

        fun advance(frames: Int) {
            if (left == 0) return
            val n = min(frames, left)
            value += step * n
            left -= n
            if (left == 0) value = target
        }

        val resting get() = left == 0
    }

    /** State-variable filter (trapezoidal), which stays stable while it is swept. */
    private class Svf {
        var a1 = 0.0; var a2 = 0.0; var a3 = 0.0; var k = 1.0
        val ic1 = DoubleArray(2)
        val ic2 = DoubleArray(2)
        var band = 0.0
        var low = 0.0

        fun tune(g: Double, k: Double) {
            this.k = k
            a1 = 1.0 / (1.0 + g * (g + k))
            a2 = g * a1
            a3 = g * a2
        }

        fun run(x: Double, ch: Int) {
            val v3 = x - ic2[ch]
            band = a1 * ic1[ch] + a2 * v3
            low = ic2[ch] + a2 * ic1[ch] + a3 * v3
            ic1[ch] = 2 * band - ic1[ch]
            ic2[ch] = 2 * low - ic2[ch]
        }

        fun clear() { ic1.fill(0.0); ic2.fill(0.0) }
    }

    /** A room: eight comb filters into four all-passes, for one ear (Freeverb). */
    private class Reverb(private val rate: Int, private val spread: Int) {
        private fun size(n: Int) = ((n + spread) * rate / 44100.0).toInt().coerceAtLeast(1)
        private val combs = Array(COMBS.size) { FloatArray(size(COMBS[it])) }
        private val passes = Array(PASSES.size) { FloatArray(size(PASSES[it])) }
        private val combAt = IntArray(COMBS.size)
        private val passAt = IntArray(PASSES.size)
        private val damp = DoubleArray(COMBS.size)

        fun run(x: Double): Double {
            var out = 0.0
            for (c in combs.indices) {
                val b = combs[c]
                val v = b[combAt[c]].toDouble()
                out += v
                damp[c] += 0.75 * (v - damp[c])
                b[combAt[c]] = (x + damp[c] * ROOM).toFloat()
                if (++combAt[c] == b.size) combAt[c] = 0
            }
            for (a in passes.indices) {
                val b = passes[a]
                val v = b[passAt[a]].toDouble()
                b[passAt[a]] = (out + v * 0.5).toFloat()
                out = v - out
                if (++passAt[a] == b.size) passAt[a] = 0
            }
            return out
        }

        private companion object {
            val COMBS = intArrayOf(1116, 1188, 1277, 1356, 1422, 1491, 1557, 1617)
            val PASSES = intArrayOf(556, 441, 341, 225)
            const val ROOM = 0.92
        }
    }

    companion object {
        private const val WASH_IN = 0.06
        private const val HISTORY_SECONDS = 4.0
        private const val SPIN_SPEED = 3.5 // times normal, at its fastest
        private const val SCRATCH_SECONDS = 0.33
        private const val BASS_HZ = 200.0
        private const val BLOCK = 32
        private const val MAX_DELAY_SECONDS = 2.0
        private const val REST_BASS_DB = 0.05
        private const val REST_FILTER = 0.005
    }

    /** How far behind this processor the speaker is; set by the player. */
    @Volatile var bufferMs = 250.0

    /** Playback speed; this processor runs before the speed change. */
    @Volatile var speed = 1.0

    /** Replaced in tests. */
    var clock: () -> Long = { System.nanoTime() }

    private val inbox = ConcurrentLinkedQueue<Move>()
    private val waiting = ArrayList<Pair<Long, Move>>() // start frame to move

    private var active = false
    private var ended = false
    private var channels = 2
    private var rate = 44100
    private var buffer: ByteBuffer = AudioProcessor.EMPTY_BUFFER
    private var output: ByteBuffer = AudioProcessor.EMPTY_BUFFER
    private var frame = 0L

    private val bass = Glide(0.0)
    private val filter = Glide(0.0)
    private val dry = Glide(1.0)
    private val send = Glide(0.0)
    private val wet = Glide(0.0)
    private val shelf = Svf()
    private val sweep = Svf()
    private var m1 = 0.0
    private var m2 = 0.0

    private var line = FloatArray(0)
    private var lineFrames = 0
    private var linePos = 0
    private var delayFrames = 0
    private var feedback = 0.0
    private var echoOn = false
    private var cutFrame = Long.MAX_VALUE
    private val thin = DoubleArray(2)

    private val washSend = Glide(0.0)
    private val washWet = Glide(0.0)
    private var rooms: Array<Reverb>? = null
    private val washThin = DoubleArray(2)

    // What was last heard, kept only while a backspin is on its way.
    private var history = ShortArray(0)
    private var historyFrames = 0
    private var heard = 0L
    private var spinFrames = 0
    private var spinAt = 0
    private var spinBack = 0.0 // how far back the needle is, in frames
    private var spinTop = 0.0
    private var beats = 0 // 0 for a spin; otherwise it is a scratch

    fun post(move: Move) { inbox.add(move) }

    override fun configure(inputAudioFormat: AudioFormat): AudioFormat {
        val ok = inputAudioFormat.encoding == C.ENCODING_PCM_16BIT &&
            inputAudioFormat.channelCount in 1..2
        active = ok
        if (!ok) return AudioFormat.NOT_SET // pass through; never refuse a song
        if (inputAudioFormat.sampleRate != rate) lineFrames = 0
        rate = inputAudioFormat.sampleRate
        channels = inputAudioFormat.channelCount
        return inputAudioFormat
    }

    override fun isActive(): Boolean = active

    private fun frames(ms: Double) = (ms / 1000.0 * rate).toInt()

    private fun takePosted() {
        while (true) {
            val m = inbox.poll() ?: return
            if (m.reset) waiting.clear()
            val aheadMs = (m.startNanos - clock()) / 1e6 - bufferMs
            val at = frame + frames((aheadMs * speed).coerceAtLeast(0.0))
            waiting.add(at to m)
            if (m.spin != null || m.scratch != null) {
                val size = (HISTORY_SECONDS * rate).toInt()
                if (historyFrames != size) { historyFrames = size; history = ShortArray(size * 2) }
                heard = 0
            }
        }
    }

    private fun begin(m: Move) {
        val ramp = frames(m.rampMs * speed)
        if (m.reset) {
            bass.to(0.0, ramp); filter.to(0.0, ramp); dry.to(1.0, ramp)
            send.to(0.0, ramp); wet.to(0.0, ramp)
            washSend.to(0.0, ramp); washWet.to(0.0, ramp)
            if (spinFrames > 0) { // come back up from silence
                spinFrames = 0
                dry.to(0.0, 0); dry.to(1.0, ramp)
            }
            cutFrame = Long.MAX_VALUE
            return
        }
        m.bassDb?.let { bass.to(it, ramp) }
        m.filter?.let { filter.to(it.coerceIn(-1.0, 1.0), ramp) }
        m.echo?.let { e ->
            if (lineFrames == 0) {
                lineFrames = (MAX_DELAY_SECONDS * rate).toInt()
                line = FloatArray(lineFrames * 2)
            } else line.fill(0f)
            linePos = 0
            thin.fill(0.0)
            delayFrames = frames(e.delayMs).coerceIn(1, lineFrames - 1)
            feedback = e.feedback.coerceIn(0.0, 0.85)
            echoOn = true
            send.to(1.0, frames(20.0))
            wet.to(0.95, frames(e.captureMs))
            cutFrame = frame + frames(e.captureMs)
        }
        m.wash?.let { w ->
            rooms = Array(2) { Reverb(rate, it * 23) }
            washThin.fill(0.0)
            washSend.to(1.0, frames(w.captureMs * 0.5))
            washWet.to(1.0, frames(w.captureMs))
            dry.to(0.5, frames(w.captureMs))
            cutFrame = frame + frames(w.captureMs)
        }
        m.scratch?.let { s ->
            spinFrames = frames(s.lengthMs * speed).coerceAtLeast(1)
            spinAt = 0
            spinBack = 0.0
            beats = s.beats.coerceAtLeast(2) / 2 * 2 // halves must be whole beats
            // How far a pull goes back: a third of a second of the song.
            val kept = min(heard, historyFrames.toLong()).toDouble()
            spinTop = min(SCRATCH_SECONDS * rate, 0.9 * kept)
        }
        m.spin?.let { s ->
            beats = 0
            spinFrames = frames(s.lengthMs * speed).coerceAtLeast(1)
            spinAt = 0
            spinBack = 0.0
            // Never spin back past what has been kept.
            val kept = min(heard, historyFrames.toLong()).toDouble()
            spinTop = min(SPIN_SPEED, 0.9 * kept / (spinFrames * 0.4))
        }
    }

    /** Runs due moves and returns how many frames may pass before the next. */
    private fun schedule(): Int {
        val it = waiting.iterator()
        while (it.hasNext()) {
            val (at, m) = it.next()
            if (at <= frame) { it.remove(); begin(m) }
        }
        if (frame >= cutFrame) {
            cutFrame = Long.MAX_VALUE
            dry.to(0.0, frames(12.0))
            send.to(0.0, frames(12.0))
            washSend.to(0.0, frames(12.0))
        }
        var next = BLOCK.toLong()
        for ((at, _) in waiting) next = min(next, at - frame)
        if (cutFrame != Long.MAX_VALUE) next = min(next, cutFrame - frame)
        return next.coerceAtLeast(1).toInt()
    }

    private val atRest get() = waiting.isEmpty() && !echoOn && rooms == null && spinFrames == 0 &&
        bass.resting && abs(bass.value) < REST_BASS_DB &&
        filter.resting && abs(filter.value) < REST_FILTER &&
        dry.resting && dry.value == 1.0

    private fun tune(): Int {
        val a = 10.0.pow(bass.value / 40.0)
        val k = sqrt(2.0)
        shelf.tune(tan(PI * BASS_HZ / rate) / sqrt(a), k)
        m1 = k * (a - 1)
        m2 = a * a - 1
        val f = filter.value
        if (abs(f) < REST_FILTER) return 0
        // Even steps in pitch: 20 Hz to 4 kHz upwards, 18 kHz to 200 Hz downwards.
        val hz = if (f > 0) 20.0 * 200.0.pow(f) else 18000.0 * (200.0 / 18000.0).pow(-f)
        sweep.tune(tan(PI * min(hz, rate * 0.45) / rate), 1.1)
        return if (f > 0) 1 else -1
    }

    override fun queueInput(inputBuffer: ByteBuffer) {
        val bytes = inputBuffer.remaining()
        if (bytes == 0) return
        if (buffer.capacity() < bytes) {
            buffer = ByteBuffer.allocateDirect(bytes).order(ByteOrder.nativeOrder())
        } else buffer.clear()
        takePosted()

        val total = bytes / (2 * channels)
        if (atRest) {
            buffer.put(inputBuffer)
            frame += total
        } else {
            var left = total
            while (left > 0) {
                val n = min(schedule(), left)
                block(inputBuffer, n)
                left -= n
                frame += n
            }
        }
        buffer.flip()
        output = buffer
    }

    /** The needle's speed, as a share of the spin's fastest: a snatch, then a run down. */
    private fun spinShape(u: Double) = min(1.0, u / 0.06) * (1 - u).pow(1.5)

    /** One frame of the backspin for [ch], smoothed over the distance covered. */
    private fun spun(ch: Int, v: Double): Double {
        val taps = kotlin.math.ceil(abs(v)).toInt().coerceIn(1, 4)
        var sum = 0.0
        for (t in 0 until taps) {
            val p = (heard - 1 - (spinBack + v * t / taps)).coerceIn(0.0, heard - 1.0)
            val i = kotlin.math.floor(p).toLong()
            val f = p - i
            val a = history[Math.floorMod(i, historyFrames.toLong()).toInt() * 2 + ch]
            val b = history[Math.floorMod(min(i + 1, heard - 1), historyFrames.toLong()).toInt() * 2 + ch]
            sum += a * (1 - f) + b * f
        }
        return sum / taps
    }

    /** How far back the hand holds the record, [u] of the way through a scratch. */
    private fun handAt(u: Double): Double {
        val beat = u * beats
        // The quick half goes half as far, so it sounds at the same pitch.
        val slow = u < 0.5
        val far = if (slow) spinTop else spinTop / 2
        val turns = if (slow) beat else beat * 2
        return far * (1 - kotlin.math.cos(2 * PI * turns)) / 2
    }

    private fun scratchBlock(input: ByteBuffer, n: Int) {
        for (i in 0 until n) {
            val u = spinAt.toDouble() / spinFrames
            val next = if (u < 1) handAt((spinAt + 1.0) / spinFrames) else spinBack
            val v = next - spinBack
            // Silent where the hand turns round, and faded at the very end.
            val level = if (u < 1 && heard > 1)
                min(1.0, abs(v) * 2.5) * min(1.0, (1 - u) / 0.04) else 0.0
            for (ch in 0 until channels) {
                input.short // the song itself is no longer heard
                val out = if (level > 0) spun(ch, v) * level else 0.0
                buffer.putShort(Math.round(out).coerceIn(-32768L, 32767L).toInt().toShort())
            }
            spinBack = next
            spinAt++
        }
        if (spinAt >= spinFrames) {
            spinFrames = 0
            dry.to(0.0, 0)
        }
    }

    private fun spinBlock(input: ByteBuffer, n: Int) {
        if (beats > 0) return scratchBlock(input, n)
        for (i in 0 until n) {
            val u = spinAt.toDouble() / spinFrames
            val v = if (u < 1) spinTop * spinShape(u) else 0.0
            val level = if (u < 1 && heard > 1) min(1.0, (1 - u) / 0.35) else 0.0
            for (ch in 0 until channels) {
                input.short // the song itself is no longer heard
                val out = if (level > 0) spun(ch, v) * level else 0.0
                buffer.putShort(Math.round(out).coerceIn(-32768L, 32767L).toInt().toShort())
            }
            spinBack += v
            spinAt++
        }
        if (spinAt >= spinFrames) {
            spinFrames = 0
            dry.to(0.0, 0)
        }
    }

    private fun block(input: ByteBuffer, n: Int) {
        if (spinFrames > 0) return spinBlock(input, n)
        val keep = waiting.any { it.second.spin != null || it.second.scratch != null }
        val room = rooms
        val mode = tune()
        // Straight-line gains across the block, so level changes don't step.
        val dry0 = dry.value; val send0 = send.value; val wet0 = wet.value
        val wSend0 = washSend.value; val wWet0 = washWet.value
        for (g in arrayOf(bass, filter, dry, send, wet, washSend, washWet)) g.advance(n)
        val dDry = (dry.value - dry0) / n
        val dSend = (send.value - send0) / n
        val dWet = (wet.value - wet0) / n
        val dwSend = (washSend.value - wSend0) / n
        val dwWet = (washWet.value - wWet0) / n
        // About 250 Hz: each repeat loses a little more bass.
        val thinK = 1.0 - kotlin.math.exp(-2 * PI * 250.0 / rate)

        for (i in 0 until n) {
            val dg = dry0 + dDry * i
            val sg = send0 + dSend * i
            val wg = wet0 + dWet * i
            for (ch in 0 until channels) {
                val x = input.short.toDouble()
                shelf.run(x, ch)
                var y = x + m1 * shelf.band + m2 * shelf.low
                if (mode != 0) {
                    sweep.run(y, ch)
                    y = if (mode > 0) y - sweep.k * sweep.band - sweep.low else sweep.low
                }
                var out = y * dg
                if (echoOn) {
                    val w = linePos * 2 + ch
                    var r = linePos - delayFrames
                    if (r < 0) r += lineFrames
                    val rep = line[r * 2 + ch].toDouble()
                    val back = y * sg + rep * feedback
                    thin[ch] += thinK * (back - thin[ch])
                    line[w] = (back - thin[ch]).toFloat()
                    out += rep * wg
                }
                if (room != null) {
                    // Bass would only turn the reverb to mud.
                    val into = y * (wSend0 + dwSend * i)
                    washThin[ch] += thinK * (into - washThin[ch])
                    out += room[ch].run((into - washThin[ch]) * WASH_IN) * (wWet0 + dwWet * i)
                }
                val v = Math.round(out).coerceIn(-32768L, 32767L).toInt().toShort()
                if (keep) history[(heard % historyFrames).toInt() * 2 + ch] = v
                buffer.putShort(v)
            }
            if (keep) heard++
            if (echoOn && ++linePos == lineFrames) linePos = 0
        }
        if (echoOn && wet.resting && wet.value == 0.0) echoOn = false
        if (room != null && washWet.resting && washWet.value == 0.0) rooms = null
    }

    override fun getOutput(): ByteBuffer {
        val o = output
        output = AudioProcessor.EMPTY_BUFFER
        return o
    }

    override fun queueEndOfStream() { ended = true }

    override fun isEnded(): Boolean = ended && output === AudioProcessor.EMPTY_BUFFER

    /** Also called on a speed change, mid-mix, so the knobs keep their state. */
    override fun flush() {
        output = AudioProcessor.EMPTY_BUFFER
        ended = false
    }

    override fun reset() {
        flush()
        active = false
        inbox.clear()
        waiting.clear()
        shelf.clear()
        sweep.clear()
        bass.to(0.0, 0); filter.to(0.0, 0); dry.to(1.0, 0); send.to(0.0, 0); wet.to(0.0, 0)
        washSend.to(0.0, 0); washWet.to(0.0, 0)
        echoOn = false
        rooms = null
        spinFrames = 0
        cutFrame = Long.MAX_VALUE
    }
}
