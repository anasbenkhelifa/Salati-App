# CLAUDE.md

This file provides guidance to Claude Code (claude.ai/code) when working with code in this repository.

## Commands

```bash
# Run on a connected device or emulator
flutter run

# Build release APK — arm64 split (~29MB). A plain `flutter build apk` ships
# all 3 CPU ABIs in one ~74MB universal APK; each device needs only one.
flutter build apk --release --split-per-abi --obfuscate --split-debug-info=build/debug-symbols
# Play Store upload (Google delivers a ~25MB per-device slice). SALATI_STORE=play
# drops REQUEST_INSTALL_PACKAGES (Play forbids self-updating outside Play):
SALATI_STORE=play flutter build appbundle --release --obfuscate --split-debug-info=build/debug-symbols

# Lint / static analysis
flutter analyze

# Run all tests
flutter test

# Run a single test file
flutter test test/services_test.dart

# Generate app icons (after changing assets/icon_source/)
flutter pub run flutter_launcher_icons
```

## Architecture

**Salati** is a Flutter Android app (v3.0+) for Islamic prayer times. It supports Arabic, English, and French with full RTL/LTR switching.

### Layer structure (`lib/`)

| Layer | Path | Responsibility |
|---|---|---|
| Core | `lib/core/` | Localization, theme, tour, constants |
| Data | `lib/data/` | Services and models — prayer calc, notifications, location, adhan audio |
| Domain | `lib/domain/providers/` | ChangeNotifier singletons exposed to UI |
| Presentation | `lib/presentation/` | Screens and widgets |
| Native Android | `android/.../AdhanForegroundService.kt` | Standalone Kotlin service for live countdown notification and adhan playback |

### State management

All state goes through **singleton `ChangeNotifier` providers** (not `Provider.of` constructors). The root singleton is `PrayerTimesApiProvider.instance`, passed into the widget tree via `ChangeNotifierProvider.value`. Access pattern:
```dart
// Listening (rebuilds on change)
context.watch<PrayerTimesApiProvider>()
// One-time read
PrayerTimesApiProvider.instance
```

Other singletons follow the same `ClassName.instance` pattern: `AppThemeProvider.instance`, `NotificationManager.instance`, `QiblaProvider.instance`.

### Navigation

`AppShell` hosts a horizontal `PageView` with four pages (in order):
- `0` — QiblaScreen
- `1` — HomeScreen (default on launch)
- `2` — PrayerTimesScreen
- `3` — SettingsScreen

A `FloatingNavBar` syncs with the `PageController`. Pages are wrapped in `_KeepAlivePage` to preserve state on swipe.

### Glassmorphism rendering

There is NO screen-wide `BackdropFilter`. The frosted look is achieved without per-frame blur:
- **LivingBackground** (`lib/presentation/widgets/living_background.dart`): animated rosette pattern + auroras. The pattern's softening blur is *baked* into a cached `ui.Image` (re-baked only on size/theme change); ambient repaints are throttled to ~30fps.
- **Content layer**: `PageView` slides over the background. `GlassStyle(isBlurLayer: false)` signals glass widgets inside to skip their own blur — glass cards are just translucent fills + gradient borders over the already-soft background.
- The Special theme's static pattern image is blurred once via `ImageFiltered` (raster-cached), not `BackdropFilter`.

Never add a `BackdropFilter` anywhere that sits above `LivingBackground` in long-lived UI — the background animates every frame, so the blur would recompute continuously (this caused real lag in sheets before). Small, short-lived blurs in modal overlays/tooltips are acceptable.

### Localization

All UI strings live in `lib/core/localization/strings.dart` as a nested map `{ 'ar': {...}, 'en': {...}, 'fr': {...} }`.

Use the `t(context, 'key')` helper everywhere. Never hardcode display strings.

```dart
Text(t(context, 'fajr'))
```

All numbers shown in the UI must be passed through `westernDigits(string)` from `lib/core/localization/western_digits.dart` — this enforces Western (0-9) digits even when the locale is Arabic.

### Theme

`AppTheme` (in `lib/core/theme/app_theme.dart`) defines static color constants for five themes: Night, Light, Islamic (blue), Islamic Green, and Special. Use `AppTheme.currentXxx` accessors (e.g., `AppTheme.currentTextPrimary`, `AppTheme.currentSurface`) — never reference theme-specific colors directly in widgets.

### Prayer time calculation

Prayer times are calculated **entirely offline** using the `adhan` Dart package. `PrayerTimesApiService` wraps it and returns `AlAdhanResponse` (the model uses "AlAdhan" naming as a historical artifact — there is no actual network API call). Results are cached in `SharedPreferences` via `PrayerTimesCacheService`.

- Prayers are computed as **UTC instants** and each one is converted to the location's timezone on its own (correct on DST-change days). `AlAdhanTimings` carries both display strings (`fajr` = "HH:mm" wall clock at the location) and absolute instants (`fajrMs`…`ishaMs`, `nextFajrMs`).
- **Never parse "HH:mm" onto today** for logic. Use `PrayerSchedule` (`lib/data/services/prayer_schedule.dart`, or `PrayerTimesApiProvider.instance.schedule`) for next prayer / countdown / "has passed" — it handles Isha after midnight, DST and device-vs-location timezone.
- Above 48° latitude an angle-based high-latitude rule is applied; polar day/night falls back to the nearest computable latitude.
- `cached_prayer_times_by_date` holds ~180 days (from yesterday) built on a background isolate (`computePrayerTimesByDateInBackground`).
- Country → method / Asr school defaults live in `PrayerMethodResolver`; they apply only while the user hasn't chosen manually (`isManualMethod`, `isManualMadhab`).

### Android native layer

- `AdhanAlarmScheduler.scheduleUpcoming()` keeps ONE alarm per prayer armed for its next occurrence (chosen from yesterday/today/tomorrow instants), plus pre-adhan reminders, the midnight refresh and the dynamic-window alarm. It is idempotent — call it from every entry point. Alarms go through `setAlarmSafely()` (exact when permitted, inexact otherwise).
- `AdhanForegroundService.kt` plays the adhan (FGS type `mediaPlayback` only while playing) and shows the live countdown (FGS type `specialUse`). The countdown is a system chronometer; the notification is re-posted only when its state changes.
- `LiveNotification.kt` owns the countdown mode (`live_notification_mode`: 0 off, 1 always, 2 dynamic) natively, so it behaves the same with the app closed. Dart's `LiveNotificationProvider` only signals changes.
- `NativePrefs` is the only way native code reads prefs: before the first unlock after a reboot (Direct Boot) it serves a device-protected mirror. Components marked `directBootAware` must not touch credential-encrypted storage directly.
- `PrayerTimeNotifier` posts the one-shot "prayer time" notification (vibrate mode, late alarms, watch mirroring); `HijriText` and `TimeLabels` format native Hijri dates and times.

The Flutter side communicates via MethodChannels (`ForegroundServiceBridge`, `AdhanAlarmService`). When modifying prayer time cache keys or formats, both sides must stay in sync (`flutter.` prefix; ints are stored as Long).

Notification ids: 1001 countdown, 1002 adhan playing, 3001 Kahf, 3100+ pre-adhan, 4100–4114 journal nudges, 4201–4203 summaries, 4300+ prayer time, 4400–4499 push.

### Adding a new localization string

1. Add the key to all three language maps in `lib/core/localization/strings.dart`.
2. Use `t(context, 'your_key')` in the widget.
