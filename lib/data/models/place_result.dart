/// Place search result from Nominatim API
class PlaceResult {
  final double lat;
  final double lng;
  final String cityName;
  final String countryName;

  /// State / province / county, used to tell apart same-named places
  /// ("Tripoli, Lebanon" vs "Tripoli, Libya"). Empty when it adds nothing.
  final String region;

  final String isoCountryCode;
  final String displayLabel;

  const PlaceResult({
    required this.lat,
    required this.lng,
    required this.cityName,
    required this.countryName,
    this.region = '',
    this.isoCountryCode = '',
    required this.displayLabel,
  });

  /// Line shown under the place name in the picker: region and country, with
  /// any part that merely repeats the name dropped.
  String get subtitle {
    final parts = <String>[];
    if (region.isNotEmpty && !_sameName(region, cityName)) parts.add(region);
    if (countryName.isNotEmpty && !_sameName(countryName, cityName)) {
      parts.add(countryName);
    }
    return parts.join(', ');
  }

  /// Identity for de-duplication. Nominatim regularly returns the same place
  /// several times (a node, a way and a boundary relation all matching), which
  /// showed up as the same city listed twice in the picker.
  String get dedupeKey =>
      '${cityName.toLowerCase().trim()}|${region.toLowerCase().trim()}'
      '|${countryName.toLowerCase().trim()}';

  static bool _sameName(String a, String b) =>
      a.trim().toLowerCase() == b.trim().toLowerCase();

  /// Create from Nominatim JSON response
  factory PlaceResult.fromNominatim(Map<String, dynamic> json) {
    final address = json['address'] as Map<String, dynamic>? ?? {};
    final displayName = (json['display_name'] ?? '').toString();

    String pick(List<String> keys) {
      for (final k in keys) {
        final v = address[k];
        if (v != null && v.toString().trim().isNotEmpty) return v.toString();
      }
      return '';
    }

    final country = pick(['country']);

    // Nominatim puts the matched place's own name first in display_name, and
    // that is exactly what the user typed and picked. Prefer it over guessing
    // from address parts, which is how searching a town could surface its
    // province instead.
    final leading = displayName.split(',').first.trim();

    // `state` is deliberately last: using it as a city name turned a town into
    // its province, and in a city-state it equals the country, which rendered
    // as "Singapore • Singapore".
    final fromAddress = pick([
      'city',
      'town',
      'village',
      'municipality',
      'hamlet',
      'suburb',
      'city_district',
      'county',
      'state',
    ]);

    var city = leading.isNotEmpty ? leading : fromAddress;
    if (city.isEmpty) city = country;

    var region = pick(['state', 'region', 'county']);
    // A region echoing the city or the country adds no information.
    if (_sameName(region, city) || _sameName(region, country)) region = '';

    final latStr = json['lat']?.toString() ?? '0';
    final lngStr = json['lon']?.toString() ?? '0';

    return PlaceResult(
      lat: double.tryParse(latStr) ?? 0,
      lng: double.tryParse(lngStr) ?? 0,
      cityName: city,
      countryName: country,
      region: region,
      isoCountryCode: (address['country_code'] ?? '').toString().toUpperCase(),
      displayLabel: displayName,
    );
  }

  @override
  String toString() => 'PlaceResult($cityName, $region, $countryName, $lat, $lng)';
}
