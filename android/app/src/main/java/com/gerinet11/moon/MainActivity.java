package com.gerinet11.moon;

import android.os.Bundle;
import com.getcapacitor.BridgeActivity;

/** Moon en Android: la misma página que en el iPhone, con el complemento para guardar en la galería. */
public class MainActivity extends BridgeActivity {
    @Override
    public void onCreate(Bundle savedInstanceState) {
        registerPlugin(MoonSavePlugin.class);
        super.onCreate(savedInstanceState);
    }
}
