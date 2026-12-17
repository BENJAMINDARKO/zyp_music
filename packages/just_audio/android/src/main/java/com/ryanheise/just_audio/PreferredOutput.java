package com.ryanheise.just_audio;

import android.media.AudioDeviceInfo;

/**
 * The output the user picked in the app (null: let Android choose). Kept apart
 * from AudioPlayer so the app module can call it without media3 on its classpath.
 * Main thread only.
 */
public final class PreferredOutput {
    interface Listener {
        void onChanged(AudioDeviceInfo device);
    }

    private static AudioDeviceInfo device;
    private static Listener listener;

    private PreferredOutput() {}

    public static AudioDeviceInfo get() {
        return device;
    }

    /** Routes every player to [newDevice], or back to Android's choice if null. */
    public static void set(AudioDeviceInfo newDevice) {
        device = newDevice;
        if (listener != null) listener.onChanged(newDevice);
    }

    static void setListener(Listener l) {
        listener = l;
    }
}
