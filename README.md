# SwordForge
**Command Your Data.**

SwordForge is the ultimate all-in-one file command center for Android. It goes beyond a simple file manager by unifying powerful tools for media, productivity, cloud storage, and network sharing into a single, seamless experience. Whether you're managing local storage, streaming media from a server, or scanning physical documents, SwordForge gives you absolute control over your digital life. 

Your files stay on your device, but your capabilities are limitless.

### 🌟 Core Capabilities

**🗂️ Advanced File Management**
* **Total Control:** Browse, search, organize, and securely manage your internal storage and SD cards.
* **Storage Analysis:** Instantly visualize your disk usage to hunt down large files and reclaim space.
* **Smart Trash & Recovery:** Never lose a file accidentally with a built-in safety net.
* **Batch Operations & Automation:** Handle complex file tasks with ease.

**☁️ Unified Network & Cloud Hub**
* **Cloud Drives:** Seamlessly connect and manage your Google Drive and other cloud accounts directly within the app.
* **LAN Sharing:** Effortlessly share files across your local Wi-Fi network without cables or complex setups.
* **Network Servers:** Full support for FTP and WebDAV protocols to manage your remote servers directly from your pocket.

**📄 Pro-Level Document Suite**
* **Universal Readers:** Natively open and view PDFs, DOCX, Spreadsheets, PPTX presentations, EPUBs, and CBZ comic books without needing third-party apps.
* **Document Scanner:** Powered by Google ML Kit to digitize physical documents, receipts, and notes into high-quality PDFs or images.
* **Intelligent OCR:** Extract text directly from images and scanned documents instantly.
* **Notepad:** A clean, built-in text editor for quick notes and code adjustments.

**🎵 Premium Media Center**
* **Universal Video Player:** Play almost any video format with a hardware-accelerated viewer. 
* **Background Audio:** Listen to your music, podcasts, or audiobooks while the app is in the background or your screen is locked. 
* **Media Casting:** Cast your videos and music to supported external screens and speakers.
* **Image Gallery:** Fast, responsive photo and image viewer.

### 🛡️ Privacy & Architecture First
* **On-Device By Default:** Your files never leave your device unless you explicitly sync or share them. 
* **Secure Authentication:** Create an account to enable cloud sync and backup, backed by industry-standard security.
* **Dynamic Theme Engine:** A gorgeous UI that adapts to your system colors (Material You) with Dark and Cream mode support.

---

## 🛠️ Build & Setup

### Prerequisites
- Flutter SDK 3.12+ (stable channel)
- Android SDK (API 21+ / minSdkVersion 24)
- Java 17+

### Run the App
```bash
# Install dependencies
flutter pub get

# Run on connected device
flutter run

# Build release APK
flutter build apk --release
```

### Firebase & Google Sign-In

`android/app/google-services.json` must match the app id in
`android/app/build.gradle.kts` (`com.sword.swordforge`). Email/password
sign-up works with that file alone.

Google Sign-In additionally requires the signing certificate of the installed
APK to be registered on the Firebase Android app, otherwise Play services
answers `ApiException: 10` (DEVELOPER_ERROR). These fingerprints are registered
on project `swordfm-d6df0`:

| Build | Keystore | SHA-1 |
|---|---|---|
| debug | `~/.android/debug.keystore` | `07:00:BB:70:AB:A9:99:8E:EA:36:51:55:41:91:C8:C2:F3:C6:81:8C` |
| release | `~/keystores/swordfm-release.p12` | `2D:D0:C8:0D:49:24:1B:11:77:F2:8E:FA:23:4F:CB:5B:0E:09:77:81` |

(Both SHA-256s are registered too, plus the `42d2c357…` certificate the Play
Console signs with. Inspect them with `./gradlew signingReport`, or list the
registered set with
`curl -H "Authorization: Bearer $(gcloud auth print-access-token)" https://firebase.googleapis.com/v1beta1/projects/swordfm-d6df0/androidApps/<APP_ID>/sha`.)

Signing with a different key means Google Sign-In will fail again until that key
is added — Console → Project settings → **Your apps** (Android) → *Add
fingerprint*. Re-downloading `google-services.json` afterwards is optional: the
OAuth client ids do not change, only the informational `certificate_hash`.
Keep the **Google** provider enabled under *Authentication → Sign-in method*.
Note that Play services caches the OAuth config, so after registering a new
fingerprint the account chooser can take a few minutes (or a reinstall and
restart) to appear.

## 📄 License
MIT
