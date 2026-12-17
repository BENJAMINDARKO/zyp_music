package com.benjamindarko.monochrome

import android.content.Context
import android.content.Intent
import android.media.AudioDeviceCallback
import android.media.AudioDeviceInfo
import android.media.AudioManager
import android.media.MediaRouter2
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.provider.Settings
import io.flutter.plugin.common.MethodChannel
import com.ryanheise.just_audio.PreferredOutput

/**
 * Lets the app send its sound to a chosen output (phone speaker, wired,
 * USB, Bluetooth) and opens Android's own output switcher for what the app
 * can't do itself, such as connecting a Bluetooth device.
 */
object AudioOutputChannel {
    private val playable = setOf(
        AudioDeviceInfo.TYPE_BUILTIN_SPEAKER,
        AudioDeviceInfo.TYPE_WIRED_HEADSET,
        AudioDeviceInfo.TYPE_WIRED_HEADPHONES,
        AudioDeviceInfo.TYPE_USB_HEADSET,
        AudioDeviceInfo.TYPE_USB_DEVICE,
        AudioDeviceInfo.TYPE_BLUETOOTH_A2DP,
        AudioDeviceInfo.TYPE_HDMI,
        AudioDeviceInfo.TYPE_LINE_ANALOG,
        AudioDeviceInfo.TYPE_LINE_DIGITAL,
        AudioDeviceInfo.TYPE_AUX_LINE,
    ) + (if (Build.VERSION.SDK_INT >= 31) setOf(
        AudioDeviceInfo.TYPE_BLE_HEADSET,
        AudioDeviceInfo.TYPE_BLE_SPEAKER,
    ) else emptySet())

    private var callback: AudioDeviceCallback? = null

    fun register(channel: MethodChannel, context: Context) {
        val audio = context.getSystemService(Context.AUDIO_SERVICE) as AudioManager
        val main = Handler(Looper.getMainLooper())

        fun outputs() = audio.getDevices(AudioManager.GET_DEVICES_OUTPUTS)
            .filter { it.type in playable }
            // A Bluetooth headset shows up once per profile; keep one entry each.
            .distinctBy { if (it.type == AudioDeviceInfo.TYPE_BUILTIN_SPEAKER) "speaker" else "${it.type}:${it.address}" }

        callback?.let { audio.unregisterAudioDeviceCallback(it) }
        val watcher = object : AudioDeviceCallback() {
            override fun onAudioDevicesRemoved(removed: Array<out AudioDeviceInfo>) {
                val chosen = PreferredOutput.get()
                if (chosen != null && removed.any { it.id == chosen.id }) {
                    // The chosen output went away: let Android pick again.
                    PreferredOutput.set(null)
                }
                channel.invokeMethod("changed", null)
            }

            override fun onAudioDevicesAdded(added: Array<out AudioDeviceInfo>) {
                channel.invokeMethod("changed", null)
            }
        }
        callback = watcher
        audio.registerAudioDeviceCallback(watcher, main)

        channel.setMethodCallHandler { call, result ->
            when (call.method) {
                "list" -> {
                    val chosen = PreferredOutput.get()
                    result.success(mapOf(
                        "chosen" to chosen?.id,
                        "outputs" to outputs().map {
                            mapOf(
                                "id" to it.id,
                                "type" to kind(it.type),
                                "name" to it.productName?.toString().orEmpty(),
                            )
                        },
                    ))
                }
                "select" -> {
                    val id = call.argument<Int>("id")
                    val device = id?.let { want -> outputs().firstOrNull { it.id == want } }
                    if (id != null && device == null) {
                        result.success(false)
                    } else {
                        PreferredOutput.set(device)
                        result.success(true)
                    }
                }
                "openSystemSwitcher" -> result.success(openSwitcher(context))
                else -> result.notImplemented()
            }
        }
    }

    private fun kind(type: Int): String = when (type) {
        AudioDeviceInfo.TYPE_BUILTIN_SPEAKER -> "speaker"
        AudioDeviceInfo.TYPE_WIRED_HEADSET,
        AudioDeviceInfo.TYPE_WIRED_HEADPHONES -> "wired"
        AudioDeviceInfo.TYPE_USB_HEADSET,
        AudioDeviceInfo.TYPE_USB_DEVICE -> "usb"
        AudioDeviceInfo.TYPE_HDMI -> "hdmi"
        AudioDeviceInfo.TYPE_LINE_ANALOG,
        AudioDeviceInfo.TYPE_LINE_DIGITAL,
        AudioDeviceInfo.TYPE_AUX_LINE -> "line"
        else -> "bluetooth"
    }

    /** Android's media output panel; Bluetooth settings where there is none. */
    private fun openSwitcher(context: Context): Boolean {
        if (Build.VERSION.SDK_INT >= 34) {
            try {
                if (MediaRouter2.getInstance(context).showSystemOutputSwitcher()) return true
            } catch (_: Exception) {}
        }
        if (Build.VERSION.SDK_INT >= 31) {
            try {
                context.sendBroadcast(Intent("com.android.systemui.action.LAUNCH_MEDIA_OUTPUT_DIALOG")
                    .setPackage("com.android.systemui")
                    .putExtra("package_name", context.packageName))
                return true
            } catch (_: Exception) {}
        }
        return try {
            context.startActivity(Intent(Settings.ACTION_BLUETOOTH_SETTINGS)
                .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK))
            true
        } catch (_: Exception) {
            false
        }
    }
}
