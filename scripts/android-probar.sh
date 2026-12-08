#!/bin/bash
# Instala Moon en el Android de prueba, la abre y deja capturas en el registro (en base64, entre marcas).
APK="$1"
adb install -r "$APK" || exit 1
adb logcat -c
adb shell am start -W -n com.gerinet11.moon/.MainActivity
foto() { adb exec-out screencap -p > "/tmp/$1.png"; echo "MOONCAPTURA $1 BEGIN"; base64 -w0 "/tmp/$1.png"; echo; echo "MOONCAPTURA $1 END"; }
sleep 25; foto inicio
sleep 35; foto despues
adb shell dumpsys activity activities | grep -E "topResumedActivity" | head -1
echo "--- consola de la página ---"
adb logcat -d -s "Capacitor/Console:*" "Capacitor:*" "chromium:*" "AndroidRuntime:*" | tail -80
exit 0
