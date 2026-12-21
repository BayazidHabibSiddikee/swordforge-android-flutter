#!/bin/bash
echo "Waiting for flutter build to finish..."
while pgrep -f "flutter build apk" > /dev/null; do
  sleep 2
done
echo "Build finished! Installing..."
adb -s 151813861E001271 install -r build/app/outputs/flutter-apk/app-debug.apk
echo "Launching app..."
adb -s 151813861E001271 shell am start -n com.sword.swordforge/com.sword.swordforge.MainActivity
