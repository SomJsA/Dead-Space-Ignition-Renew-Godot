package com.hleig.godot.client;

import android.app.Activity;
import android.content.Intent;
import android.os.Bundle;
import android.util.Log;

public final class HostLaunchActivity extends Activity {
    @Override
    protected void onCreate(Bundle state) {
        super.onCreate(state);
        String rejection = HostSafety.rejection(this, getIntent());
        if (rejection != null) {
            HostSafety.stop(this, "boot_rejected", rejection);
            return;
        }
        Log.i(HostSafety.TAG, "boot_allowed");
        startActivity(new Intent(this, GodotClientActivity.class));
        finish();
    }
}
