import 'prayer_times_api_service.dart';

class PrayerMethodResolver {
  /// Resolves the most appropriate calculation method based on ISO Country Code
  static CalculationMethodId resolveFromCountry(String isoCountryCode) {
    switch (isoCountryCode.toUpperCase()) {
      case 'US':
      case 'CA':
        return CalculationMethodId.isna;
      case 'SA':
      case 'AE':
      case 'KW':
      case 'BH':
      case 'QA':
      case 'OM':
      case 'YE':
        return CalculationMethodId.ummAlQura;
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
      case 'JO':
      case 'PS':
      case 'LY':
      case 'SD':
        return CalculationMethodId.egypt;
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
        // Default to MWL for Europe and rest of the world
        return CalculationMethodId.mwl;
    }
  }
}
