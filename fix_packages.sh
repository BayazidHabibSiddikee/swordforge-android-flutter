#!/bin/bash
find android/app/src -type f -name "*.kt" -o -name "*.java" | while read file; do
    sed -i 's/package com.swordfm.swordfm/package com.sword.swordforge/g' "$file"
    sed -i 's/com.swordfm.swordfm/com.sword.swordforge/g' "$file"
done
sed -i 's/com.swordfm.swordfm/com.sword.swordforge/g' android/app/proguard-rules.pro
sed -i 's/com.swordfm.swordfm/com.sword.swordforge/g' android/app/src/main/AndroidManifest.xml
mkdir -p android/app/src/main/kotlin/com/sword/swordforge
mkdir -p android/app/src/test/java/com/sword/swordforge
mv android/app/src/main/kotlin/com/swordfm/swordfm/* android/app/src/main/kotlin/com/sword/swordforge/ 2>/dev/null
mv android/app/src/test/java/com/swordfm/swordfm/* android/app/src/test/java/com/sword/swordforge/ 2>/dev/null
rm -rf android/app/src/main/kotlin/com/swordfm
rm -rf android/app/src/test/java/com/swordfm
