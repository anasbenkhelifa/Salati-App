import 'dart:convert';
import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import '../models/place_result.dart';
import '../../core/localization/western_digits.dart';

/// Thrown by [PlaceSearchService.searchStrict] when the search could not be
/// performed (offline, timeout, server error) — as opposed to "no results".
class PlaceSearchException implements Exception {
  final String message;
  const PlaceSearchException(this.message);
  @override
  String toString() => 'PlaceSearchException: $message';
}

/// Service for searching places using OpenStreetMap Nominatim API.
///
/// Follows the Nominatim usage policy: identifying User-Agent, at most one
/// request per second app-wide, and backing off on HTTP 429/503 (honouring
/// Retry-After) instead of retrying immediately.
class PlaceSearchService {
  static const String _baseUrl = 'https://nominatim.openstreetmap.org/search';
  static const String _userAgent = 'Salati/3.0 (+https://salatiapp.vercel.app)';
  static const Duration _minInterval = Duration(milliseconds: 1100);
  static DateTime _lastRequest = DateTime.fromMillisecondsSinceEpoch(0);
  static DateTime _blockedUntil = DateTime.fromMillisecondsSinceEpoch(0);

  /// Search for places; returns an empty list on ANY failure.
  /// Prefer [searchStrict] to tell "no results" from "couldn't search".
  Future<List<PlaceResult>> search(
    String query, {
    required bool isArabic,
    String? lang,
  }) async {
    try {
      return await searchStrict(query, lang: lang ?? (isArabic ? 'ar' : 'en'));
    } on PlaceSearchException {
      return [];
    }
  }

  /// Search for places by [query]; results are named in [lang]
  /// ('ar' | 'en' | 'fr'). Returns [] when nothing matches; throws
  /// [PlaceSearchException] when the search itself failed.
  Future<List<PlaceResult>> searchStrict(String query, {required String lang}) async {
    if (query.trim().isEmpty) return [];

    final now = DateTime.now();
    if (now.isBefore(_blockedUntil)) {
      throw const PlaceSearchException('rate limited');
    }
    // Space requests ≥1 s apart (Nominatim policy)
    final wait = _lastRequest.add(_minInterval).difference(now);
    if (wait > Duration.zero) await Future.delayed(wait);

    final uri = Uri.parse(_baseUrl).replace(
      queryParameters: {
        'format': 'json',
        'addressdetails': '1',
        'limit': '8',
        'q': query.trim(),
        'accept-language': lang,
      },
    );
    debugPrint('[PlaceSearchService] Searching (lang=$lang)');

    http.Response response;
    try {
      _lastRequest = DateTime.now();
      response = await http.get(uri, headers: {
        'User-Agent': _userAgent,
        'Accept-Language': lang,
      }).timeout(const Duration(seconds: 10));
    } catch (e) {
      // One retry for transient drops on spotty mobile connections
      await Future.delayed(const Duration(seconds: 2));
      try {
        _lastRequest = DateTime.now();
        response = await http.get(uri, headers: {
          'User-Agent': _userAgent,
          'Accept-Language': lang,
        }).timeout(const Duration(seconds: 10));
      } catch (e2) {
        throw PlaceSearchException('network: $e2');
      }
    }

    if (response.statusCode == 429 || response.statusCode == 503) {
      final retryAfter = int.tryParse(response.headers['retry-after'] ?? '') ?? 30;
      _blockedUntil = DateTime.now().add(Duration(seconds: retryAfter.clamp(5, 600)));
      throw PlaceSearchException('HTTP ${response.statusCode}');
    }
    if (response.statusCode != 200) {
      throw PlaceSearchException('HTTP ${response.statusCode}');
    }

    final List<dynamic> data;
    try {
      data = json.decode(response.body) as List<dynamic>;
    } catch (e) {
      throw PlaceSearchException('bad response: $e');
    }

    final results = data
        .map((json) => PlaceResult.fromNominatim(json as Map<String, dynamic>))
        .where((place) => place.lat != 0 || place.lng != 0)
        .where((place) => place.cityName.trim().isNotEmpty)
        .map(
          (place) => PlaceResult(
            lat: place.lat,
            lng: place.lng,
            cityName: westernDigits(place.cityName),
            countryName: westernDigits(place.countryName),
            region: westernDigits(place.region),
            isoCountryCode: place.isoCountryCode,
            displayLabel: westernDigits(place.displayLabel),
          ),
        )
        .toList();

    final unique = dedupePlaces(results);
    debugPrint('[PlaceSearchService] Found ${unique.length} results '
        '(${results.length} raw)');
    return unique;
  }

  /// Nominatim often returns one town several times (its boundary, its
  /// centre node, its administrative area), which the picker showed as
  /// identical rows ("Paris, France" ×3). Keep the first (most relevant) of
  /// results with the same name and country that lie within ~50 km of it,
  /// or that name the same region. Same-named towns in other regions stay
  /// (their subtitle shows the region: "Paris, Texas" vs "Paris, Kentucky").
  @visibleForTesting
  static List<PlaceResult> dedupePlaces(List<PlaceResult> places) {
    const maxDegrees = 0.5;
    String norm(String s) => s.trim().toLowerCase();
    final kept = <PlaceResult>[];
    for (final p in places) {
      final duplicate = kept.any(
        (k) =>
            norm(k.cityName) == norm(p.cityName) &&
            norm(k.countryName) == norm(p.countryName) &&
            ((norm(k.region).isNotEmpty && norm(k.region) == norm(p.region)) ||
                ((k.lat - p.lat).abs() < maxDegrees &&
                    (k.lng - p.lng).abs() < maxDegrees)),
      );
      if (!duplicate) kept.add(p);
    }
    return kept;
  }
}
