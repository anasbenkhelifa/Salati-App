import 'prayer_times_api_service.dart';

/// Picks the calculation method / Asr school most mosques use in a country.
/// Only applied while the user hasn't chosen one manually.
class PrayerMethodResolver {
  /// Most appropriate calculation method for an ISO 3166-1 alpha-2 code.
  static CalculationMethodId resolveFromCountry(String isoCountryCode) {
    switch (isoCountryCode.toUpperCase()) {
      case 'US':
      case 'CA':
        return CalculationMethodId.isna;
      case 'SA':
      case 'BH':
      case 'OM':
      case 'YE':
        return CalculationMethodId.ummAlQura;
      case 'AE':
        return CalculationMethodId.dubai;
      case 'KW':
        return CalculationMethodId.kuwait;
      case 'QA':
        return CalculationMethodId.qatar;
      case 'PK':
      case 'AF':
      case 'BD':
      case 'IN':
      case 'LK':
      case 'MV':
      case 'NP':
        return CalculationMethodId.karachi;
      case 'EG':
      case 'SY':
      case 'IQ':
      case 'LB':
      case 'PS':
      case 'LY':
      case 'SD':
        return CalculationMethodId.egypt;
      case 'JO':
        return CalculationMethodId.jordan;
      case 'IR':
        return CalculationMethodId.tehran;
      case 'MY':
      case 'BN':
        return CalculationMethodId.jakim;
      case 'SG':
      case 'ID':
      case 'TH':
      case 'PH':
        return CalculationMethodId.singapore;
      case 'TR':
        return CalculationMethodId.turkey;
      case 'FR':
        return CalculationMethodId.france;
      case 'DZ':
        return CalculationMethodId.algeria;
      case 'MA':
      case 'EH':
        return CalculationMethodId.morocco;
      case 'TN':
        return CalculationMethodId.tunisia;
      case 'RU':
      case 'KZ':
      case 'KG':
      case 'UZ':
      case 'TJ':
      case 'TM':
      case 'AZ':
        return CalculationMethodId.russia;
      default:
        // MWL for Europe and the rest of the world
        return CalculationMethodId.mwl;
    }
  }

  /// Countries where the Hanafi Asr (shadow ×2) is the majority practice.
  static const Set<String> _hanafiMajority = {
    'PK', 'AF', 'BD', 'IN', // South Asia
    'UZ', 'TJ', 'KG', 'KZ', 'TM', // Central Asia
  };

  /// Asr school most commonly used in a country (Shafi/standard elsewhere).
  static MadhabId resolveMadhab(String isoCountryCode) =>
      _hanafiMajority.contains(isoCountryCode.toUpperCase())
          ? MadhabId.hanafi
          : MadhabId.shafi;
}
