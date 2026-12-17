package com.benjamindarko.monochrome

import android.app.ActivityManager
import android.content.Context
import androidx.annotation.NonNull
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import com.ryanheise.audioservice.AudioServiceFragmentActivity

class MainActivity : AudioServiceFragmentActivity() {
    private val CHANNEL = "com.benjamindarko.monochrome/system"

    override fun configureFlutterEngine(@NonNull flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, CHANNEL).setMethodCallHandler { call, result ->
            if (call.method == "clearAppData") {
                try {
                    val activityManager = getSystemService(Context.ACTIVITY_SERVICE) as ActivityManager
                    val success = activityManager.clearApplicationUserData()
                    result.success(success)
                } catch (e: Exception) {
                    result.error("FAILED", e.message, null)
                }
            } else {
                result.notImplemented()
            }
        }

        val vocalChannel = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "com.benjamindarko.monochrome/vocal_control")
        com.ryanheise.just_audio.AdvancedVocalRemoverProcessor.onChannelCount = { channels ->
            runOnUiThread {
                try { vocalChannel.invokeMethod("onChannelCount", channels) } catch (_: Exception) {}
            }
        }
        vocalChannel.setMethodCallHandler { call, result ->
            when (call.method) {
                "setVocalReduction" -> {
                    val factor = (call.argument<Number>("factor") ?: 0.0).toFloat()
                    com.ryanheise.just_audio.AdvancedVocalRemoverProcessor.broadcastVocalReduction(factor)
                    result.success(null)
                }
                "getVocalReduction" -> result.success(
                    com.ryanheise.just_audio.AdvancedVocalRemoverProcessor.currentVocalReduction().toDouble())
                else -> result.notImplemented()
            }
        }

        // Tempo and energy measurement runs one file at a time off the UI thread.
        val analysisExecutor = java.util.concurrent.Executors.newSingleThreadExecutor()
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "com.benjamindarko.monochrome/audio_features")
            .setMethodCallHandler { call, result ->
                if (call.method == "beatGrid") {
                    val file = call.argument<String>("path")
                    val bpm = call.argument<Number>("bpm")?.toDouble()
                    if (file == null || bpm == null) { result.success(null); return@setMethodCallHandler }
                    val startMs = call.argument<Number>("startMs")?.toLong() ?: 0L
                    val lengthMs = call.argument<Number>("lengthMs")?.toLong() ?: 40_000L
                    analysisExecutor.execute {
                        val g = AudioFeatureAnalyzer.beatGrid(file, startMs, lengthMs, bpm)
                        runOnUiThread {
                            result.success(g?.let {
                                mapOf("bpm" to it.bpm, "beatMs" to it.beatMs,
                                    "barMs" to it.barMs, "confidence" to it.confidence)
                            })
                        }
                    }
                    return@setMethodCallHandler
                }
                if (call.method != "analyze") { result.notImplemented(); return@setMethodCallHandler }
                val path = call.argument<String>("path")
                if (path == null) { result.success(null); return@setMethodCallHandler }
                analysisExecutor.execute {
                    val r = AudioFeatureAnalyzer.analyze(path)
                    runOnUiThread {
                        result.success(r?.let {
                            mapOf(
                                "bpm" to it.bpm,
                                "candidates" to it.candidates.map { c -> listOf(c.first, c.second) },
                                "energy" to it.energy,
                                "seconds" to it.seconds,
                            )
                        })
                    }
                }
            }

        StoryVideoChannel.register(
            MethodChannel(flutterEngine.dartExecutor.binaryMessenger,
                "com.benjamindarko.monochrome/story_video"), this)

        AudioOutputChannel.register(
            MethodChannel(flutterEngine.dartExecutor.binaryMessenger,
                "com.benjamindarko.monochrome/audio_output"), applicationContext)

        val eqChannel = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "com.benjamindarko.monochrome/equalizer_control")
        eqChannel.setMethodCallHandler { call, result ->
            if (call.method == "setEqualizerConfig") {
                val enabled = call.argument<Boolean>("enabled") ?: true
                val preamp = call.argument<Double>("preamp")?.toFloat() ?: 0.0f
                val bassBoost = call.argument<Double>("bassBoost")?.toFloat() ?: 0.0f
                val virtualizer = call.argument<Double>("virtualizer")?.toFloat() ?: 0.0f
                val limiterEnabled = call.argument<Boolean>("limiterEnabled") ?: true

                val rawGains = call.argument<List<Double>>("bandGains")
                val gains = FloatArray(16)
                if (rawGains != null) {
                    for (i in 0 until 16.coerceAtMost(rawGains.size)) {
                        gains[i] = rawGains[i].toFloat()
                    }
                }

                com.ryanheise.just_audio.AdvancedEqualizerProcessor.broadcastConfig(
                    enabled = enabled,
                    gains = gains,
                    preamp = preamp,
                    bass = bassBoost,
                    virtualizer = virtualizer,
                    limiter = limiterEnabled
                )
                result.success(null)
            } else {
                result.notImplemented()
            }
        }
    }
}
