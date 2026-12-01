import 'package:flutter_test/flutter_test.dart';
import 'package:adhan_app/data/models/place_result.dart';

/// Covers the manual-location picker parsing: a name shown twice, and a picked
/// town resolving to its province instead.
void main() {
  Map<String, dynamic> nominatim({
    required String displayName,
    required Map<String, dynamic> address,
    String lat = '35.5',
    String lon = '6.1',
  }) =>
      {'display_name': displayName, 'address': address, 'lat': lat, 'lon': lon};

  group('city-state no longer renders its name twice', () {
    test('Singapore drops the repeated region and country', () {
      final p = PlaceResult.fromNominatim(nominatim(
        displayName: 'Singapore',
        address: {
          'city': 'Singapore',
          'state': 'Singapore',
          'country': 'Singapore',
          'country_code': 'sg',
        },
        lat: '1.35',
        lon: '103.82',
      ));
      expect(p.cityName, 'Singapore');
      expect(p.countryName, 'Singapore');
      expect(p.region, isEmpty);
      expect(p.subtitle, isEmpty, reason: 'would have read "Singapore, Singapore"');
    });

    test('Kuwait City keeps the country, which differs from the city', () {
      final p = PlaceResult.fromNominatim(nominatim(
        displayName: 'Kuwait City, Al Asimah, Kuwait',
        address: {
          'city': 'Kuwait City',
          'state': 'Al Asimah',
          'country': 'Kuwait',
          'country_code': 'kw',
        },
      ));
      expect(p.cityName, 'Kuwait City');
      expect(p.subtitle, 'Al Asimah, Kuwait');
    });
  });

  group('picked place keeps its own name', () {
    test('a town is not replaced by its same-named province', () {
      final p = PlaceResult.fromNominatim(nominatim(
        displayName: 'Batna, Baladiyah Batna, Batna District, Batna, Algeria',
        address: {
          'city': 'Batna',
          'state': 'Batna',
          'country': 'Algeria',
          'country_code': 'dz',
        },
      ));
      expect(p.cityName, 'Batna');
      expect(p.region, isEmpty, reason: 'region repeats the city');
      expect(p.subtitle, 'Algeria');
      expect(p.isoCountryCode, 'DZ');
    });

    test('a village keeps its own name rather than the state', () {
      // `state` used to sit in the same fallback chain as the city, so a place
      // with no city/town key surfaced as its province.
      final p = PlaceResult.fromNominatim(nominatim(
        displayName: 'Timgad, Batna, Algeria',
        address: {
          'village': 'Timgad',
          'state': 'Batna',
          'country': 'Algeria',
          'country_code': 'dz',
        },
      ));
      expect(p.cityName, 'Timgad');
      expect(p.region, 'Batna');
      expect(p.subtitle, 'Batna, Algeria');
    });

    test('same-named cities in different countries stay distinguishable', () {
      final lb = PlaceResult.fromNominatim(nominatim(
        displayName: 'Tripoli, North Governorate, Lebanon',
        address: {
          'city': 'Tripoli',
          'state': 'North Governorate',
          'country': 'Lebanon',
          'country_code': 'lb',
        },
      ));
      final ly = PlaceResult.fromNominatim(nominatim(
        displayName: 'Tripoli, Libya',
        address: {
          'city': 'Tripoli',
          'country': 'Libya',
          'country_code': 'ly',
        },
      ));
      expect(lb.subtitle, 'North Governorate, Lebanon');
      expect(ly.subtitle, 'Libya');
      expect(lb.dedupeKey, isNot(ly.dedupeKey));
    });
  });

  group('duplicate rows', () {
    test('the same place matched twice collapses to one key', () {
      // Nominatim returns a node, a way and a boundary relation for one city;
      // the picker listed each as a separate row.
      final asNode = PlaceResult.fromNominatim(nominatim(
        displayName: 'Batna, Batna District, Batna, Algeria',
        address: {'city': 'Batna', 'state': 'Batna', 'country': 'Algeria'},
        lat: '35.5560',
        lon: '6.1741',
      ));
      final asRelation = PlaceResult.fromNominatim(nominatim(
        displayName: 'Batna, Batna District, Batna, Algeria',
        address: {'city': 'Batna', 'state': 'Batna', 'country': 'Algeria'},
        lat: '35.5572',
        lon: '6.1766',
      ));
      expect(asNode.dedupeKey, asRelation.dedupeKey);

      final seen = <String>{};
      final kept = [asNode, asRelation].where((p) => seen.add(p.dedupeKey));
      expect(kept.length, 1);
    });
  });
}
