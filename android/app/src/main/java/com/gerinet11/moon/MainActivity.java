package com.gerinet11.moon;

import android.os.Bundle;

import androidx.core.view.WindowCompat;
import androidx.core.view.WindowInsetsControllerCompat;

import com.getcapacitor.BridgeActivity;

public class MainActivity extends BridgeActivity {
    @Override
    public void onCreate(Bundle savedInstanceState) {
        registerPlugin(MoonSavePlugin.class);
        super.onCreate(savedInstanceState);
        aclararBarras();
    }

    @Override
    public void onResume() {
        super.onResume();
        aclararBarras();
    }

    // La app es oscura: la hora, la batería y la barra de abajo se muestran en blanco.
    private void aclararBarras() {
        WindowInsetsControllerCompat c = WindowCompat.getInsetsController(getWindow(), getWindow().getDecorView());
        c.setAppearanceLightStatusBars(false);
        c.setAppearanceLightNavigationBars(false);
    }
}
