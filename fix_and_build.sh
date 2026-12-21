#!/bin/bash
/home/sword/flutter/bin/flutter build apk --debug
adb -s 151813861E001271 install -r build/app/outputs/flutter-apk/app-debug.apk
adb -s 151813861E001271 shell am start -n com.sword.swordforge/com.sword.swordforge.MainActivity
