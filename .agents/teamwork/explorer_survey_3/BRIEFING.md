# BRIEFING — 2026-09-25T03:46:00Z

## Mission
Perform an in-depth audit of R3: Security, Permissions & Safe File Handling across SwordFM_Android_V1.

## 🔒 My Identity
- Archetype: explorer
- Roles: Security & Storage Explorer, Read-only investigation, Synthesis
- Working directory: /home/sword/Documents/android/SwordFM_Android_V1/.agents/teamwork/explorer_survey_3
- Original parent: d777e613-60e6-4fd1-9cb0-2465b06309f9
- Milestone: survey_r3

## 🔒 Key Constraints
- Read-only investigation — do NOT implement
- Deliver comprehensive survey_r3_report.md and handoff.md
- Document exact file paths, line numbers, flaws, concrete fixes, and programmatic/logical proofs across Android API levels

## Current Parent
- Conversation ID: d777e613-60e6-4fd1-9cb0-2465b06309f9
- Updated: 2026-09-25T03:36:28Z

## Investigation State
- **Explored paths**:
  - `android/app/build.gradle.kts`, `android/app/src/main/AndroidManifest.xml`, `android/app/src/main/res/xml/file_paths.xml`
  - `android/app/src/main/kotlin/com/swordfm/swordfm/`: `MainActivity.kt`, `SafBridge.kt`, `BluetoothShareService.kt`, `SwordFmWidgetProvider.kt`, `VideoActionReceiver.kt`, `VideoForegroundService.kt`
  - `lib/utils/`: `app_paths.dart`, `safe_file_writer.dart`, `file_utils.dart`, `constants.dart`
  - `lib/services/`: `bt_permissions.dart`, `saf_service.dart`, `doc_converter.dart`, `web_share_server.dart`, `ftp_server_service.dart`, `dropbox_service.dart`, `file_open_router.dart`
  - `lib/screens/`: `text_reader_screen.dart`, `video_player_screen.dart`, `bluetooth_screen.dart`, `recent_files_screen.dart`, `saf_browser_screen.dart`
- **Key findings**:
  - 13 specific vulnerabilities and architectural flaws categorized into Security, Storage, Permissions, and Architecture.
  - Critical path traversal in external intent file caching (`MainActivity.kt:288-290`) and Bluetooth file receiving (`MainActivity.kt:945-950`).
  - Arbitrary private file disclosure via browsable deep link (`swordfm://open?path=...`).
  - Android 13+ granular media permission omission; Android 10 scoped storage breakage; Android <= 11 Bluetooth breakage.
  - FileProvider crash on fallback internal documents path.
  - Non-existent `com.dropbox.core.android.AuthActivity` declared in manifest.
- **Unexplored areas**: None within the R3 scope.

## Key Decisions Made
- Fully documented all 13 findings with verbatim code quotes, logical proofs across Android versions, and concrete fixes in `survey_r3_report.md` and `handoff.md`.

## Artifact Index
- DISPATCH.md — Dispatch log
- BRIEFING.md — Persistent working memory
- progress.md — Liveness heartbeat
- survey_r3_report.md — Comprehensive R3 Security & Storage audit report
- handoff.md — 5-component handoff report
