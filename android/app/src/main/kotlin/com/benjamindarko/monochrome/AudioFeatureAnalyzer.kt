package com.benjamindarko.monochrome

import android.media.AudioFormat
import android.media.MediaCodec
import android.media.MediaExtractor
import android.media.MediaFormat
import java.nio.ByteOrder
import kotlin.math.exp
import kotlin.math.ln
import kotlin.math.log10
import kotlin.math.max
import kotlin.math.min
import kotlin.math.roundToInt
import kotlin.math.sqrt

/**
 * Measures tempo (BPM) and energy (0..1) of a local audio file.
 *
 * Decodes up to [MAX_SECONDS] of audio starting [SKIP_SECONDS] in (intros
 * are often quiet or beatless), mixed to mono, and keeps only per-frame
 * figures, so memory stays small whatever the song length.
 *  - Tempo: an onset envelope (rise in log energy, overall and in the high
 *    band) is autocorrelated over 60–200 BPM with a comb over 2–4 beats and
 *    a gentle preference for common tempos, folded into 78–166. The best few
 *    candidates are returned so the caller can use the genre to choose
 *    between tempos a 4:3 or 2:3 apart, which syncopated rhythms confuse.
 *  - Energy: loudness, how busy the onsets are and brightness, each scaled
 *    to the range of mastered pop, afrobeats and hip-hop.
 */
object AudioFeatureAnalyzer {
    private const val SKIP_SECONDS = 20L
    private const val MAX_SECONDS = 120
    private const val HOP = 512
    private const val GRID_HOP = 256

    data class Result(
        val bpm: Double?,
        val candidates: List<Pair<Double, Double>>, // bpm to score relative to the best
        val energy: Double,
        val seconds: Double,
    )

    /** Where the beats fall, in milliseconds from the start of the song. */
    data class Grid(
        val bpm: Double,
        val beatMs: Double,
        val barMs: Double,
        val confidence: Double,
    )

    /** Decoded audio reduced to frames, and where in the song it begins. */
    private class Decoded(val frames: Frames, val sampleRate: Int, val startMs: Double)

    /** Per-frame figures gathered while decoding. */
    private class Frames(capacity: Int, private val hop: Int = HOP) {
        var logE = DoubleArray(capacity)
        var logHi = DoubleArray(capacity)
        var logLo = DoubleArray(capacity)
        private var el = 0.0
        private var lp1 = 0f
        private var lp2 = 0f
        var count = 0
        var samples = 0L
        var sumSq = 0.0
        var crossings = 0L
        private var e = 0.0
        private var eh = 0.0
        private var inFrame = 0
        private var hp = 0f
        private var prevX = 0f
        private var prevHp = 0f

        fun add(s: Float) {
            // One-pole high-pass around 2 kHz for the "bright" band.
            hp = 0.75f * (hp + s - prevX)
            prevX = s
            e += s * s
            eh += hp * hp
            // Two one-pole low-passes around 150 Hz for the kick and bass.
            lp1 += 0.021f * (s - lp1)
            lp2 += 0.021f * (lp1 - lp2)
            el += lp2 * lp2
            if ((hp >= 0f) != (prevHp >= 0f)) crossings++
            prevHp = hp
            samples++
            if (++inFrame == hop) {
                if (count == logE.size) {
                    logE = logE.copyOf(count * 2)
                    logHi = logHi.copyOf(count * 2)
                    logLo = logLo.copyOf(count * 2)
                }
                sumSq += e
                logE[count] = ln(1e-9 + e / hop)
                logHi[count] = ln(1e-9 + eh / hop)
                logLo[count] = ln(1e-6 + el / hop)
                count++
                e = 0.0; eh = 0.0; el = 0.0; inFrame = 0
            }
        }
    }

    fun analyze(path: String): Result? {
        // Skip the intro only when the song is long enough to spare it.
        val d = decode(path, MAX_SECONDS, HOP) { durationMs ->
            if (durationMs > (SKIP_SECONDS + 60) * 1000) SKIP_SECONDS * 1000 else 0L
        } ?: return null
        return measure(d.frames, d.sampleRate)
    }

    /**
     * Finds the beats between [startMs] and [startMs] + [lengthMs] of a song
     * playing at about [bpm]. Works on a file that is still downloading, as
     * far as it has got. Null when there isn't enough audio.
     */
    fun beatGrid(path: String, startMs: Long, lengthMs: Long, bpm: Double): Grid? {
        if (bpm <= 0) return null
        val d = decode(path, (lengthMs / 1000).toInt().coerceAtLeast(8), GRID_HOP) { startMs } ?: return null
        val fr = d.frames
        val frameRate = d.sampleRate.toDouble() / GRID_HOP
        fun rises(log: DoubleArray) = DoubleArray(fr.count) {
            if (it == 0) 0.0 else max(0.0, log[it] - log[it - 1])
        }
        val full = rises(fr.logE)
        val high = rises(fr.logHi)
        val onset = withoutTrend(DoubleArray(fr.count) { full[it] + high[it] }, 32)
        val low = withoutTrend(rises(fr.logLo), 32)
        val fit = BeatGrid.fit(onset, low, 60.0 * frameRate / bpm) ?: return null
        val msPerFrame = 1000.0 / frameRate
        return Grid(
            60.0 * frameRate / fit.periodFrames,
            d.startMs + fit.beatFrame * msPerFrame,
            d.startMs + fit.barFrame * msPerFrame,
            fit.confidence,
        )
    }

    private fun decode(path: String, maxSeconds: Int, hop: Int, startFor: (Long) -> Long): Decoded? {
        val extractor = MediaExtractor()
        var codec: MediaCodec? = null
        try {
            extractor.setDataSource(path)
            var track = -1
            var format: MediaFormat? = null
            for (i in 0 until extractor.trackCount) {
                val f = extractor.getTrackFormat(i)
                if (f.getString(MediaFormat.KEY_MIME)?.startsWith("audio/") == true) {
                    track = i; format = f; break
                }
            }
            if (track < 0 || format == null) return null
            extractor.selectTrack(track)
            val durationUs = if (format.containsKey(MediaFormat.KEY_DURATION))
                format.getLong(MediaFormat.KEY_DURATION) else 0L
            val startMs = startFor(durationUs / 1000)
            if (startMs > 0) {
                extractor.seekTo(startMs * 1000, MediaExtractor.SEEK_TO_CLOSEST_SYNC)
            }
            var firstUs = -1L

            val mime = format.getString(MediaFormat.KEY_MIME)!!
            codec = MediaCodec.createDecoderByType(mime)
            codec.configure(format, null, null, 0)
            codec.start()

            var sampleRate = format.getInteger(MediaFormat.KEY_SAMPLE_RATE)
            var channels = format.getInteger(MediaFormat.KEY_CHANNEL_COUNT)
            var floatPcm = false
            val frames = Frames(sampleRate * maxSeconds / hop + 16, hop)
            var limit = sampleRate.toLong() * maxSeconds
            val info = MediaCodec.BufferInfo()
            var inputDone = false
            var outputDone = false

            while (!outputDone && frames.samples < limit) {
                if (!inputDone) {
                    val inIndex = codec.dequeueInputBuffer(10_000)
                    if (inIndex >= 0) {
                        val buf = codec.getInputBuffer(inIndex)!!
                        val size = extractor.readSampleData(buf, 0)
                        if (size < 0) {
                            codec.queueInputBuffer(inIndex, 0, 0, 0, MediaCodec.BUFFER_FLAG_END_OF_STREAM)
                            inputDone = true
                        } else {
                            codec.queueInputBuffer(inIndex, 0, size, extractor.sampleTime, 0)
                            extractor.advance()
                        }
                    }
                }
                val outIndex = codec.dequeueOutputBuffer(info, 10_000)
                when {
                    outIndex == MediaCodec.INFO_OUTPUT_FORMAT_CHANGED -> {
                        val of = codec.outputFormat
                        sampleRate = of.getInteger(MediaFormat.KEY_SAMPLE_RATE)
                        channels = of.getInteger(MediaFormat.KEY_CHANNEL_COUNT)
                        floatPcm = of.containsKey(MediaFormat.KEY_PCM_ENCODING) &&
                            of.getInteger(MediaFormat.KEY_PCM_ENCODING) == AudioFormat.ENCODING_PCM_FLOAT
                        limit = sampleRate.toLong() * maxSeconds
                    }
                    outIndex >= 0 -> {
                        val out = codec.getOutputBuffer(outIndex)!!
                        if (firstUs < 0 && info.size > 0) firstUs = info.presentationTimeUs
                        out.position(info.offset)
                        out.limit(info.offset + info.size)
                        out.order(ByteOrder.LITTLE_ENDIAN)
                        if (floatPcm) {
                            val fb = out.asFloatBuffer()
                            while (fb.remaining() >= channels && frames.samples < limit) {
                                var s = 0f
                                for (c in 0 until channels) s += fb.get()
                                frames.add(s / channels)
                            }
                        } else {
                            val sb = out.asShortBuffer()
                            while (sb.remaining() >= channels && frames.samples < limit) {
                                var s = 0f
                                for (c in 0 until channels) s += sb.get() / 32768f
                                frames.add(s / channels)
                            }
                        }
                        codec.releaseOutputBuffer(outIndex, false)
                        if (info.flags and MediaCodec.BUFFER_FLAG_END_OF_STREAM != 0) outputDone = true
                    }
                }
            }
            if (frames.samples < sampleRate * 8L) return null // too little audio to judge
            return Decoded(frames, sampleRate, max(0L, firstUs) / 1000.0)
        } catch (e: Exception) {
            return null
        } finally {
            try { codec?.stop() } catch (_: Exception) {}
            try { codec?.release() } catch (_: Exception) {}
            extractor.release()
        }
    }

    /** Removes the slow trend, so sustained loud passages don't dominate. */
    private fun withoutTrend(onset: DoubleArray, w: Int): DoubleArray {
        val out = DoubleArray(onset.size)
        var run = 0.0
        for (f in onset.indices) {
            run += onset[f]
            if (f >= w) run -= onset[f - w]
            out[f] = max(0.0, onset[f] - run / min(f + 1, w))
        }
        return out
    }

    private fun measure(fr: Frames, sr: Int): Result {
        val n = fr.count
        // Onset envelope: positive change in log energy, full band + high band.
        val onset = DoubleArray(n)
        for (f in 1 until n) {
            onset[f] = max(0.0, fr.logE[f] - fr.logE[f - 1]) + max(0.0, fr.logHi[f] - fr.logHi[f - 1])
        }
        val detr = withoutTrend(onset, 16)

        val frameRate = sr.toDouble() / HOP
        fun ac(lag: Int): Double {
            if (lag < 1 || lag >= n / 2) return 0.0
            var acc = 0.0
            for (f in lag until n) acc += detr[f] * detr[f - lag]
            return acc / (n - lag)
        }
        val minLag = (frameRate * 60.0 / 200.0).toInt().coerceAtLeast(1)
        val maxLag = (frameRate * 60.0 / 60.0).toInt().coerceAtMost(n / 2 - 1)
        // Best score for each whole BPM after folding into 78–166.
        val byBpm = HashMap<Int, Double>()
        for (lag in minLag..maxLag) {
            // Comb: the true beat period also lines up at 2, 3 and 4 beats.
            val comb = ac(lag) + 0.5 * ac(2 * lag) + 0.33 * ac(3 * lag) + 0.25 * ac(4 * lag)
            var bpm = 60.0 * frameRate / lag
            // Prefer tempos near 110 BPM a little, as listeners do.
            val score = comb * exp(-0.5 * sq(log2(bpm / 110.0) / 0.6))
            while (bpm < 78) bpm *= 2
            while (bpm > 166) bpm /= 2
            val k = bpm.roundToInt()
            if (score > (byBpm[k] ?: 0.0)) byBpm[k] = score
        }
        val peaks = byBpm.entries
            .filter { (k, v) -> (-2..2).all { d -> d == 0 || v >= (byBpm[k + d] ?: 0.0) } }
            .sortedByDescending { it.value }
            .take(4)
        val best = peaks.firstOrNull()?.value ?: 0.0
        val candidates = if (best > 0)
            peaks.map { it.key.toDouble() to (Math.round(it.value / best * 100) / 100.0) }
        else emptyList()

        val rmsDb = 20 * log10(sqrt(fr.sumSq / fr.samples) + 1e-9)
        val loud = ((rmsDb + 14.0) / 6.0).coerceIn(0.0, 1.0) // -14..-8 dBFS
        val busy = ((detr.average() - 0.15) / 0.15).coerceIn(0.0, 1.0)
        val zcr = fr.crossings.toDouble() / fr.samples
        val bright = ((zcr - 0.09) / 0.13).coerceIn(0.0, 1.0)
        val energy = (0.4 * loud + 0.35 * busy + 0.25 * bright).coerceIn(0.0, 1.0)

        return Result(
            candidates.firstOrNull()?.first,
            candidates,
            Math.round(energy * 1000) / 1000.0,
            fr.samples.toDouble() / sr,
        )
    }

    private fun sq(v: Double) = v * v
    private fun log2(v: Double) = ln(v) / ln(2.0)
}
