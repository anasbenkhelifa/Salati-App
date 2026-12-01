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
flutter test test/prayer_correctness_test.dart

# Timezone-sensitive tests: also run them under another device timezone
TZ=Europe/Paris flutter test test/prayer_correctness_test.dart

# Generate app icons (after changing assets/icon_source/)
flutter pub run flutter_launcher_icons
```

## Architecture

**Salati** is a Flutter Android app (v3.0+) for Islamic prayer times. It supports Arabic, English, and French with full RTL/LTR switching.

### Layer structure (`lib/`)

| Layer | Path | Responsibility |
|---|---|---|
| Core | `lib/core/` | Localization, theme, tour |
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

- Each page is wrapped in the locale's `Directionality` (Arabic is RTL); the swipe order stays the same.
- System back on any tab returns to Home first; only Home lets the app close. Predictive back is enabled in the manifest, so use `PopScope`, never `WillPopScope`.
- While the tour runs (`AppTourService.running`, a `ValueNotifier`), swiping and back are disabled; listen to the notifier, don't read it once in `build`.
- The nav bar sits above the system navigation inset and is capped to the 600dp content width on tablets/foldables.

### Glassmorphism rendering

There is NO screen-wide `BackdropFilter`. The frosted look is achieved without per-frame blur:
- **LivingBackground** (`lib/presentation/widgets/living_background.dart`): animated rosette pattern + auroras. The pattern's softening blur is *baked* into a cached `ui.Image` (re-baked only on size/theme change); ambient repaints are throttled to ~30fps.
- **Content layer**: `PageView` slides over the background. `GlassStyle(isBlurLayer: false)` signals glass widgets inside to skip their own blur — glass cards are just translucent fills + gradient borders over the already-soft background.
- The Special theme's static pattern image is blurred once via `ImageFiltered` (raster-cached), not `BackdropFilter`.
- **Frosted sheets:** `LivingBackground.backdrop` exposes the baked pattern image read-only (`LivingBackdrop`, its own image handle). `AppSheet` paints it screen-aligned under a `SheetFrost` tint (`FrostedSheetSurface`, repainted only while the route animation moves the sheet); the content sits in its own layer so its repaints don't re-run the frost. Without a usable backdrop (first frame, Special theme, tests, or the background hidden under a pushed page) the sheet is solid. `test/frosted_sheet_test.dart` checks text contrast on every frosted colour.
- **Liquid glass controls** (`liquid_glass.dart`, painted, no backdrop sampling): every toggle is a `LiquidSwitch` (via `AppOptionTile.toggle`), small single choices use `LiquidSegmented` (re-tapping the selected option does nothing), and the `FloatingNavBar` lens follows the `PageController` live and can be dragged along the bar. Colours come from `AppTheme.currentLiquid*`; springs from `AppMotion`. Animations must stop at rest (tests check no frame is scheduled).
- The Qibla alignment glow (`QiblaAlignmentGlow`) lives in AppShell's full-screen stack, not in the Qibla page (which is inset and width-capped).

Never add a `BackdropFilter` anywhere that sits above `LivingBackground` in long-lived UI — the background animates every frame, so the blur would recompute continuously (this caused real lag in sheets before). Small, short-lived blurs in modal overlays/tooltips are acceptable.

### Localization

All UI strings live in `lib/core/localization/strings.dart` as a nested map `{ 'ar': {...}, 'en': {...}, 'fr': {...} }`.

Use the `t(context, 'key')` helper everywhere. Never hardcode display strings.

```dart
Text(t(context, 'fajr'))
Text(tf(context, 'versionLabel', {'version': v}))   // {placeholder} substitution
tLang('fr', 'fajr')                                  // no BuildContext available
```

- Services and providers never return display text: they return localization keys or error codes (e.g. `errorMessage = 'locationPermissionDenied'`, `addCustomAdhan()` → `'fileTooLong'`) and the UI calls `t()`.
- Key families are built dynamically: `method_<CalculationMethodId.name>`, `event_<IslamicEvent.name>`, `hijriMonth1`…`hijriMonth12`, `adhan_<id>`. Adding an enum value requires its keys in all three languages; `test/localization_keys_test.dart` enforces this, along with every `t()` key existing in ar/en/fr with matching placeholders.
- Times: `formatPrayerClock(context, time: …)` / `formatPrayerClock(context, hhmm: …)` (`prayer_clock.dart`) follows the device's 12/24-hour setting (ص/م in Arabic). Hijri dates: `formatHijriDate(context, d, m, y)`.
- The saved language is loaded in `main()` before `runApp`, so the first frame already has the right direction.

All numbers shown in the UI must be passed through `westernDigits(string)` from `lib/core/localization/western_digits.dart` — this enforces Western (0-9) digits even when the locale is Arabic. Native surfaces do the same (`String.format(Locale.US, …)`, `TimeLabels`).

### Theme

`AppTheme` (in `lib/core/theme/app_theme.dart`) defines static color constants for five themes: Night, Light, Islamic (blue), Islamic Green, and Special (kept in code but intentionally not offered in the theme picker). Use `AppTheme.currentXxx` accessors (e.g., `AppTheme.currentTextPrimary`, `AppTheme.currentSurface`) — never reference theme-specific colors (or `Colors.red/amber/grey…`) directly in widgets.

- Text/icons on an accent fill: `AppTheme.currentOnAccent` / `currentOnAccentGradient` / `onColor(bg)` (white on the gold accent is unreadable).
- Semantic colours: `currentSuccess`, `currentDanger`, `currentCaution`, `currentTextMuted`, `currentSunrise`, `currentEidColor`, `currentRamadanColor`, `currentEventColor`, `currentSheetBackground`, `currentElevatedSurface`, … A test checks text colours reach 4.5:1 contrast in Light and Night.
- Status/navigation bar icon brightness is set per theme by AppShell.

Fonts (Tajawal, Space Grotesk, Amiri) are **bundled** in `assets/google_fonts/` under the exact filenames `google_fonts` looks up, and runtime fetching is disabled in `main()`. Using a new family or weight means adding its `.ttf` there (`test/bundled_fonts_test.dart` lists the required files).

### UI conventions

- **Sheets:** present with `AppSheet.show(context, builder: …)` and build with `AppSheet` + `SheetHandle` + `SheetHeader`. They handle SafeArea, the keyboard inset (content stays above the keyboard) and scrolling. Show errors inside the sheet, not in a SnackBar (it would render under the sheet).
- **Ticking time:** never `setState` a whole screen every second. Use `SecondClockMixin` (`second_clock.dart`) and rebuild only the clock widgets via `ValueListenableBuilder`; it pauses off-screen and in the background.
- **Preference changes** that other screens display: write the pref, then call `UiSettings.notifyChanged()`.
- **Accessibility:** icon-only controls need a `Semantics` label (with `button`/`checked`/`selected` state) or a tooltip; wrap small controls in `TapTarget` for a 48dp touch area without changing the layout. Honour `MediaQuery.disableAnimationsOf(context)` (reduce motion) for decorative animation.
- **Text scale:** the app allows up to 2.0×. `test/screen_layout_test.dart` pumps every screen/sheet at 320–412dp widths, ar/en/fr and 1.0–2.0× text scale — run it after layout changes and give long text `maxLines`/`Flexible`/`FittedBox`.
- **Qibla:** the compass only listens to sensors while the Qibla page is visible and the app is in the foreground (`QiblaProvider.setActive`). The heading is corrected from magnetic to true north with an offline WMM2025 declination model. Phones without a working magnetometer get the numeric bearing instead of a dial.

### Prayer time calculation

Prayer times are calculated **entirely offline** using the `adhan` Dart package. `PrayerTimesApiService` wraps it and returns `AlAdhanResponse` (the model uses "AlAdhan" naming as a historical artifact — there is no actual network API call). Results are cached in `SharedPreferences` via `PrayerTimesCacheService`.

- Prayers are computed as **UTC instants** and each one is converted to the location's timezone on its own (correct on DST-change days). The `adhan` package rounds on the *device* clock, which goes wrong near the device's autumn DST change; `computeUtc` repairs those times exactly (`test/dst_rounding_test.dart` has golden instants — run it under a DST `TZ`). `AlAdhanTimings` carries both display strings (`fajr` = "HH:mm" wall clock at the location) and absolute instants (`fajrMs`…`ishaMs`, `nextFajrMs`).
- **Never parse "HH:mm" onto today** for logic. Use `PrayerSchedule` (`lib/data/services/prayer_schedule.dart`, or `PrayerTimesApiProvider.instance.schedule`) for next prayer / countdown / "has passed" — it handles Isha after midnight, DST and device-vs-location timezone.
- Above 48° latitude an angle-based high-latitude rule is applied; polar day/night falls back to the nearest computable latitude.
- `cached_prayer_times_by_date` holds ~180 days (from yesterday) built on a background isolate (`computePrayerTimesByDateInBackground`).
- Country → method / Asr school defaults live in `PrayerMethodResolver`; they apply only while the user hasn't chosen manually (`isManualMethod`, `isManualMadhab`).
- User calculation options: high-latitude rule (`HighLatitudeRuleSetting`), per-prayer minute adjustments (`PrayerTimeAdjustments`, ±30, added on top of a method's own offsets) and the Hijri offset. Every computation path (provider, isolate builder `prayer_cache_builder.dart`, background refresh) must pass all of them.
- Optional Maghrib Hijri day change (`hijri_maghrib_rollover`) is applied in `HijriDateProvider` and natively in `HijriText`. Screens use `HijriDateProvider.effectiveToday` for "today"; "tonight" events (Laylat al-Qadr) match `calendarDayHijriDate` (midnight-based).
- Night prayer times (`NightTimes`: middle of the night, start of the last third) come from Maghrib and the next Fajr instants (`PrayerTimesApiProvider.nightAt`).
- Date arithmetic on local dates uses calendar days (`DateTime(y, m, d + n)`), never `add(Duration(days: n))` — 24 h steps shift dates and hours across DST.

### Devotional tools

- Qada (make-up prayers) counter (`QadaCounts`, `qada_counts`, opened from the journal sheet) and tasbih counter (`TasbihState`, `tasbih_state`, opened from the Home title row) live in `devotion_counters.dart`; both are local-only.
- The prayer journal has a Week | Month switch (`journal_calendar.dart`: month grid, day page, chooser). Voluntary prayers (rawatib one by one, Duha, Qiyam, Witr; default tracked: Qiyam and Witr) are optional keys in the same `prayer_log_<date>` record, written only when done; streaks, "missed" and totals count the five obligatory prayers only. Every check goes through `setJournalPrayer()` (saves and cancels that day's "Did you pray?" reminder for today/yesterday).

### Android native layer

- `AdhanAlarmScheduler.scheduleUpcoming()` keeps ONE alarm per prayer armed for its next occurrence (chosen from yesterday/today/tomorrow instants), plus pre-adhan reminders, the midnight refresh and the dynamic-window alarm. It is idempotent — call it from every entry point. Alarms go through `setAlarmSafely()` (exact when permitted, inexact otherwise).
- `AdhanForegroundService.kt` plays the adhan (FGS type `mediaPlayback` only while playing) and shows the live countdown (FGS type `specialUse`). The countdown is a system chronometer; the notification is re-posted only when its state changes. Optional gentle start (`adhan_fade_in`): a player-gain ramp (`AdhanFadeIn`), cancelled on every stop path.
- `LiveNotification.kt` owns the countdown mode (`live_notification_mode`: 0 off, 1 always, 2 dynamic) natively, so it behaves the same with the app closed. Dart's `LiveNotificationProvider` only signals changes.
- `NativePrefs` is the only way native code reads prefs: before the first unlock after a reboot (Direct Boot) it serves a device-protected mirror. Components marked `directBootAware` must not touch credential-encrypted storage directly.
- `PrayerTimeNotifier` posts the one-shot "prayer time" notification (vibrate mode, late alarms, watch mirroring); `HijriText` and `TimeLabels` format native Hijri dates and times.
- `MissedAdhanTracker` records which occurrences `scheduleUpcoming` armed and which ones `AdhanAlarmReceiver` delivered; only an armed, undelivered occurrence while the phone was on counts as "missed". `Diagnostics` reports it (and permissions, standby bucket, blocked channels, cache days) to the Reliability screen (`ReliabilityService` / `ReliabilityReport`), with deep links to phone-maker autostart pages.
- `BackgroundRefreshJob` (JobScheduler, daily) refills the 180-day cache when the app goes unopened: it starts a headless engine on the `@pragma('vm:entry-point') backgroundRefreshMain` in `main.dart` (`refreshPrayerCacheFromSavedSettings`). Keep that pragma — it also keeps the name under `--obfuscate`.
- Other native surfaces: `PrayerWidgetProvider` / `…SmallProvider` / `…LargeProvider` (three widget sizes, `PrayerWidgetProvider.updateAll`, optional Material You colours via `widget_material_you`), `NextAdhanTileService` (Quick Settings "mute next adhan" for one occurrence), `LiveUpdate` (Android 16 promoted countdown, opt-in `live_update_enabled`), launcher shortcuts (`res/xml/shortcuts.xml` → `LaunchNavigationService`).
- Per-device native state (`adhan_live_prefs`, the Direct Boot mirror) is excluded from backup in `backup_rules.xml` / `data_extraction_rules.xml`.

The Flutter side communicates via MethodChannels (`ForegroundServiceBridge`, `AdhanAlarmService`). When modifying prayer time cache keys or formats, both sides must stay in sync (`flutter.` prefix; ints are stored as Long).

Notification ids: 1001 countdown, 1002 adhan playing, 3001 Kahf, 3100+ pre-adhan, 4100–4114 journal nudges (3 day slots × 5), 4201–4203 summaries, 4300+ prayer time, 4400–4499 push.

### Adding a new localization string

1. Add the key to all three language maps in `lib/core/localization/strings.dart`.
2. Use `t(context, 'your_key')` in the widget.

### Testing

- `test/helpers/ui_harness.dart` pumps real screens/sheets with a locale, screen size, text scale and cached prayer data, without Firebase or platform plugins. It sets `AppTheme.useSystemFontsForTesting`.
- `test/prayer_correctness_test.dart` covers DST days, high/polar latitudes, renamed timezones, `PrayerSchedule`, country defaults and the background-isolate cache. Run it under a second `TZ` as well.
- Native pure logic (occurrence selection, cache parsing, live-notification window, missed-adhan detection) has JVM unit tests in `android/app/src/test/` (`cd android && ./gradlew testDebugUnitTest`). Everything else native: verify with `flutter build apk` and on a device (reboot while locked, exact-alarm permission off, vibrate mode, Android 7 and 15+).
