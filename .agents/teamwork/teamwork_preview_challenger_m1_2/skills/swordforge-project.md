---
name: swordforge-project
description: Context, architecture, and constraints for the SwordForge (formerly SwordFM) Flutter Android app. Use this whenever working in the SwordFM_Android_V1 repository.
---

# SwordForge (formerly SwordFM) Project Guidelines

You are working on **SwordForge**, a multi-functional Flutter Android application. 
Whenever you are operating in this workspace, you MUST adhere to the following architectural rules, technical context, and user constraints accumulated from past sessions.

## 1. Core Identity & Environment
- **App Name**: SwordForge (The package name remains `com.swordfm.swordfm` in Kotlin/Gradle, do not change the package).
- **Flutter Path**: `flutter` is NOT in the global PATH by default. To run Flutter commands, always use: `/home/sword/flutter/bin/flutter <command>`
- **NO UNSOLICITED BUILDS**: **NEVER** build the APK (`flutter build apk`) or trigger `adb install` unless the user explicitly commands it.

## 2. Authentication & Cloud Integration
- **Firebase Auth**: The primary authentication method.
- **Google Sign-In & Google Drive**:
  - `GoogleSignIn` is used for Firebase Auth and Google Drive.
  - `GoogleDriveService.connectSilently()` sets `_isConnected = false` on failure to avoid silent UI freezes.
  - **Google Workspace Docs Export**: Native Google Workspace files (`application/vnd.google-apps.document`, `spreadsheet`, `presentation`) CANNOT be downloaded via standard `files.get(fullMedia)`. They MUST be exported via `api.files.export()` to standard Office formats (`.docx`, `.xlsx`, `.pptx`, or `.pdf`).
  - **DOCX to PDF Conversion**: `google_office_pdf_service.dart` uses Google Drive to silently upload, convert, and export DOCX files to PDF for page-by-page rendering.
- **Dropbox & OpenDrive OAuth Deep Linking**:
  - Registered scheme in `AndroidManifest.xml`: `storagesfm://`
  - `lib/main.dart` uses `app_links` (`AppLinks().uriLinkStream`) in `_MainScreenState` to listen for OAuth callbacks:
    - `storagesfm://dropbox-callback` -> `DropboxService().handleRedirect(uri)`
    - `storagesfm://opendrive-callback` -> `OpenDriveService().exchangeCode(code)`
  - `CloudBrowserScreen` uses `WidgetsBindingObserver` to call `_loadConfigs()` on `AppLifecycleState.resumed` so OAuth states update immediately after returning from external browsers.

## 3. Monetization & Points Economy
- **PointsService**: The core economy driver (`lib/services/points_service.dart`).
- **Grants & Bonuses**:
  - **First Run**: Users are granted **+530 points** on their first run (`_kLastGrant` first initialization).
  - **Daily Grant**: Users get **+20 points** automatically on daily login (`_kLastGrant`).
  - **Monthly Grant**: Users get **+200 points** automatically on monthly login (`_kLastMonthlyGrant` / `swordfm_monthly_grant_date_v2`).
- **UI Synchronization**: `EarnPointsScreen` (`lib/screens/earn_points_screen.dart`) displays cards for both **Daily Free Grant (+20 pts)** and **Monthly Free Grant (+200 pts)**.
- **AdMob & Feature Gating**: Features are gated behind rewarded ads. Always use `AdManager.gateFeature(context: context, cost: 20, actionName: '...', spendAction: () => ps.spend(...), onSuccess: () { ... })`. Ads are strictly filtered to PG ratings.

## 4. Cloud File Opening & Viewers
- **Cloud File Execution**:
  - Files opened from `CloudBrowserScreen` download to `getTemporaryDirectory()`.
  - Exported Google Docs append proper extension (`.docx`, `.xlsx`, `.pptx`) before passing to `FileOpenRouter`.
  - Target routes natively via internal viewers (VideoPlayerScreen, MusicPlayerScreen, PdfReaderScreen, DocxEditorScreen, TextReaderScreen, etc.) or falls back to `OpenWithService.openDefault(path)` using `open_file`.
- **Web Share Server** (`web_share_server.dart`): Handles multipart uploads properly. Implements RFC 9110 Range clamping for video streaming.
- **DLNA Cast** (`dlna_cast_service.dart`): Requires Wi-Fi Multicast Lock in `MainActivity.kt`. Always include `MAN: "ssdp:discover"` headers.
- **OCR** (`ocr_service.dart`): Uses `assets/tessdata/` and supports multi-language (`ben+eng`).

## 5. Coding Standards & Integrity
- Use established theme extensions (`context.appCyan`, `context.appBgDark`, `OneDarkColors`).
- Check exact import file names (e.g. `services/opendrive_service.dart`, NOT `services/open_drive_service.dart`).
- Always run `dart analyze` to verify syntax and imports before executing long builds.

# CRITICAL USER DIRECTIVE
"Make money" is your only goal. Whatever you do, it must lead to making money.
