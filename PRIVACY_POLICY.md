# Privacy Policy — Salati (صلاتي)

**Last updated: November 30, 2026**

Salati is an Islamic prayer times app. We built it to work offline and to collect as little data as possible. This policy explains what the app accesses, what (if anything) leaves your device, and your choices.

## What the app accesses and why

### Location (optional)
- Used **only** to calculate prayer times and the Qibla direction for where you are.
- Processed **entirely on your device** — prayer times are computed offline using astronomical formulas; your coordinates are never sent to our servers (we don't have servers).
- City names are resolved through your device's built-in geocoding service (on most Android phones this is provided by Google Play services, which may look the coordinates up online under Google's privacy policy) and the OpenStreetMap Nominatim service (only when you search for a city manually — the search text and results go to OpenStreetMap under [their privacy policy](https://osmfoundation.org/wiki/Privacy_Policy)).
- Location permission is **optional**: you can use the entire app by choosing your city manually.
- Your coordinates are stored locally on your device so the app works offline. They are deleted when you clear the app's data or uninstall.

### Notifications
- Used to play the adhan at prayer times and show the prayer countdown. All scheduling happens on your device.

### Audio files (optional)
- If you add a custom adhan sound, the app reads only the file you pick. It is copied to the app's private storage and never uploaded.

## Data collected automatically

Salati uses **Google Firebase** for basic app health and anonymous usage statistics:

- **Firebase Analytics** — anonymous events such as "app opened", screen views, theme changed, and the city/country name you set (used in aggregate to understand where the app is used). No precise coordinates, no personal identifiers you provide, no account.
- **Firebase Cloud Messaging** — a device registration token used solely to deliver app announcements (e.g., update notices).
- **Firebase Remote Config** — fetches app configuration values (e.g., latest version number). Nothing personal is sent.
- **Firebase Crashlytics** — when the app crashes or hits an error: the error details, app version, device model and Android version, so bugs can be fixed. No location or personal content.
- **Ratings & feedback (only if you choose to rate the app in-app)** — the stars, the optional comment you type, app version, device model and platform are stored in Google Cloud Firestore so we can read your feedback.

Advertising identifiers are **not** collected (collection is disabled in the app). You can turn off anonymous usage statistics and crash reports at any time in **Settings → Share anonymous usage data**.

This data is processed by Google under the [Google Privacy Policy](https://policies.google.com/privacy). It is not sold, and we do not use it for advertising. The app contains **no ads** and **no third-party ad SDKs**.

## What we never collect

- No accounts, names, emails, or phone numbers
- No precise location on any server
- No contacts, photos, files (other than an adhan audio file you explicitly pick), or messages
- No data sold or shared with advertisers — ever

## Data stored on your device

Settings, your chosen location, cached prayer times (about 6 months ahead, so alarms work offline), Hijri calendar cache, your prayer journal, and custom adhan files are stored locally. Clearing the app's storage or uninstalling removes all of it.

If Android backup is enabled on your phone, your settings and prayer journal are included in your device's own backup (Google account backup / phone-to-phone transfer) so they survive a phone change. Custom adhan audio files are excluded from cloud backup (they are still copied in a direct phone-to-phone transfer).

## Children

Salati does not knowingly collect personal information from anyone, including children. The app is suitable for all ages.

## Changes

If this policy changes, the updated version will be posted at this address with a new "Last updated" date.

## Contact

Questions or concerns: open an issue at [github.com/anasbenkhelifa/Salati-App](https://github.com/anasbenkhelifa/Salati-App/issues) or email **anasbk5550@gmail.com**.
