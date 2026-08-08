import 'package:flutter/foundation.dart';
import 'package:adhan/adhan.dart';
import 'package:intl/intl.dart';
import 'package:timezone/timezone.dart' as tz;
import 'package:hijri/hijri_calendar.dart';
import 'hijri_date_service.dart';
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

  AlAdhanTimings({
    required this.fajr,
    required this.sunrise,
    required this.dhuhr,
    required this.asr,
    required this.maghrib,
    required this.isha,
    required this.imsak,
    required this.midnight,
  });

  factory AlAdhanTimings.fromJson(Map<String, dynamic> json) {
    String cleanTime(String time) {
      return time.replaceAll(RegExp(r'\s*\(.*\)'), '').trim();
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
        'timings': {
          'Fajr': timings.fajr,
          'Sunrise': timings.sunrise,
          'Dhuhr': timings.dhuhr,
          'Asr': timings.asr,
          'Maghrib': timings.maghrib,
          'Isha': timings.isha,
          'Imsak': timings.imsak,
          'Midnight': timings.midnight,
        },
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
  morocco(22, 'Morocco (Habous)', 'المغرب (الأوقاف والشؤون الإسلامية)'),
  tunisia(23, 'Tunisia', 'تونس'),
  russia(14, 'Spiritual Administration of Russia', 'الإدارة الدينية لمسلمي روسيا'),
  france(20, 'Grande Mosquée de Paris', 'مسجد باريس الكبير'),
  jakim(21, 'JAKIM (Malaysia)', 'جاكيم (ماليزيا)');

  final int id;
  final String nameEn;
  final String nameAr;
  const CalculationMethodId(this.id, this.nameEn, this.nameAr);

  /// Number of minutes Imsak precedes Fajr. Saudi practice under Umm al-Qura is
  /// a 30-minute precaution; the general convention elsewhere is 10.
  int get imsakMinutesBeforeFajr =>
      this == CalculationMethodId.ummAlQura ? 30 : 10;

  /// [hijriOffsetDays] mirrors the user's manual Hijri correction so the
  /// Ramadan-only Isha interval flips on the same day the app displays as
  /// 1 Ramadan, not a day either side of it.
  CalculationParameters getParametersForDate(
    DateTime date, {
    int hijriOffsetDays = 0,
  }) {
    final params = _rawParametersForDate(date, hijriOffsetDays);
    _applyHighLatitudeRule(params);
    return params;
  }

  /// Bounds Fajr/Isha where the twilight angle is never reached.
  ///
  /// adhan defaults to `middle_of_the_night`, which clamps BOTH Fajr and Isha
  /// to the exact midpoint of the night — in Northern Europe that put Fajr up
  /// to ~3 hours out and, for roughly three weeks each June, printed Fajr and
  /// Isha at the identical clock time (London showed 01:02 for both). Angle-
  /// based is what AlAdhan and most prayer apps use by default and degrades
  /// smoothly instead.
  ///
  /// The rule is only ever consulted as an outer bound, so at low latitudes —
  /// where the angle is always reached — this changes nothing.
  static void _applyHighLatitudeRule(CalculationParameters params) {
    final ishaAngle = params.ishaAngle;
    // twilight_angle divides by ishaAngle, so interval-based methods
    // (Umm al-Qura, Qatar) would throw or divide by zero. Their Isha is a fixed
    // offset from sunset anyway; only the Fajr bound matters, and one-seventh
    // is the standard choice there.
    params.highLatitudeRule = (ishaAngle == null || ishaAngle <= 0)
        ? HighLatitudeRule.seventh_of_the_night
        : HighLatitudeRule.twilight_angle;
  }

  CalculationParameters _rawParametersForDate(
    DateTime date,
    int hijriOffsetDays,
  ) {
    switch (this) {
      case CalculationMethodId.mwl:
        return CalculationMethod.muslim_world_league.getParameters();
      case CalculationMethodId.isna:
        return CalculationMethod.north_america.getParameters();
      case CalculationMethodId.egypt:
        return CalculationMethod.egyptian.getParameters();
      case CalculationMethodId.ummAlQura:
        final params = CalculationMethod.umm_al_qura.getParameters();
        params.ishaAngle = 0;

        final hijri = HijriCalendar.fromDate(
          date.add(Duration(days: hijriOffsetDays)),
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
      case CalculationMethodId.morocco:
        // Ministère des Habous et des Affaires Islamiques: 19°/17°.
        return CalculationParameters(
          fajrAngle: 19,
          ishaAngle: 17,
          methodAdjustments: PrayerAdjustments(dhuhr: 1),
        );
      case CalculationMethodId.tunisia:
        return CalculationParameters(
          fajrAngle: 18,
          ishaAngle: 18,
          methodAdjustments: PrayerAdjustments(dhuhr: 1),
        );
      case CalculationMethodId.russia:
        return CalculationParameters(
          fajrAngle: 16,
          ishaAngle: 15,
          methodAdjustments: PrayerAdjustments(dhuhr: 1),
        );
      case CalculationMethodId.france:
        // The `dhuhr: 1` precaution matches every table-backed method in the
        // adhan package; without it these hand-built methods sat a minute
        // ahead of the rest of the app.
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

/// Service to calculate prayer times entirely OFFLINE using package:adhan
class PrayerTimesApiService {
  Future<AlAdhanResponse> fetchPrayerTimesByCoordinates({
    required double latitude,
    required double longitude,
    required CalculationMethodId method,
    required MadhabId madhab,
    DateTime? date,
    String? isoCountryCode,
  }) async {
    date ??= DateTime.now();

    final tzName = TimezoneResolver.resolve(
      latitude,
      longitude,
      isoCountryCode: isoCountryCode,
    );
    final location = tz.getLocation(tzName);

    // Callers pass the calendar day they want ("today", or day N of the offline
    // window), so take its date parts verbatim — converting it as an instant
    // would land on the previous day whenever the device sits west of the
    // location. Anchor at noon: midnight can fall on the far side of a DST
    // boundary and yield the wrong offset for the day being computed.
    final localDay = DateTime(date.year, date.month, date.day);
    final anchorOffset = tz.TZDateTime(
      location,
      localDay.year,
      localDay.month,
      localDay.day,
      12,
    ).timeZoneOffset;

    debugPrint('[PrayerTimesApiService] ========== OFFLINE CALCULATION ==========');
    debugPrint('[PrayerTimesApiService] Lat: $latitude, Lng: $longitude');
    debugPrint('[PrayerTimesApiService] Timezone: $tzName '
        '(anchor offset ${anchorOffset.inHours}h${anchorOffset.inMinutes.remainder(60)}m, '
        'iso=${isoCountryCode ?? "-"})');
    debugPrint('[PrayerTimesApiService] Method: ${method.nameEn}, School: ${madhab.nameEn}');

    final hijriOffset = await HijriDateService().getHijriOffset();
    final coordinates = Coordinates(latitude, longitude);

    CalculationParameters buildParams(DateTime forDate) =>
        method.getParametersForDate(forDate, hijriOffsetDays: hijriOffset)
          ..madhab = madhab.adhanMadhab;

    final dateComponents =
        DateComponents(localDay.year, localDay.month, localDay.day);
    final prayers = PrayerTimes(
      coordinates,
      dateComponents,
      buildParams(localDay),
      utcOffset: anchorOffset,
    );

    // adhan hands back wall-clock components produced with a single fixed
    // offset. Strip that offset to recover the true instant.
    DateTime instantOf(DateTime wall, Duration offset) => DateTime.utc(
          wall.year,
          wall.month,
          wall.day,
          wall.hour,
          wall.minute,
        ).subtract(offset);

    /// One fixed offset for the whole day makes every prayer an hour wrong on a
    /// DST-transition day (verified: London 2026-03-29 Dhuhr 12:06 vs the true
    /// 13:06). Re-render each prayer through the tz database at its own instant
    /// so the clock change lands exactly where it should.
    DateTime atLocation(DateTime wall) =>
        tz.TZDateTime.from(instantOf(wall, anchorOffset), location);

    final fajrTime = atLocation(prayers.fajr);
    final sunriseTime = atLocation(prayers.sunrise);
    final dhuhrTime = atLocation(prayers.dhuhr);
    final asrTime = atLocation(prayers.asr);
    final maghribTime = atLocation(prayers.maghrib);
    final ishaTime = atLocation(prayers.isha);

    final formatter = DateFormat('HH:mm');

    // Midnight is the halfway point of the night: Maghrib → next day's Fajr.
    // Tomorrow gets its own parameters — the Umm al-Qura Ramadan interval can
    // flip between the two days.
    final tomorrow = localDay.add(const Duration(days: 1));
    final tomorrowOffset = tz.TZDateTime(
      location,
      tomorrow.year,
      tomorrow.month,
      tomorrow.day,
      12,
    ).timeZoneOffset;
    final tomorrowPrayers = PrayerTimes(
      coordinates,
      DateComponents(tomorrow.year, tomorrow.month, tomorrow.day),
      buildParams(tomorrow),
      utcOffset: tomorrowOffset,
    );

    // Work in instants — the two days can sit on opposite sides of a DST change.
    final maghribInstant = instantOf(prayers.maghrib, anchorOffset);
    final nextFajrInstant = instantOf(tomorrowPrayers.fajr, tomorrowOffset);
    final midnight = tz.TZDateTime.from(
      maghribInstant.add(nextFajrInstant.difference(maghribInstant) ~/ 2),
      location,
    );

    final imsak = fajrTime.subtract(
      Duration(minutes: method.imsakMinutesBeforeFajr),
    );

    final timings = AlAdhanTimings(
      fajr: formatter.format(fajrTime),
      sunrise: formatter.format(sunriseTime),
      dhuhr: formatter.format(dhuhrTime),
      asr: formatter.format(asrTime),
      maghrib: formatter.format(maghribTime),
      isha: formatter.format(ishaTime),
      imsak: formatter.format(imsak),
      midnight: formatter.format(midnight),
    );

    // Readable date follows the location's calendar day, not the device's.
    final readableDate = DateFormat('dd MMM yyyy').format(localDay);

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
