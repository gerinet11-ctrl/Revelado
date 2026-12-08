package com.gerinet11.moon;

import android.os.Bundle;

import androidx.activity.OnBackPressedCallback;

import com.getcapacitor.BridgeActivity;

public class MainActivity extends BridgeActivity {
    @Override
    public void onCreate(Bundle savedInstanceState) {
        registerPlugin(MoonSavePlugin.class);
        super.onCreate(savedInstanceState);
        // Botón «atrás»: primero cierra lo que esté abierto en Moon (ventana, editor); en el menú principal, la app pasa
        // a segundo plano sin cerrarse (así no se pierde nada).
        getOnBackPressedDispatcher().addCallback(this, new OnBackPressedCallback(true) {
            @Override
            public void handleOnBackPressed() {
                if (getBridge() == null || getBridge().getWebView() == null) { moveTaskToBack(true); return; }
                getBridge().getWebView().evaluateJavascript(
                    "(window.__moonAtras && window.__moonAtras()) ? 1 : 0",
                    v -> { if (!"1".equals(v)) moveTaskToBack(true); });
            }
        });
    }
}
