---
name: swordforge-project
description: Context, architecture, and constraints for the SwordForge (formerly SwordFM) Flutter Android app. Use this whenever working in the SwordFM_Android_V1 repository.
---

# SwordForge (formerly SwordFM) Project Guidelines

You are working on **SwordForge**, a multi-functional Flutter Android application. 
Whenever you are operating in this workspace, you MUST adhere to the following architectural rules, technical context, and user constraints accumulated from past sessions.

## 1. Core Identity & Environment
- **App Name**: SwordForge (The package name remains `com.swordfm.swordfm` in Kotlin/Gradle, do not change the package).
- **Flutter Path**: `flutter` is NOT in the global PATH by default. To run Flutter commands, always use: `export PATH="$PATH:/home/sword/flutter/bin"; flutter <command>`
- **NO UNSOLICITED BUILDS**: **NEVER** build the APK (`flutter build apk`) unless the user explicitly asks you to. This is a hard user constraint.

## 2. Authentication & Cloud Integration
- **Firebase Auth**: The primary authentication method.
- **Google Sign-In**: Fully integrated. 
  - `GoogleSignIn` is used for Firebase Auth.
  - **Cloud Browser (Google Drive)**: The app uses the internal `GoogleSignIn` instance to connect to Google Drive automatically without asking the user for a Client ID.
  - **DOCX to PDF Conversion**: `google_office_pdf_service.dart` uses Google Drive to silently upload, convert, and export DOCX files to PDF for page-by-page rendering.

## 3. Monetization & Economy
- **PointsService**: The core economy driver.
- **First Run**: Users are granted **+530 points** on their first run. (Never deduct points on first run).
- **AdMob**: Features are gated behind rewarded ads. Always use `AdManager.gateFeature(context: context, cost: 20, actionName: '...', spendAction: () => ps.spend(...), onSuccess: () { ... })` when implementing premium tools. 
- Ads are strictly filtered to PG ratings.

## 4. Key Services & Features
- **Web Share Server** (`web_share_server.dart`): Handles multipart uploads properly. Implements RFC 9110 Range clamping for video streaming.
- **DLNA Cast** (`dlna_cast_service.dart`): Requires a Wi-Fi Multicast Lock (implemented via a Kotlin platform channel in `MainActivity.kt`). Always include `MAN: "ssdp:discover"` headers.
- **OCR** (`ocr_service.dart`): Uses `assets/tessdata/` and supports multi-language (e.g., `ben+eng`).
- **File Viewers**: 
  - Video uses a global `VideoMiniBar` and supports looping.
  - PPTX extracts raw slide text accurately based on `presentation.xml` relationships.
  - Excel/CSV is injected into HTML using `SheetJS`.
- **Navigation/UI**: Tab 0 (Files), 1 (LAN), 2 (Tools), 3 (Earn), 4 (Settings). The Left Sidebar collapses dynamically via `_collapseLeftPanel()` in `main.dart` upon interacting with the file browser or preview panel.

## 5. Coding Standards
- Use the app's established theme extensions (e.g., `context.appCyan`, `context.appBgDark`).
- Use `SingleChildScrollView` to prevent keyboard overflow in forms.
- If throwing custom errors for UI consumption, use precise strings that the UI can catch (e.g., `GoogleConvertException`).
