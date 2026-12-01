import 'package:flutter/foundation.dart';
import 'package:lat_lng_to_timezone/lat_lng_to_timezone.dart' as tzmap;
import 'package:timezone/timezone.dart' as tz;

/// Resolves an IANA timezone for a coordinate, offline.
///
/// `lat_lng_to_timezone` carries a simplified polygon set and gets a number of
/// borders wrong. The worst case for this app: north-central Algeria — Algiers,
/// Blida, Boumerdès, Tipaza, Médéa — resolves to `Europe/Madrid`, which observes
/// EU daylight saving. Algeria is UTC+1 all year, so every prayer time in the
/// country's most populated region came out an hour late from late March to
/// late October, while Batna/Oran/Constantine (correctly `Africa/Algiers`) were
/// fine. That is why times looked accurate in some cities and wrong in others.
///
/// Resolution order:
///   1. ISO country code, when the country has exactly one zone — exact and
///      immune to border-polygon error.
///   2. A hand-checked box override, for when the country code isn't known yet
///      (first run before reverse-geocoding, or geocoding offline).
///   3. The package lookup.
class TimezoneResolver {
  /// Countries that observe a single timezone nationwide. A country code is a
  /// far stronger signal than a polygon hit near a border, so this wins.
  ///
  /// Multi-zone countries (US, CA, RU, AU, BR, ID, KZ, MX, CD, MN, CN by law is
  /// single but commonly split in data) are deliberately absent — they must go
  /// through the coordinate lookup.
  static const Map<String, String> _singleZoneCountries = {
    'DZ': 'Africa/Algiers',
    'MA': 'Africa/Casablanca',
    'TN': 'Africa/Tunis',
    'LY': 'Africa/Tripoli',
    'EG': 'Africa/Cairo',
    'SD': 'Africa/Khartoum',
    'MR': 'Africa/Nouakchott',
    'SN': 'Africa/Dakar',
    'ML': 'Africa/Bamako',
    'NE': 'Africa/Niamey',
    'TD': 'Africa/Ndjamena',
    'NG': 'Africa/Lagos',
    'SO': 'Africa/Mogadishu',
    'DJ': 'Africa/Djibouti',
    'ET': 'Africa/Addis_Ababa',
    'KE': 'Africa/Nairobi',
    'TZ': 'Africa/Dar_es_Salaam',
    'UG': 'Africa/Kampala',
    'ZA': 'Africa/Johannesburg',
    'SA': 'Asia/Riyadh',
    'AE': 'Asia/Dubai',
    'QA': 'Asia/Qatar',
    'KW': 'Asia/Kuwait',
    'BH': 'Asia/Bahrain',
    'OM': 'Asia/Muscat',
    'YE': 'Asia/Aden',
    'JO': 'Asia/Amman',
    'LB': 'Asia/Beirut',
    'SY': 'Asia/Damascus',
    'IQ': 'Asia/Baghdad',
    'IR': 'Asia/Tehran',
    'TR': 'Europe/Istanbul',
    'PS': 'Asia/Hebron',
    'IL': 'Asia/Jerusalem',
    'PK': 'Asia/Karachi',
    'AF': 'Asia/Kabul',
    'BD': 'Asia/Dhaka',
    'IN': 'Asia/Kolkata',
    'LK': 'Asia/Colombo',
    'NP': 'Asia/Kathmandu',
    'MV': 'Indian/Maldives',
    'MY': 'Asia/Kuala_Lumpur',
    'SG': 'Asia/Singapore',
    'BN': 'Asia/Brunei',
    'TH': 'Asia/Bangkok',
    'PH': 'Asia/Manila',
    'AZ': 'Asia/Baku',
    'UZ': 'Asia/Tashkent',
    'TM': 'Asia/Ashgabat',
    'TJ': 'Asia/Dushanbe',
    'KG': 'Asia/Bishkek',
    'GB': 'Europe/London',
    'IE': 'Europe/Dublin',
    'FR': 'Europe/Paris',
    'BE': 'Europe/Brussels',
    'NL': 'Europe/Amsterdam',
    'LU': 'Europe/Luxembourg',
    'DE': 'Europe/Berlin',
    'AT': 'Europe/Vienna',
    'CH': 'Europe/Zurich',
    'IT': 'Europe/Rome',
    'ES': 'Europe/Madrid',
    'PT': 'Europe/Lisbon',
    'SE': 'Europe/Stockholm',
    'NO': 'Europe/Oslo',
    'DK': 'Europe/Copenhagen',
    'FI': 'Europe/Helsinki',
    'PL': 'Europe/Warsaw',
    'CZ': 'Europe/Prague',
    'SK': 'Europe/Bratislava',
    'HU': 'Europe/Budapest',
    'RO': 'Europe/Bucharest',
    'BG': 'Europe/Sofia',
    'GR': 'Europe/Athens',
    'HR': 'Europe/Zagreb',
    'SI': 'Europe/Ljubljana',
    'BA': 'Europe/Sarajevo',
    'RS': 'Europe/Belgrade',
    'ME': 'Europe/Podgorica',
    'MK': 'Europe/Skopje',
    'AL': 'Europe/Tirane',
    'XK': 'Europe/Belgrade',
    'UA': 'Europe/Kiev',
    'BY': 'Europe/Minsk',
    'MD': 'Europe/Chisinau',
    'LT': 'Europe/Vilnius',
    'LV': 'Europe/Riga',
    'EE': 'Europe/Tallinn',
    'GE': 'Asia/Tbilisi',
    'AM': 'Asia/Yerevan',
  };

  /// Boxes where the package lookup is known to be wrong, used only when the
  /// country code is unavailable. Each box is `[minLat, maxLat, minLng, maxLng]`
  /// and must contain territory of exactly one country.
  static const List<({List<double> box, String zone, String note})> _boxes = [
    (
      // Northern Algeria. The package assigns this band to Europe/Madrid.
      // Verified to exclude Spanish soil: Almería sits at lng −2.46 (west of
      // the box) and Cartagena at lat 37.6 (north of it).
      box: [36.0, 37.2, -1.0, 5.0],
      zone: 'Africa/Algiers',
      note: 'northern Algeria misresolved to Europe/Madrid',
    ),
  ];

  /// Returns a valid IANA zone name. Never throws; falls back to `UTC`.
  static String resolve(
    double latitude,
    double longitude, {
    String? isoCountryCode,
  }) {
    final iso = (isoCountryCode ?? '').trim().toUpperCase();
    final byCountry = _singleZoneCountries[iso];
    if (byCountry != null && _isKnownZone(byCountry)) {
      return byCountry;
    }

    if (iso.isEmpty) {
      for (final entry in _boxes) {
        final b = entry.box;
        if (latitude >= b[0] &&
            latitude <= b[1] &&
            longitude >= b[2] &&
            longitude <= b[3] &&
            _isKnownZone(entry.zone)) {
          debugPrint('[TimezoneResolver] box override: ${entry.note}');
          return entry.zone;
        }
      }
    }

    final fromCoords = tzmap.latLngToTimezoneString(latitude, longitude);
    if (fromCoords.isNotEmpty &&
        fromCoords != 'unknown' &&
        _isKnownZone(fromCoords)) {
      return fromCoords;
    }
    return 'UTC';
  }

  /// Convenience wrapper returning the loaded [tz.Location].
  static tz.Location location(
    double latitude,
    double longitude, {
    String? isoCountryCode,
  }) {
    return tz.getLocation(
      resolve(latitude, longitude, isoCountryCode: isoCountryCode),
    );
  }

  static bool _isKnownZone(String name) {
    try {
      tz.getLocation(name);
      return true;
    } catch (_) {
      debugPrint('[TimezoneResolver] zone not in tz database: $name');
      return false;
    }
  }
}
