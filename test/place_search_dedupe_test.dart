import 'package:adhan_app/data/models/place_result.dart';
import 'package:adhan_app/data/services/place_search_service.dart';
import 'package:flutter_test/flutter_test.dart';

PlaceResult _place(String city, String country, double lat, double lng) =>
    PlaceResult(
      lat: lat,
      lng: lng,
      cityName: city,
      countryName: country,
      displayLabel: '$city, $country',
    );

void main() {
  test('one town returned several times by Nominatim is listed once', () {
    final results = PlaceSearchService.dedupePlaces([
      _place('Paris', 'France', 48.8589, 2.3200), // boundary
      _place('Paris', 'France', 48.8535, 2.3484), // centre node
      _place('paris ', 'FRANCE', 48.8566, 2.3522), // admin area, odd casing
      _place('Paris', 'United States', 33.6609, -95.5555),
    ]);
    expect(results.map((p) => '${p.cityName}/${p.countryName}'), [
      'Paris/France',
      'Paris/United States',
    ]);
    // The first (most relevant) entry is the one kept
    expect(results.first.lng, 2.3200);
  });

  test('same name in the same country but far apart stays separate', () {
    final results = PlaceSearchService.dedupePlaces([
      _place('Paris', 'United States', 33.6609, -95.5555), // Texas
      _place('Paris', 'United States', 38.2098, -84.2530), // Kentucky
    ]);
    expect(results, hasLength(2));
  });
}
