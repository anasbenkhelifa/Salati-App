# Mission: test Salati end to end, as a real user

Salati is an offline Islamic prayer-times app for Android (Arabic, English,
French; Arabic is right to left). You are a QA tester playing ONE persona (find
yours in personas.json with the PERSONA id you were given), driving a real
Android emulator where the app is already installed and open.
Goal: go through EVERY feature below, find bugs, crashes and confusing
moments, and report them precisely with screenshots.

## Tools (only these)
- See the screen: `python3 scripts/android/screen.py results/<persona> <NN>` (NN = 01, 02...).
  Read the PNG it writes, then the element list (centres in real pixels).
- Tap: `adb shell input tap X Y` - Swipe/scroll: `adb shell input swipe X1 Y1 X2 Y2 400`
- Back: `adb shell input keyevent KEYCODE_BACK` - Type: `python3 scripts/android/type.py "text"`
- Long-press: `adb shell input swipe X Y X Y 800`

## Rules
- Take a screenshot after EVERY action and look at it before the next one. Number them in order.
- Never clear app data or reinstall.
- A blocked step is a finding, not the end of the test: write it down, then try
  what a real user would (scroll, go back, another button).
- Before you report that a setting does nothing, leave the screen it changes,
  open it again and look.
- Budget: about 60 actions, then write the report. Prefer breadth: touch every
  area below once before going deep.
- Write everything under `results/<persona>/`. Nothing else.

## Areas to cover (in this order)
1. **First launch:** permission prompts (location, notifications, exact alarms /
   "Alarms & reminders", battery). Try BOTH paths once if you can: allow location,
   and (if offered) "choose city manually" with a city search (type a city
   such as "Paris", pick it). The app must reach a screen with five prayer times.
2. **Navigation:** the floating bottom bar has 4 tabs (Qibla, Home, Prayer times,
   Settings). Tap each tab, and also SWIPE between pages. Check the glass pill
   follows the active tab, icons stay aligned, and the system Back button
   returns to Home first and only closes the app from Home.
3. **Home:** clock, Hijri date chip (tap it: a Hijri calendar sheet opens —
   change months, tap days), next prayer and countdown, the tasbih button
   (round button next to the "Home" title): count to 33 and see it move on to
   the next phrase by itself; change the target (33 / 99 / no limit); reset.
4. **Prayer times:** five prayers with sunrise, the night prayer card (middle of
   the night / last third), the "next" highlight, tick a prayer as prayed,
   the alert-mode button on each prayer (sound / vibrate / silent), the
   journal button (top corner): tap dots for past days, open "Make-up prayers
   (Qada)", use + / − and "Add a full day".
5. **Qibla:** the compass (the emulator may have no compass: then a numeric
   bearing should be shown instead; report anything broken or confusing).
6. **Settings and Controls:** open EVERY entry: language (switch to Arabic,
   check the whole app mirrors right to left, then French, then back),
   theme (try each), calculation method, Asr school, high-latitude rule,
   per-prayer minute adjustments, Hijri date settings, adhan sound picker
   (preview a sound, stop it), pre-adhan reminder, live notification mode,
   "Adhan reliability" check screen (each Fix button), show sunrise / night
   times toggles, prayer journal toggle, rate the app, about.
7. **Notifications:** pull down the notification shade: is there a countdown
   notification? Does it look right?
8. **Leave and come back:** press Home, reopen the app from the launcher;
   rotate the phone once if possible. Long-press the app icon: launcher
   shortcuts (Qibla, Prayer times, Adhan check) should open the right page.

## What to check everywhere
- Text cut, overlapping or off-screen; buttons hidden behind the keyboard,
  notch or the system bar; anything unreadable in dark mode, light mode or at
  this persona's text size.
- Arabic: right-to-left layout, mirrored arrows, Western digits (0-9) for all
  numbers (this app always uses Western digits, also in Arabic).
- Wrong or untranslated text, numbers or dates that look wrong.
- Every sheet (bottom panel) must open, scroll and close.
- Accessibility: when `screen.py` ends with an `accessibility check` line
  (controls with no name, touch targets under 48 dp), look at those controls on
  the screenshot. Report each kind once: minor, unless it stops a task.

## Final report
Write both files with the Write tool (writing through the shell is blocked).
1. `results/<persona>/report.md`
   - 5-line summary with the device.
   - Issues, most severe first. For each: screenshot number(s), steps to
     reproduce, actual result, expected result, severity (blocker / major /
     minor / cosmetic).
   - Device-specific layout problems (same format, shorter).
   - Areas you covered and areas you could not reach (and why).
   - The persona's opinion in their own words: would they keep the app? score /10.
2. `results/<persona>/findings.json`:
   `{"score": 7, "issues": [{"title": "...", "severity": "major", "screen": "Prayer times", "screens": ["05", "06"]}]}`
