#!/bin/bash
# Instala Moon en el Android de prueba, la abre y deja capturas en el registro (en base64, entre marcas).
APK="$1"
adb install -r "$APK" || exit 1
adb shell am start -n com.gerinet11.moon/.MainActivity
sleep 15
foto() { adb exec-out screencap -p > "/tmp/$1.png"; echo "MOONCAPTURA $1 BEGIN"; base64 -w0 "/tmp/$1.png"; echo; echo "MOONCAPTURA $1 END"; }
foto inicio
adb shell dumpsys activity activities | grep -E "mResumedActivity|topResumedActivity" | head -2
adb logcat -d | grep -E "Capacitor|chromium|AndroidRuntime|FATAL" | tail -40
# Sale y vuelve a abrirla, para ver que se recupera bien
adb shell input keyevent KEYCODE_BACK; sleep 1
adb shell am start -n com.gerinet11.moon/.MainActivity; sleep 4
foto despues
exit 0
