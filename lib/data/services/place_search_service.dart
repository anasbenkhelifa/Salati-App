import 'dart:convert';
import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import '../models/place_result.dart';
import '../../core/localization/western_digits.dart';

/// Service for searching places using OpenStreetMap Nominatim API
class PlaceSearchService {
  static const String _baseUrl = 'https://nominatim.openstreetmap.org/search';
  static const String _userAgent = 'AdhanApp/1.0 (Flutter)';

  /// Search for places by query
  /// Returns list of PlaceResult, empty list on error
  Future<List<PlaceResult>> search(
    String query, {
    required bool isArabic,
  }) async {
    if (query.trim().isEmpty) return [];

    try {
      final langCode = isArabic ? 'ar' : 'en';
      final uri = Uri.parse(_baseUrl).replace(
        queryParameters: {
          'format': 'json',
          'addressdetails': '1',
          'limit': '8',
          'q': query,
          'accept-language': langCode,
        },
      );

      debugPrint('[PlaceSearchService] Searching: $query (lang=$langCode)');

      // One retry: search is the only user-facing network call, and a single
      // retry recovers most transient drops on spotty mobile connections.
      http.Response? response;
      for (var attempt = 0; attempt < 2; attempt++) {
        try {
          response = await http
              .get(
                uri,
                headers: {
                  'User-Agent': _userAgent,
                  'Accept-Language': langCode,
                },
              )
              .timeout(const Duration(seconds: 10));
          if (response.statusCode == 200) break;
          debugPrint('[PlaceSearchService] HTTP ${response.statusCode} '
              '(attempt ${attempt + 1})');
        } catch (e) {
          debugPrint('[PlaceSearchService] attempt ${attempt + 1} failed: $e');
          if (attempt == 0) await Future.delayed(const Duration(seconds: 2));
        }
      }

      if (response == null || response.statusCode != 200) {
        return [];
      }

      final List<dynamic> data = json.decode(response.body);

      final seen = <String>{};
      final results = <PlaceResult>[];
      for (final raw in data) {
        final parsed = PlaceResult.fromNominatim(raw as Map<String, dynamic>);
        if (parsed.lat == 0 && parsed.lng == 0) continue;
        if (parsed.cityName.trim().isEmpty) continue;

        final place = PlaceResult(
          lat: parsed.lat,
          lng: parsed.lng,
          cityName: westernDigits(parsed.cityName),
          countryName: westernDigits(parsed.countryName),
          region: westernDigits(parsed.region),
          isoCountryCode: parsed.isoCountryCode,
          displayLabel: westernDigits(parsed.displayLabel),
        );

        // Nominatim often returns one place several times (node, way and
        // boundary relation all match), which the picker listed as duplicate
        // rows. Keep the first — results arrive ordered by importance.
        if (!seen.add(place.dedupeKey)) continue;
        results.add(place);
      }

      debugPrint('[PlaceSearchService] Found ${results.length} results '
          '(${data.length} raw)');
      return results;
    } catch (e) {
      debugPrint('[PlaceSearchService] Error: $e');
      return [];
    }
  }
}
