import 'dart:math';
import 'package:flutter/foundation.dart';
import 'package:adhan/adhan.dart';
import 'package:intl/intl.dart';
import 'package:timezone/timezone.dart' as tz;
import 'package:hijri/hijri_calendar.dart';
import 'timezone_resolver.dart';

/// Legacy models kept for backwards compatibility with the app architecture
class AlAdhanTimings {
  final String fajr;
  final String sunrise;
  final String dhuhr;
  final String asr;
  final String maghrib;
  final String isha;
  final String imsak;
  final String midnight;

  /// Absolute instants (ms since epoch, UTC) of each prayer. These are the
  /// source of truth for countdowns and alarms: they stay correct across DST
  /// changes, when Isha falls after midnight, and when the device timezone
  /// differs from the location's. The HH:mm strings above are display-only
  /// (wall clock at the prayer location). Null for caches written by older
  /// app versions.
  final int? fajrMs;
  final int? sunriseMs;
  final int? dhuhrMs;
  final int? asrMs;
  final int? maghribMs;
  final int? ishaMs;

  /// The following day's Fajr instant (next prayer after Isha).
  final int? nextFajrMs;

  AlAdhanTimings({
    required this.fajr,
    required this.sunrise,
    required this.dhuhr,
    required this.asr,
    required this.maghrib,
    required this.isha,
    required this.imsak,
    required this.midnight,
    this.fajrMs,
    this.sunriseMs,
    this.dhuhrMs,
    this.asrMs,
    this.maghribMs,
    this.ishaMs,
    this.nextFajrMs,
  });

  /// Whether absolute instants are available (fresh calculation / new cache).
  bool get hasInstants =>
      fajrMs != null &&
      dhuhrMs != null &&
      asrMs != null &&
      maghribMs != null &&
      ishaMs != null;

  /// Machine-readable map, shared with the native side via SharedPreferences.
  Map<String, dynamic> toJsonMap() => {
        'Fajr': fajr,
        'Sunrise': sunrise,
        'Dhuhr': dhuhr,
        'Asr': asr,
        'Maghrib': maghrib,
        'Isha': isha,
        'Imsak': imsak,
        'Midnight': midnight,
        if (fajrMs != null) 'FajrMs': fajrMs,
        if (sunriseMs != null) 'SunriseMs': sunriseMs,
        if (dhuhrMs != null) 'DhuhrMs': dhuhrMs,
        if (asrMs != null) 'AsrMs': asrMs,
        if (maghribMs != null) 'MaghribMs': maghribMs,
        if (ishaMs != null) 'IshaMs': ishaMs,
        if (nextFajrMs != null) 'NextFajrMs': nextFajrMs,
      };

  factory AlAdhanTimings.fromJson(Map<String, dynamic> json) {
    String cleanTime(Object? time) {
      if (time is! String) return '';
      return time.replaceAll(RegExp(r'\s*\(.*\)'), '').trim();
    }

    int? ms(String key) {
      final v = json[key];
      return v is num ? v.toInt() : null;
    }
    return AlAdhanTimings(
      fajr: cleanTime(json['Fajr'] ?? json['fajr'] ?? ''),
      sunrise: cleanTime(json['Sunrise'] ?? json['sunrise'] ?? ''),
      dhuhr: cleanTime(json['Dhuhr'] ?? json['dhuhr'] ?? ''),
      asr: cleanTime(json['Asr'] ?? json['asr'] ?? ''),
      maghrib: cleanTime(json['Maghrib'] ?? json['maghrib'] ?? ''),
      isha: cleanTime(json['Isha'] ?? json['isha'] ?? ''),
      imsak: cleanTime(json['Imsak'] ?? json['imsak'] ?? ''),
      midnight: cleanTime(json['Midnight'] ?? json['midnight'] ?? ''),
      fajrMs: ms('FajrMs'),
      sunriseMs: ms('SunriseMs'),
      dhuhrMs: ms('DhuhrMs'),
      asrMs: ms('AsrMs'),
      maghribMs: ms('MaghribMs'),
      ishaMs: ms('IshaMs'),
      nextFajrMs: ms('NextFajrMs'),
    );
  }
}

class AlAdhanMeta {
  final String timezone;
  final String method;
  final String school;
  final double latitude;
  final double longitude;

  AlAdhanMeta({
    required this.timezone,
    required this.method,
    required this.school,
    required this.latitude,
    required this.longitude,
  });

  factory AlAdhanMeta.fromJson(Map<String, dynamic> json) {
    return AlAdhanMeta(
      timezone: json['timezone'] ?? '',
      method: json['method']?['name'] ?? json['method'] ?? '',
      school: json['school'] ?? '',
      latitude: (json['latitude'] ?? 0.0).toDouble(),
      longitude: (json['longitude'] ?? 0.0).toDouble(),
    );
  }
}

class AlAdhanResponse {
  final AlAdhanTimings timings;
  final AlAdhanMeta meta;
  final String dateReadable;
  final bool isFromCache;
  final String requestUrl;

  AlAdhanResponse({
    required this.timings,
    required this.meta,
    required this.dateReadable,
    this.isFromCache = false,
    this.requestUrl = '',
  });

  factory AlAdhanResponse.fromJson(
    Map<String, dynamic> json, {
    bool isFromCache = false,
    String requestUrl = '',
    double latitude = 0.0,
    double longitude = 0.0,
  }) {
    final data = json['data'] ?? json;
    final timingsData = data['timings'] ?? data['times'] ?? {};
    return AlAdhanResponse(
      timings: AlAdhanTimings.fromJson(timingsData),
      meta: data['meta'] != null
          ? AlAdhanMeta.fromJson(data['meta'])
          : AlAdhanMeta(
              timezone: data['timezone']?['name'] ?? '',
              method: '',
              school: '',
              latitude: latitude,
              longitude: longitude,
            ),
      dateReadable: data['date']?['readable'] ?? '',
      isFromCache: isFromCache,
      requestUrl: requestUrl,
    );
  }

  Map<String, dynamic> toJson() {
    return {
      'data': {
        'timings': timings.toJsonMap(),
        'meta': {
          'timezone': meta.timezone,
          'method': {'name': meta.method},
          'school': meta.school,
          'latitude': meta.latitude,
          'longitude': meta.longitude,
        },
        'date': {'readable': dateReadable},
      },
    };
  }
}

enum CalculationMethodId {
  mwl(3, 'Muslim World League', 'رابطة العالم الإسلامي'),
  isna(2, 'ISNA (North America)', 'الجمعية الإسلامية لأمريكا الشمالية'),
  egypt(5, 'Egyptian General Authority', 'الهيئة العامة المصرية'),
  ummAlQura(4, 'Umm Al-Qura University', 'جامعة أم القرى'),
  karachi(1, 'University of Karachi', 'جامعة كراتشي'),
  dubai(16, 'Dubai (UAE)', 'دبي'),
  qatar(10, 'Qatar', 'قطر'),
  kuwait(9, 'Kuwait', 'الكويت'),
  singapore(11, 'Singapore', 'سنغافورة'),
  tehran(7, 'Tehran', 'طهران'),
  turkey(13, 'Turkey (Diyanet)', 'تركيا (ديانت)'),
  algeria(19, 'Algeria (Ministry of Religious Affairs)', 'الجزائر (وزارة الشؤون الدينية)'),
  // 12°/12° are the UOIF / Musulmans de France angles (not the Grande
  // Mosquée de Paris table, which the old label wrongly claimed).
  france(20, 'France (UOIF, 12°)', 'فرنسا (اتحاد مسلمي فرنسا، 12°)'),
  jakim(21, 'JAKIM (Malaysia)', 'جاكيم (ماليزيا)'),
  // Ids are persisted in prefs. Morocco 22, Tunisia 23 and Russia 14 are the
  // ids 3.0.2 shipped with, so users who picked them keep their method;
  // Jordan (added later) takes a fresh id.
  morocco(22, 'Morocco (Ministry of Habous)', 'المغرب (وزارة الأوقاف)'),
  tunisia(23, 'Tunisia (Ministry of Religious Affairs)', 'تونس (وزارة الشؤون الدينية)'),
  russia(14, 'Spiritual Administration of Russia', 'الإدارة الدينية لمسلمي روسيا'),
  jordan(31, 'Jordan (Ministry of Awqaf)', 'الأردن (وزارة الأوقاف)');

  final int id;
  final String nameEn;
  final String nameAr;
  const CalculationMethodId(this.id, this.nameEn, this.nameAr);

  /// Whether to apply the GPS-altitude horizon-dip correction. Methods that are
  /// calibrated to an official published table (Algeria → MAWAQIT/Ministry) use
  /// sea-level times by convention, so they opt out.
  bool get appliesElevationCorrection => this != CalculationMethodId.algeria;

  /// Number of minutes Imsak precedes Fajr. Saudi practice under Umm al-Qura is
  /// a 30-minute precaution; the general convention elsewhere is 10.
  int get imsakMinutesBeforeFajr =>
      this == CalculationMethodId.ummAlQura ? 30 : 10;

  /// Parameters for [date]. The high-latitude rule is applied at compute time
  /// from the user's setting (PrayerTimesApiService.computeUtc).
  /// [hijriOffsetDays] shifts the Hijri date used for Umm al-Qura's Ramadan
  /// Isha; callers that already pass a shifted [date] leave it at 0.
  CalculationParameters getParametersForDate(
    DateTime date, {
    int hijriOffsetDays = 0,
  }) {
    switch (this) {
      case CalculationMethodId.mwl:
        return CalculationMethod.muslim_world_league.getParameters();
      case CalculationMethodId.isna:
        return CalculationMethod.north_america.getParameters();
      case CalculationMethodId.egypt:
        return CalculationMethod.egyptian.getParameters();
      case CalculationMethodId.ummAlQura:
        // Umm al-Qura (Saudi Arabia): Isha 90 min after Maghrib, 120 min in
        // Ramadan. Gulf states with their own method (UAE, Kuwait, Qatar)
        // are mapped to those methods, so the Ramadan rule stays Saudi-only.
        final params = CalculationMethod.umm_al_qura.getParameters();
        params.ishaAngle = 0;

        final hijri = HijriCalendar.fromDate(
          DateTime(date.year, date.month, date.day + hijriOffsetDays, 12),
        );
        final isRamadan = hijri.hMonth == 9;
        params.ishaInterval = isRamadan ? 120 : 90;

        return params;
      case CalculationMethodId.karachi:
        return CalculationMethod.karachi.getParameters();
      case CalculationMethodId.dubai:
        return CalculationMethod.dubai.getParameters();
      case CalculationMethodId.qatar:
        return CalculationMethod.qatar.getParameters();
      case CalculationMethodId.kuwait:
        return CalculationMethod.kuwait.getParameters();
      case CalculationMethodId.singapore:
        return CalculationMethod.singapore.getParameters();
      case CalculationMethodId.tehran:
        return CalculationMethod.tehran.getParameters();
      case CalculationMethodId.turkey:
        return CalculationMethod.turkey.getParameters();
      case CalculationMethodId.algeria:
        // Calibrated to the official Algerian table (MAWAQIT / Ministry of
        // Religious Affairs, used by mosques): sea-level astronomical 18°/17°
        // plus fixed precaution offsets, measured against MAWAQIT for Batna
        // across the year. Maghrib is a flat +4 min over sea-level sunset every
        // season — NOT an altitude effect — so this method opts out of the GPS
        // elevation correction (see appliesElevationCorrection).
        return CalculationParameters(
          fajrAngle: 18,
          ishaAngle: 17,
          methodAdjustments: PrayerAdjustments(
            fajr: 1,
            dhuhr: 1,
            asr: 1,
            maghrib: 4,
            isha: 1,
          ),
        );
      case CalculationMethodId.france:
        // The `dhuhr: 1` precaution matches every table-backed method in the
        // adhan package; without it these hand-built methods sat a minute
        // ahead of the rest of the app (as in 3.0.2).
        return CalculationParameters(
          fajrAngle: 12,
          ishaAngle: 12,
          methodAdjustments: PrayerAdjustments(dhuhr: 1),
        );
      case CalculationMethodId.jakim:
        return CalculationParameters(
          fajrAngle: 20,
          ishaAngle: 18,
          methodAdjustments: PrayerAdjustments(dhuhr: 1),
        );
      case CalculationMethodId.tunisia:
        // Tunisian Ministry of Religious Affairs (AlAdhan method 18)
        return CalculationParameters(fajrAngle: 18, ishaAngle: 18);
      case CalculationMethodId.jordan:
        // Jordanian Ministry of Awqaf (AlAdhan method 23): Maghrib +5 min
        return CalculationParameters(
          fajrAngle: 18,
          ishaAngle: 18,
          methodAdjustments: PrayerAdjustments(maghrib: 5),
        );
      case CalculationMethodId.morocco:
        // Moroccan Ministry of Habous & Islamic Affairs (AlAdhan method 21):
        // Fajr 19°, Isha 17°, precautionary offsets on sunrise/Dhuhr/Maghrib.
        return CalculationParameters(
          fajrAngle: 19,
          ishaAngle: 17,
          methodAdjustments: PrayerAdjustments(
            sunrise: -3,
            dhuhr: 5,
            maghrib: 5,
          ),
        );
      case CalculationMethodId.russia:
        // Spiritual Administration of Muslims of Russia (AlAdhan method 14)
        return CalculationParameters(
          fajrAngle: 16,
          ishaAngle: 15,
          methodAdjustments: PrayerAdjustments(dhuhr: 1),
        );
    }
  }
}

enum MadhabId {
  shafi(1, 'Shafi (Standard)', 'الشافعي'),
  hanafi(2, 'Hanafi', 'الحنفي');

  final int id;
  final String nameEn;
  final String nameAr;
  const MadhabId(this.id, this.nameEn, this.nameAr);

  Madhab get adhanMadhab {
    return this == MadhabId.hanafi ? Madhab.hanafi : Madhab.shafi;
  }
}

/// User choice for how Fajr/Isha are bounded where twilight never ends
/// (summer above ~48°). [auto] = angle-based above 48°, adhan's default
/// (middle of the night) below.
enum HighLatitudeRuleSetting {
  auto(0),
  middleOfTheNight(1),
  seventhOfTheNight(2),
  twilightAngle(3);

  final int id;
  const HighLatitudeRuleSetting(this.id);

  static HighLatitudeRuleSetting fromId(int? id) => values.firstWhere(
        (v) => v.id == id,
        orElse: () => HighLatitudeRuleSetting.auto,
      );
}

/// Per-prayer manual offsets in minutes ("tune" to match the local mosque).
/// Keys: fajr, sunrise, dhuhr, asr, maghrib, isha.
class PrayerTimeAdjustments {
  static const keys = ['fajr', 'sunrise', 'dhuhr', 'asr', 'maghrib', 'isha'];
  static const int maxAbs = 30;

  final Map<String, int> minutes;
  const PrayerTimeAdjustments([this.minutes = const {}]);

  int operator [](String key) => minutes[key] ?? 0;
  bool get isEmpty => minutes.values.every((v) => v == 0);

  PrayerTimeAdjustments copyWith(String key, int value) => PrayerTimeAdjustments(
        {...minutes, key: value.clamp(-maxAbs, maxAbs)},
      );

  PrayerAdjustments toAdhan() => PrayerAdjustments(
        fajr: this['fajr'],
        sunrise: this['sunrise'],
        dhuhr: this['dhuhr'],
        asr: this['asr'],
        maghrib: this['maghrib'],
        isha: this['isha'],
      );

  Map<String, int> toJson() => {
        for (final k in keys)
          if (this[k] != 0) k: this[k],
      };

  factory PrayerTimeAdjustments.fromJson(Map<String, dynamic>? json) =>
      PrayerTimeAdjustments({
        for (final k in keys)
          if (json?[k] is num) k: (json![k] as num).toInt().clamp(-maxAbs, maxAbs),
      });
}

/// Service to calculate prayer times entirely OFFLINE using package:adhan
class PrayerTimesApiService {
  /// Latitudes tried, in order, when the real latitude has no sunrise/sunset
  /// on the requested day (polar day / polar night). This is the classic
  /// "nearest latitude" (aqrab al-bilad) fallback: keep the longitude, move
  /// the observer to the nearest latitude where the sun still rises and sets.
  static const List<double> _polarFallbackLatitudes = [65.0, 60.0, 55.0, 48.5];

  /// Latitude above which Fajr/Isha twilight may never occur in summer, so a
  /// dedicated high-latitude rule is applied instead of adhan's default
  /// "middle of the night" (which collapses Isha and Fajr onto the same
  /// minute — e.g. London on 21 June).
  static const double highLatitudeThreshold = 48.0;

  /// Legacy/renamed IANA zone ids that `lat_lng_to_timezone` still returns but
  /// that may be missing from a trimmed tz database.
  static const Map<String, String> _tzAliases = {
    'Europe/Kiev': 'Europe/Kyiv',
    'Europe/Uzhgorod': 'Europe/Kyiv',
    'Europe/Zaporozhye': 'Europe/Kyiv',
    'Asia/Rangoon': 'Asia/Yangon',
    'Asia/Calcutta': 'Asia/Kolkata',
    'Asia/Katmandu': 'Asia/Kathmandu',
    'Asia/Saigon': 'Asia/Ho_Chi_Minh',
    'America/Godthab': 'America/Nuuk',
  };

  /// IANA zone name for a coordinate (offline lookup), never empty.
  ///
  /// Goes through [TimezoneResolver]: the ISO country code wins for
  /// single-zone countries, and a checked box override fixes northern Algeria
  /// (Algiers, Blida, Tipaza…), which the polygon lookup puts in
  /// Europe/Madrid — EU DST made every prayer an hour late from March to
  /// October there (fixed in 3.0.2).
  static String timezoneNameFor(
    double latitude,
    double longitude, {
    String? isoCountryCode,
  }) =>
      TimezoneResolver.resolve(latitude, longitude,
          isoCountryCode: isoCountryCode);

  /// Resolve a tz [tz.Location] for [name], trying known aliases. Returns
  /// null when the database has no such zone (caller falls back to a
  /// longitude-based offset rather than failing the whole calculation).
  static tz.Location? locationFor(String name) {
    for (final candidate in [name, _tzAliases[name]]) {
      if (candidate == null) continue;
      try {
        return tz.getLocation(candidate);
      } catch (_) {}
    }
    debugPrint('[PrayerTimesApiService] Unknown timezone "$name"');
    return null;
  }

  /// High-latitude rule appropriate for [latitude] and [params].
  static HighLatitudeRule highLatitudeRuleFor(
    double latitude,
    CalculationParameters params, {
    HighLatitudeRuleSetting setting = HighLatitudeRuleSetting.auto,
  }) {
    switch (setting) {
      case HighLatitudeRuleSetting.middleOfTheNight:
        return HighLatitudeRule.middle_of_the_night;
      case HighLatitudeRuleSetting.seventhOfTheNight:
        return HighLatitudeRule.seventh_of_the_night;
      case HighLatitudeRuleSetting.twilightAngle:
        // Needs an Isha angle; interval-based methods use 1/7 instead
        return params.ishaAngle != null
            ? HighLatitudeRule.twilight_angle
            : HighLatitudeRule.seventh_of_the_night;
      case HighLatitudeRuleSetting.auto:
        break;
    }
    if (latitude.abs() < highLatitudeThreshold) {
      return HighLatitudeRule.middle_of_the_night;
    }
    // Angle-based (AlAdhan's default for high latitudes). It needs an Isha
    // angle; interval-based methods (Umm al-Qura, Qatar) use 1/7 instead.
    return params.ishaAngle != null
        ? HighLatitudeRule.twilight_angle
        : HighLatitudeRule.seventh_of_the_night;
  }

  /// Compute UTC prayer instants for [day] (a calendar date), falling back to
  /// the nearest computable latitude in polar regions. Never throws for
  /// polar conditions.
  ///
  /// The `adhan` package rounds each time to the minute on the DEVICE's local
  /// clock (`toLocal()` then rebuilt from its fields). A time inside the
  /// device's repeated autumn DST hour can then land on the other occurrence
  /// of that hour — one hour off (e.g. phone in New York, location Algiers,
  /// sunrise on 2026-11-01). Such times are recomputed exactly: see below.
  static UtcPrayerTimes computeUtc(
    double latitude,
    double longitude,
    DateTime day,
    CalculationParameters params, {
    HighLatitudeRuleSetting highLatitudeRule = HighLatitudeRuleSetting.auto,
  }) {
    final times = _computeRaw(latitude, longitude, day, params,
        highLatitudeRule: highLatitudeRule);
    // Times near a device fall-back change (when clocks go back): the
    // rounding may have picked the wrong occurrence of the repeated hour, or
    // rolled over its end (01:59:40 → "02:00", now on the far side).
    final shifts = [for (final t in times) _fallBackShiftNear(t)];
    if (shifts.every((s) => s == null)) return UtcPrayerTimes(times);

    // Exact repair, same day and latitude: recompute with just that prayer
    // pushed two DST shifts away (adhan applies user adjustments last), so
    // it rounds clear of the change; then take the push back off. A time
    // that was right comes back unchanged.
    final fixed = List<DateTime>.of(times);
    final saved = params.adjustments;
    try {
      for (var i = 0; i < times.length; i++) {
        final shift = shifts[i];
        if (shift == null) continue;
        final shiftMin = shift.inMinutes;
        for (final push in [2 * shiftMin, -2 * shiftMin]) {
          params.adjustments = _withExtra(saved, i, push);
          final probe = _computeRaw(latitude, longitude, day, params,
              highLatitudeRule: highLatitudeRule)[i];
          if (_roundsAmbiguously(probe)) continue; // try the other way
          fixed[i] = probe.subtract(Duration(minutes: push));
          break;
        }
      }
    } catch (_) {
      // Keep the unrepaired values rather than fail the calculation
    } finally {
      params.adjustments = saved;
    }
    return UtcPrayerTimes(fixed);
  }

  /// The size of a device fall-back change within 3 h of [t] (the offset
  /// decreases, repeating wall-clock times), or null.
  static Duration? _fallBackShiftNear(DateTime t) {
    final before =
        t.subtract(const Duration(hours: 3)).toLocal().timeZoneOffset;
    final after = t.add(const Duration(hours: 3)).toLocal().timeZoneOffset;
    return before > after ? before - after : null;
  }

  /// Whether rounding [t] on the device clock can go wrong: its wall time
  /// (or the minute before it, which rounding may roll over from) also
  /// exists one DST shift away, i.e. inside a repeated autumn hour.
  static bool _roundsAmbiguously(DateTime t) {
    final shift = _fallBackShiftNear(t);
    if (shift == null) return false;
    bool repeated(DateTime x) {
      final w = x.toLocal();
      for (final c in [x.subtract(shift), x.add(shift)]) {
        final v = c.toLocal();
        if (v.year == w.year &&
            v.month == w.month &&
            v.day == w.day &&
            v.hour == w.hour &&
            v.minute == w.minute) {
          return true;
        }
      }
      return false;
    }

    return repeated(t) || repeated(t.subtract(const Duration(minutes: 1)));
  }

  /// Copy of [a] with [minutes] added to prayer [index]
  /// (0 Fajr, 1 sunrise, 2 Dhuhr, 3 Asr, 4 Maghrib, 5 Isha).
  static PrayerAdjustments _withExtra(PrayerAdjustments a, int index, int minutes) =>
      PrayerAdjustments(
        fajr: a.fajr + (index == 0 ? minutes : 0),
        sunrise: a.sunrise + (index == 1 ? minutes : 0),
        dhuhr: a.dhuhr + (index == 2 ? minutes : 0),
        asr: a.asr + (index == 3 ? minutes : 0),
        maghrib: a.maghrib + (index == 4 ? minutes : 0),
        isha: a.isha + (index == 5 ? minutes : 0),
      );

  /// Fajr, sunrise, Dhuhr, Asr, Maghrib, Isha as UTC instants (unrepaired).
  static List<DateTime> _computeRaw(
    double latitude,
    double longitude,
    DateTime day,
    CalculationParameters params, {
    required HighLatitudeRuleSetting highLatitudeRule,
  }) {
    final p = _computeAdhan(latitude, longitude, day, params,
        highLatitudeRule: highLatitudeRule);
    return [p.fajr, p.sunrise, p.dhuhr, p.asr, p.maghrib, p.isha]
        .map((t) => t.toUtc())
        .toList();
  }

  static PrayerTimes _computeAdhan(
    double latitude,
    double longitude,
    DateTime day,
    CalculationParameters params, {
    required HighLatitudeRuleSetting highLatitudeRule,
  }) {
    final components = DateComponents(day.year, day.month, day.day);
    params.highLatitudeRule =
        highLatitudeRuleFor(latitude, params, setting: highLatitudeRule);
    try {
      return PrayerTimes.utc(Coordinates(latitude, longitude), components, params);
    } on ArgumentError catch (e) {
      // Sun never rises or never sets at this latitude today.
      debugPrint('[PrayerTimesApiService] Polar conditions at $latitude: $e');
    }
    final sign = latitude < 0 ? -1.0 : 1.0;
    for (final fallback in _polarFallbackLatitudes) {
      if (fallback >= latitude.abs()) continue;
      try {
        return PrayerTimes.utc(
          Coordinates(sign * fallback, longitude),
          components,
          params,
        );
      } on ArgumentError {
        continue;
      }
    }
    // 48.5° always has a sunrise and sunset; reaching here is a bug.
    throw StateError('Prayer times not computable at $latitude,$longitude');
  }

  Future<AlAdhanResponse> fetchPrayerTimesByCoordinates({
    required double latitude,
    required double longitude,
    required CalculationMethodId method,
    required MadhabId madhab,
    DateTime? date,
    double elevation = 0,
    String? isoCountryCode,
    bool verbose = true,
    int hijriOffsetDays = 0,
    HighLatitudeRuleSetting highLatitudeRule = HighLatitudeRuleSetting.auto,
    PrayerTimeAdjustments adjustments = const PrayerTimeAdjustments(),
  }) async {
    date ??= DateTime.now();
    // The calendar day being calculated. Everything is computed as absolute
    // UTC instants and each instant is converted to the location's wall clock
    // on its own, so the UTC offset is always the one in force AT that prayer
    // (correct on DST-change days, where the old code applied midnight's
    // offset to the whole day and was one hour off).
    final day = DateTime(date.year, date.month, date.day);

    final tzName =
        timezoneNameFor(latitude, longitude, isoCountryCode: isoCountryCode);
    final location = locationFor(tzName);
    final fallbackOffset = Duration(hours: (longitude / 15).round());

    /// Wall-clock time at the prayer location for a UTC instant.
    DateTime toWall(DateTime utc) => location != null
        ? tz.TZDateTime.from(utc, location)
        : utc.toUtc().add(fallbackOffset);

    if (verbose && kDebugMode) {
      debugPrint('[PrayerTimesApiService] Calculating ${day.year}-${day.month}-${day.day} '
          'at $latitude,$longitude tz=$tzName'
          '${location == null ? ' (unresolved, using ${fallbackOffset.inHours}h)' : ''} '
          'method=${method.nameEn} school=${madhab.nameEn}');
    }

    // Hijri-dependent parameters (Umm al-Qura's Ramadan Isha) follow the
    // user's Hijri day offset, like every Hijri date shown in the app.
    CalculationParameters paramsFor(DateTime d) {
      final p = method.getParametersForDate(
          DateTime(d.year, d.month, d.day + hijriOffsetDays, 12));
      p.madhab = madhab.adhanMadhab;
      // User "tune" offsets (on top of the method's own adjustments)
      p.adjustments = adjustments.toAdhan();
      return p;
    }

    UtcPrayerTimes compute(DateTime d, CalculationParameters p) => computeUtc(
        latitude, longitude, d, p,
        highLatitudeRule: highLatitudeRule);

    final prayers = compute(day, paramsFor(day));

    // ── Altitude (horizon dip) correction ───────────────────────────────────
    // The adhan package computes sunrise/sunset against a fixed sea-level
    // horizon (sun centre at -0.833°). At altitude the visible horizon is
    // depressed, so the sun is seen longer: sunrise is earlier and sunset
    // (Maghrib) is later. Standard convention (PrayTimes/ITL): the extra
    // depression is 0.0347·√(elevation_m) degrees. Only sunrise & Maghrib are
    // affected — Dhuhr (transit), Asr (shadow) and the Fajr/Isha twilight
    // angles are defined against the true horizon and stay unchanged.
    DateTime sunriseUtc = prayers.sunrise;
    DateTime maghribUtc = prayers.maghrib;
    final elev = elevation.clamp(0.0, 9000.0);
    if (elev > 1.0 && method.appliesElevationCorrection) {
      try {
        final dip = 0.0347 * sqrt(elev); // degrees
        final elevParams = paramsFor(day);
        // Recompute sunset at the depressed horizon via the maghribAngle lever.
        elevParams.maghribAngle = (50.0 / 60.0) + dip;
        final elevPrayers = compute(day, elevParams);
        final delta = elevPrayers.maghrib.difference(prayers.maghrib);
        // Sanity guard: a genuine dip delay is small and positive.
        if (delta.inSeconds > 0 && delta.inMinutes < 30) {
          maghribUtc = elevPrayers.maghrib;
          // Sunrise shifts earlier by the same magnitude (symmetric about noon).
          sunriseUtc = prayers.sunrise.subtract(delta);
        }
      } catch (e) {
        debugPrint('[PrayerTimesApiService] Elevation correction skipped: $e');
      }
    }

    // Machine format — always Latin digits regardless of Intl.defaultLocale.
    final formatter = DateFormat('HH:mm', 'en_US');
    String fmt(DateTime utc) => formatter.format(toWall(utc));

    // Tomorrow's Fajr: needed for "next prayer" after Isha and for midnight.
    final nextDay = DateTime(day.year, day.month, day.day + 1);
    final tomorrowPrayers = compute(nextDay, paramsFor(nextDay));

    // Islamic midnight: halfway between Maghrib and the next Fajr.
    final nightDuration = tomorrowPrayers.fajr.difference(maghribUtc);
    final midnight =
        maghribUtc.add(Duration(minutes: nightDuration.inMinutes ~/ 2));

    // Imsak is typically 10 minutes before Fajr
    final imsak = prayers.fajr
        .subtract(Duration(minutes: method.imsakMinutesBeforeFajr));

    final timings = AlAdhanTimings(
      fajr: fmt(prayers.fajr),
      sunrise: fmt(sunriseUtc),
      dhuhr: fmt(prayers.dhuhr),
      asr: fmt(prayers.asr),
      maghrib: fmt(maghribUtc),
      isha: fmt(prayers.isha),
      imsak: fmt(imsak),
      midnight: fmt(midnight),
      fajrMs: prayers.fajr.millisecondsSinceEpoch,
      sunriseMs: sunriseUtc.millisecondsSinceEpoch,
      dhuhrMs: prayers.dhuhr.millisecondsSinceEpoch,
      asrMs: prayers.asr.millisecondsSinceEpoch,
      maghribMs: maghribUtc.millisecondsSinceEpoch,
      ishaMs: prayers.isha.millisecondsSinceEpoch,
      nextFajrMs: tomorrowPrayers.fajr.millisecondsSinceEpoch,
    );

    final readableDate = DateFormat('dd MMM yyyy', 'en_US').format(day);

    return AlAdhanResponse(
      timings: timings,
      meta: AlAdhanMeta(
        timezone: tzName,
        method: method.nameEn,
        school: madhab.nameEn,
        latitude: latitude,
        longitude: longitude,
      ),
      dateReadable: readableDate,
      isFromCache: false,
      requestUrl: 'offline://calculated',
    );
  }
}

/// Prayer instants in UTC, as returned by [PrayerTimesApiService.computeUtc].
@immutable
class UtcPrayerTimes {
  final DateTime fajr, sunrise, dhuhr, asr, maghrib, isha;

  UtcPrayerTimes(List<DateTime> t)
      : assert(t.length == 6),
        fajr = t[0],
        sunrise = t[1],
        dhuhr = t[2],
        asr = t[3],
        maghrib = t[4],
        isha = t[5];
}
