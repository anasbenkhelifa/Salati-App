# Salati for Wear OS

Standalone Wear OS app for Salati (Wear OS 3+, API 30+). It calculates prayer
times on the watch, offline, with exactly the phone app's method parameters.

- **Today** screen: the five prayers, the next one highlighted, live countdown.
- **Settings**: location, calculation method, Asr school, optional alerts.
- **Complication** "Next prayer": `SHORT_TEXT` (prayer name + countdown) and
  `RANGED_VALUE` (progress from the previous to the next prayer).
- **Tile**: the day's five prayers, the next one emphasized, time until it.
- **Alerts** (off by default): a notification at each prayer time.

This is a separate Gradle build. It is **not** included in
`android/settings.gradle.kts`, so it cannot affect the Flutter phone build.

## Layout

```
wear/
  settings.gradle.kts, build.gradle.kts, gradle.properties
  gradle/libs.versions.toml           pinned versions (see the note in it)
  gradle/wrapper/gradle-wrapper.properties   (Gradle 8.14.3; wrapper jar not committed)
  app/
    build.gradle.kts                  applicationId app.salati.prayer, minSdk 30, target/compile 36
    src/main/AndroidManifest.xml      watch feature, standalone, complication + tile services
    src/main/kotlin/app/salati/wear/
      calc/          pure Kotlin/JVM, no Android imports — the calculation mirror
        CalculationMethodId.kt   the phone's methods (ids, angles, offsets, Umm al-Qura Ramadan rule)
        CalculationParameters.kt package:adhan's parameters (nullable Isha angle, Maghrib angle)
        PrayerEngine.kt          package:adhan 2.0 PrayerTimes + the phone's computeUtc
                                 (high-latitude rule, polar nearest-latitude fallback)
        PrayerTimeline.kt        next/previous/progress on absolute instants (like PrayerSchedule)
      data/          settings (SharedPreferences), location, ICU Hijri month, formatting
      ui/            Compose for Wear OS: Today, Settings, method picker
      complication/  ComplicationDataSourceService with a ComplicationDataTimeline
      tile/          TileService (protolayout)
      alerts/        AlarmManager alert + reboot/time/timezone receiver
    src/test/        JVM unit tests + reference data from the phone's Dart code
```

## Build and install

Requirements: JDK 17+, Android SDK with platform 36 (Android Studio, or
`sdkmanager "platforms;android-36" "build-tools;35.0.0"`), and a `local.properties`
with `sdk.dir=...` (Android Studio writes it).

The Gradle wrapper jar is not committed. Create it once with any local Gradle
8.x (or open `wear/` in Android Studio, which does it for you):

```bash
cd wear
gradle wrapper --gradle-version 8.14.3
./gradlew :app:testDebugUnitTest     # calculation tests (JVM)
./gradlew :app:assembleDebug         # app/build/outputs/apk/debug/app-debug.apk
```

Install on a watch (enable Developer options → ADB/Wireless debugging on the
watch) or a Wear OS emulator:

```bash
adb connect <watch-ip>:<port>        # wireless debugging
adb -s <watch> install -r app/build/outputs/apk/debug/app-debug.apk
```

A debug build is signed with the debug key: uninstall a Play-installed copy
first. Then add the "Salati" tile and the "Next prayer" complication from the
watch face / tile editors.

### Release (Google Play)

```bash
./gradlew :app:bundleRelease         # app/build/outputs/bundle/release/app-release.aab
```

- The applicationId is the phone's (`app.salati.prayer`), so the watch app
  lives in the **same Play listing**. Add the Wear OS form factor to the app in
  Play Console (Advanced settings → Form factors), then upload this AAB as a
  **Wear OS form-factor release** in its dedicated Wear OS track — not in the
  phone's track. Play then offers it to users with a Wear OS watch.
- Signing: if `android/key.properties` exists (same upload key as the phone),
  release builds use it; otherwise they fall back to the debug key.
- versionCode = `1_000_000 + N` where `N` is the build number of
  `version: x.y.z+N` in `pubspec.yaml` (versionName = `x.y.z`): every APK/AAB
  in one listing needs its own versionCode. Override with
  `-PwearVersionCode=<int>`.

## Calculation parity with the phone

`calc/` mirrors `lib/data/services/prayer_times_api_service.dart` (and the
package:adhan 2.0.0 presets it uses): every `CalculationMethodId` with the same
id, angles and method offsets (incl. Algeria, France 12°, JAKIM, Tunisia,
Jordan, Morocco), Umm al-Qura Isha 90 min / 120 min in Ramadan, Asr school,
the angle-based high-latitude rule at |latitude| ≥ 48° (1/7 of the night for
interval methods), middle of the night below, and the polar fallback to
65°/60°/55°/48.5°. Times are UTC instants; they are displayed in the watch's
timezone.

The astronomy is the Java port `com.batoulapps.adhan:adhan:1.2.1` (same
algorithm). Its `PrayerTimes` class is not used directly: it has no
Maghrib-angle support (Tehran) and leaks the current milliseconds into its
dates, so `PrayerEngine` re-assembles package:adhan 2.0's `PrayerTimes` on top
of the Java port's `SolarTime`/`TimeComponents`.

Differences from the phone (by design or unavoidable):

- **No elevation correction.** The phone shifts sunrise/Maghrib for the GPS
  altitude (all methods but Algeria); the watch uses sea level, so at altitude
  its Maghrib can be ~1–3 min earlier.
- **Phone-only settings are not synced**: automatic method/Asr by country
  (the watch defaults to MWL), per-prayer minute adjustments, Hijri day offset
  and the high-latitude rule override. The watch app is standalone.
- **Hijri calendar.** The Umm al-Qura Ramadan rule uses
  `android.icu.util.IslamicCalendar` (umalqura). It agrees with the phone's
  package:hijri on every Ramadan day through 1452 AH (2031); it differs on one
  boundary day in 1453 AH (2031-12-15) and 1454 AH (2033-01-02).
- Arabic locales whose digits are not 0-9: the tile shows "at 15:42" instead
  of a live countdown (the tile renderer formats live numbers with the
  locale's digits). The complication countdown text is rendered by the watch
  face/system and follows the system's digits.

## What was verified, and how

The Android SDK could not be downloaded in the environment this was written
in (dl.google.com blocked), so **no Gradle/Android build has been run**.

Verified:

1. **Calculation (`calc/`) compiled and unit-tested on a plain JVM** with
   kotlinc 2.1 + adhan 1.2.1 + JUnit 4.13.2 + ICU4J 76.1 (no Android on the
   classpath): all tests in `src/test` pass.
   - `DartParityTest`: 1,180 reference days (every method × 25 cities at both
     solstices incl. polar Tromsø/Longyearbyen, southern hemisphere and
     date-line cities; Hanafi; Umm al-Qura in/out of Ramadan; a 2-year sample
     for 10 city/method pairs) match the phone **to the minute** for all six
     times. A larger dump (16,650 days) was also compared: 0 mismatches.
   - `dart_reference.csv` was produced by running the phone's own Dart code
     (`PrayerTimesApiService.computeUtc` + `CalculationMethodId
     .getParametersForDate`, package:adhan 2.0.0+1) with `TZ=UTC` through a
     throwaway `flutter test`.
   - `JavaPortCrossCheckTest`: `PrayerEngine` equals the Java port's own
     `PrayerTimes` (to the minute) for ~10,500 method/city/day/Asr-school combinations.
   - `HijriAndTimelineTest`: ICU Umm al-Qura vs package:hijri Ramadan
     boundaries 1445–1457 AH; next/previous/progress across midnight and with
     an after-midnight Isha.
   - The app's `IcuHijriMonthProvider` itself (android.icu) was also run on
     the JVM with Robolectric's android-all (Android 16) jar: same results.
2. **All Android code type-checked** with kotlinc against Robolectric's
   android-all (API 36 framework) plus stubs generated from the androidx API
   signature files of the pinned versions (tiles 1.5.0, protolayout 1.3.0,
   watchface-complications 1.2.x, core 1.17, activity 1.11) and hand-written
   stubs transcribed from the signature files for Compose/Wear Compose 1.5,
   activity-compose and navigation. The Compose compiler plugin's frontend
   checks (@Composable call contexts) also pass. play-services-location has
   no public signature file: its few calls were checked against hand-written
   stubs of its documented API.
3. Resource XML, translations (en/ar/fr, same placeholders) and manifest
   references were checked with a script.

Not verified here: the Gradle build itself (plugin/dependency resolution,
AAPT2 resource linking, R8), Android Lint, and on-device behavior (UI layout on
round screens, tile rendering, complication timeline switching, alarms,
location on a real watch).
