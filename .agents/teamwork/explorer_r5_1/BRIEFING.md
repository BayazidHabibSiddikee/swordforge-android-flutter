# BRIEFING — 2026-09-25T09:35:00Z

## Mission
Investigate and map out the deprecation of premium/subscription user logic across SwordFM Android, ensuring all feature access gates transition exclusively to points deduction (R5).

## 🔒 My Identity
- Archetype: explorer
- Roles: Read-only investigation, code search, synthesis, handoff report
- Working directory: /home/sword/Documents/android/SwordFM_Android_V1/.agents/teamwork/explorer_r5_1
- Original parent: 7f0e6c51-c2f9-4335-b895-af195eb6a488
- Milestone: R5 Premium Logic Deprecation

## 🔒 Key Constraints
- Read-only investigation — do NOT implement changes directly to app code
- Must identify every reference to `isPremium`, `premium`, `subscription`, `PremiumGate`, `PurchaseService`, `PointsService`
- Trace how points deduction operates
- Provide concrete, file-by-file, line-by-line recommendations

## Current Parent
- Conversation ID: 7f0e6c51-c2f9-4335-b895-af195eb6a488
- Updated: 2026-09-25T09:27:35Z

## Investigation State
- **Explored paths**: `lib/widgets/premium_gate.dart`, `lib/screens/settings_screen.dart`, `lib/services/entitlement_service.dart`, `lib/services/points_service.dart`, `lib/screens/earn_points_screen.dart`, `lib/widgets/convert_dialog.dart`, `lib/widgets/file_browser.dart`, `lib/screens/pdf_merge_split_screen.dart`, `lib/screens/cloud_browser_screen.dart`, `lib/screens/auth_screen.dart`, `lib/screens/help_screen.dart`, `lib/services/donation_service.dart`
- **Key findings**:
  1. `isPremium` is only checked in `PremiumGate` (line 24) and `SettingsScreen` (lines 42, 97, 133, 195-203, 529, 576, 620, 632).
  2. `PremiumGate` exists solely to block features if `!ent.isPremium`, but is not actively wrapping any widgets yet in production. Deprecating it by returning `child` unconditionally will prevent any future gating.
  3. `SettingsScreen` has extensive UI branching on `_isPremium` ("Get Premium" vs "Premium Unlocked", gold avatar/badge, "Support / Premium" button).
  4. Features already have a functioning points economy in `PointsService`: viewing (-0.5), archive extraction (-2), merge/split (-7), conversion (-10), cloud API (-20), and points can be earned (+2, +11, +10,000 for donation/coffee, +200 monthly).
  5. Recommended refactoring removes `_isPremium` gating entirely from UI and gates, updates text to reflect points grants on donation, and unifies all feature gating under `PointsService`.
- **Unexplored areas**: None. Entire codebase scanned.

## Key Decisions Made
- `PremiumGate`: mark `@Deprecated`, return `child` unconditionally in `build()`.
- `SettingsScreen`: remove `_isPremium` state, remove premium badge/status, replace "Premium" section with "Support & Points" or "Donations".
- `DonationService`: update text to explain donation grants +10,000 points.
- `AuthScreen` & `HelpScreen`: clean up copy referring to "premium entitlements".

## Artifact Index
- DISPATCH.md — Dispatch log
- BRIEFING.md — Persistent context
- progress.md — Heartbeat and status
- handoff.md — Final investigation report
