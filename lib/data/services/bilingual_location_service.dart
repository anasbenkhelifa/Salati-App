import 'dart:convert';
import 'package:flutter/foundation.dart';
import 'package:geocoding/geocoding.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'city_translations.dart';

/// Bilingual location data model
class BilingualLocation {
  final double latitude;
  final double longitude;
  final String cityEn;
  final String cityAr;
  final String countryEn;
  final String countryAr;
  final String isoCountryCode;

  BilingualLocation({
    required this.latitude,
    required this.longitude,
    required this.cityEn,
    required this.cityAr,
    required this.countryEn,
    required this.countryAr,
    required this.isoCountryCode,
  });

  /// Get FULL display name (Country • City) for Prayer Times screen
  String getDisplayName(bool isArabic) {
    if (isArabic) {
      return '$countryAr • $cityAr';
    } else {
      return '$countryEn • $cityEn';
    }
  }

  /// Get CITY ONLY display name for notification header
  String getCityOnly(bool isArabic) {
    if (isArabic) {
      return cityAr.isNotEmpty ? cityAr : countryAr;
    } else {
      return cityEn.isNotEmpty ? cityEn : countryEn;
    }
  }

  /// Convert to JSON for caching
  Map<String, dynamic> toJson() => {
    'latitude': latitude,
    'longitude': longitude,
    'cityEn': cityEn,
    'cityAr': cityAr,
    'countryEn': countryEn,
    'countryAr': countryAr,
    'isoCountryCode': isoCountryCode,
  };

  /// Factory from cached JSON
  factory BilingualLocation.fromJson(Map<String, dynamic> json) {
    return BilingualLocation(
      latitude: (json['latitude'] as num?)?.toDouble() ?? 0,
      longitude: (json['longitude'] as num?)?.toDouble() ?? 0,
      cityEn: json['cityEn'] ?? '',
      cityAr: json['cityAr'] ?? '',
      countryEn: json['countryEn'] ?? '',
      countryAr: json['countryAr'] ?? '',
      isoCountryCode: json['isoCountryCode'] ?? '',
    );
  }
}

/// Bilingual (EN/AR) place names via the OS reverse geocoder (`geocoding`).
class BilingualLocationService {
  static const String _cacheKey = 'bilingual_location_cache';

  /// Reverse geocode to get bilingual location names
  /// Fetches both English and Arabic names natively via device OS and caches them
  Future<BilingualLocation?> getLocationNames(
    double latitude,
    double longitude,
  ) async {
    // Try cache first (with proximity check)
    final cached = await _loadFromCache();
    if (cached != null &&
        cached.isoCountryCode.isNotEmpty &&
        _isNearby(cached.latitude, cached.longitude, latitude, longitude)) {
      debugPrint('[BilingualLocationService] Using cached location');
      return cached;
    }

    try {
      // English names (explicit locale: the default is the DEVICE language,
      // which returned Arabic "English" names on Arabic phones and broke the
      // curated translation lookup below)
      final enResult = await _fetchFromNativeGeocoding(latitude, longitude, 'en_US');

      if (enResult != null) {
        final cityEn = enResult['city'] ?? '';
        final countryEn = enResult['country'] ?? '';
        final isoCountryCode = (enResult['isoCountryCode'] ?? '').toUpperCase();

        // Arabic: curated offline dictionary first, then the OS geocoder's
        // own Arabic names, then English.
        var cityAr = CityTranslations.lookup(cityEn);
        var countryAr = CityTranslations.lookup(countryEn);
        if (cityAr == null || countryAr == null) {
          final arResult = await _fetchFromNativeGeocoding(latitude, longitude, 'ar');
          cityAr ??= _nonEmpty(arResult?['city']);
          countryAr ??= _nonEmpty(arResult?['country']);
        }

        final location = BilingualLocation(
          latitude: latitude,
          longitude: longitude,
          cityEn: cityEn,
          cityAr: cityAr ?? cityEn,
          countryEn: countryEn,
          countryAr: countryAr ?? countryEn,
          isoCountryCode: isoCountryCode,
        );

        // Cache the result
        await _saveToCache(location);
        debugPrint(
          '[BilingualLocationService] Fetched: EN=${location.getDisplayName(false)}, AR=${location.getDisplayName(true)}',
        );

        return location;
      }
    } catch (e) {
      debugPrint('[BilingualLocationService] Error: $e');
    }

    return null;
  }

  /// Bilingual names for a place the user picked by hand in the search sheet.
  ///
  /// The picked name always wins for the language it was searched in. Callers
  /// used to reverse-geocode the picked coordinates and prefer *that* result,
  /// so choosing a town could silently become its province or a neighbouring
  /// locality — the OS geocoder answers with whatever it considers the
  /// locality, not with what the user chose. Reverse geocoding is now only
  /// consulted to supply the other language.
  Future<BilingualLocation> resolveForPickedPlace({
    required double latitude,
    required double longitude,
    required String pickedCity,
    required String pickedCountry,
    required String isoCountryCode,
    required bool searchedInArabic,
  }) async {
    BilingualLocation? geo;
    try {
      geo = await getLocationNames(latitude, longitude);
    } catch (e) {
      debugPrint('[BilingualLocationService] picked-place lookup failed: $e');
    }

    // Only trust the geocoder for the opposite language, and only when it
    // actually describes the same place.
    final sameCity = geo != null &&
        (_looseMatch(geo.cityEn, pickedCity) ||
            _looseMatch(geo.cityAr, pickedCity));

    String other(String? candidate, String fallback) =>
        (sameCity && candidate != null && candidate.trim().isNotEmpty)
            ? candidate
            : fallback;

    if (searchedInArabic) {
      return BilingualLocation(
        latitude: latitude,
        longitude: longitude,
        cityAr: pickedCity,
        cityEn: other(geo?.cityEn, pickedCity),
        countryAr: pickedCountry,
        countryEn: other(geo?.countryEn, pickedCountry),
        isoCountryCode:
            isoCountryCode.isNotEmpty ? isoCountryCode : (geo?.isoCountryCode ?? ''),
      );
    }
    return BilingualLocation(
      latitude: latitude,
      longitude: longitude,
      cityEn: pickedCity,
      // The local table is a better Arabic source than the OS geocoder, which
      // frequently just echoes the Latin name back.
      cityAr: CityTranslations.lookup(pickedCity) ??
          other(geo?.cityAr, pickedCity),
      countryEn: pickedCountry,
      countryAr: CityTranslations.lookup(pickedCountry) ??
          other(geo?.countryAr, pickedCountry),
      isoCountryCode:
          isoCountryCode.isNotEmpty ? isoCountryCode : (geo?.isoCountryCode ?? ''),
    );
  }

  static bool _looseMatch(String a, String b) {
    final x = a.trim().toLowerCase();
    final y = b.trim().toLowerCase();
    if (x.isEmpty || y.isEmpty) return false;
    return x == y || x.contains(y) || y.contains(x);
  }


  static String? _nonEmpty(String? s) => (s == null || s.isEmpty) ? null : s;

  /// Reverse-geocode via the OS geocoder in [localeIdentifier]. Needs network
  /// and (on Android) Google services; returns null when unavailable.
  Future<Map<String, String>?> _fetchFromNativeGeocoding(
    double lat,
    double lon,
    String localeIdentifier,
  ) async {
    try {
      await setLocaleIdentifier(localeIdentifier);
      final placemarks = await placemarkFromCoordinates(lat, lon);

      if (placemarks.isNotEmpty) {
        final place = placemarks.first;
        String pick(List<String?> xs) =>
            xs.firstWhere((x) => x != null && x.isNotEmpty, orElse: () => '') ?? '';
        return {
          'city': pick([place.locality, place.subLocality, place.subAdministrativeArea, place.administrativeArea]),
          'country': place.country ?? '',
          'isoCountryCode': place.isoCountryCode ?? '',
        };
      }
    } catch (e) {
      debugPrint('[BilingualLocationService] Native geocoding error: $e');
    }
    return null;
  }

  /// Check if coordinates are nearby (within ~1km)
  bool _isNearby(double lat1, double lon1, double lat2, double lon2) {
    const threshold = 0.01; // ~1km
    return (lat1 - lat2).abs() < threshold && (lon1 - lon2).abs() < threshold;
  }

  /// Load from cache
  Future<BilingualLocation?> _loadFromCache() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final jsonStr = prefs.getString(_cacheKey);
      if (jsonStr != null) {
        final json = jsonDecode(jsonStr);
        return BilingualLocation.fromJson(json);
      }
    } catch (e) {
      debugPrint('[BilingualLocationService] Cache load error: $e');
    }
    return null;
  }

  /// Save to cache
  Future<void> _saveToCache(BilingualLocation location) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final jsonStr = jsonEncode(location.toJson());
      await prefs.setString(_cacheKey, jsonStr);
    } catch (e) {
      debugPrint('[BilingualLocationService] Cache save error: $e');
    }
  }
}
