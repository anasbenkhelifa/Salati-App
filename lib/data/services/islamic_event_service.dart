import 'hijri_date_service.dart';

/// Special days of the Islamic calendar shown as banners.
enum IslamicEvent {
  islamicNewYear(1, 1, 1, 'Islamic New Year', 'رأس السنة الهجرية',
      'Nouvel An hégirien', '🌙'),
  ashura(1, 10, 10, 'Ashura', 'عاشوراء', 'Achoura', '📿'),
  mawlid(3, 12, 12, 'Mawlid an-Nabi', 'المولد النبوي الشريف', 'Mawlid an-Nabi',
      '🕌'),
  israMiraj(7, 27, 27, "Isra' and Mi'raj", 'الإسراء والمعراج',
      "Isra' et Mi'raj", '✨'),
  ramadanStart(9, 1, 1, 'First of Ramadan', 'أول رمضان', 'Premier jour du Ramadan',
      '🌙'),
  // The 27th NIGHT begins at Maghrib of the 26th day, so it is announced
  // on the 26th ("tonight"), not on the morning after.
  laylatAlQadr(9, 26, 26, 'Laylat al-Qadr is tonight',
      'الليلة ليلة القدر (ليلة السابع والعشرين)', 'Laylat al-Qadr ce soir', '⭐'),
  eidAlFitr(10, 1, 3, 'Eid al-Fitr', 'عيد الفطر المبارك', 'Aïd al-Fitr', '🎉'),
  dayOfArafah(12, 9, 9, 'Day of Arafah', 'يوم عرفة', "Jour d'Arafat", '🤲'),
  // Eid al-Adha and the days of Tashreeq
  eidAlAdha(12, 10, 13, 'Eid al-Adha', 'عيد الأضحى المبارك', 'Aïd al-Adha', '🐑');

  final int month;
  final int firstDay;
  final int lastDay;
  final String nameEn;
  final String nameAr;
  final String nameFr;
  final String emoji;

  const IslamicEvent(
    this.month,
    this.firstDay,
    this.lastDay,
    this.nameEn,
    this.nameAr,
    this.nameFr,
    this.emoji,
  );

  /// First day (kept for callers that used `day`).
  int get day => firstDay;

  bool matches(HijriDate date) =>
      date.month == month && date.day >= firstDay && date.day <= lastDay;

  String localizedName(String lang) => switch (lang) {
        'ar' => nameAr,
        'fr' => nameFr,
        _ => nameEn,
      };
}

/// Service for detecting Islamic events and Ramadan mode
class IslamicEventService {
  /// Ramadan is the 9th month in the Islamic calendar
  static const int ramadanMonth = 9;

  /// Shawwal is the 10th month (Eid al-Fitr)
  static const int shawwalMonth = 10;

  /// Dhul Hijjah is the 12th month (Eid al-Adha)
  static const int dhulHijjahMonth = 12;

  static String _lang(bool isArabic, String? lang) =>
      lang ?? (isArabic ? 'ar' : 'en');

  /// Check if current date is in Ramadan
  static bool isRamadan(HijriDate date) => date.month == ramadanMonth;

  /// Eid al-Fitr days (1–3 Shawwal)
  static bool isEidAlFitr(HijriDate date) => IslamicEvent.eidAlFitr.matches(date);

  /// Eid al-Adha + days of Tashreeq (10–13 Dhul Hijjah)
  static bool isEidAlAdha(HijriDate date) => IslamicEvent.eidAlAdha.matches(date);

  /// Check if it's Eid (either Fitr or Adha)
  static bool isEid(HijriDate date) => isEidAlFitr(date) || isEidAlAdha(date);

  /// Check if it's in the last 10 nights of Ramadan (Laylat al-Qadr period)
  static bool isLastTenNights(HijriDate date) =>
      date.month == ramadanMonth && date.day >= 20;

  /// The Islamic event today, if any
  static IslamicEvent? getCurrentEvent(HijriDate date) {
    for (final event in IslamicEvent.values) {
      if (event.matches(date)) return event;
    }
    return null;
  }

  /// Kept for compatibility: today's event (no look-ahead).
  static IslamicEvent? getUpcomingEvent(HijriDate date, {int withinDays = 7}) =>
      getCurrentEvent(date);

  /// Arabic "N days remain" with correct number agreement.
  static String _arabicDaysLeft(int n) {
    if (n == 1) return 'يوم واحد باقٍ من رمضان';
    if (n == 2) return 'يومان باقيان من رمضان';
    if (n <= 10) return '$n أيام باقية من رمضان';
    return '$n يومًا باقيًا من رمضان';
  }

  /// Ramadan status line. The month has 29 or 30 days (decided by the
  /// moon), so from the 29th on it says "last days" rather than a count.
  static String getRamadanStatus(
    HijriDate date, {
    required bool isArabic,
    String? lang,
  }) {
    if (!isRamadan(date)) return '';
    final l = _lang(isArabic, lang);
    final daysRemaining = 30 - date.day;

    if (date.day >= 29) {
      return switch (l) {
        'ar' => 'آخر أيام رمضان',
        'fr' => 'Derniers jours du Ramadan',
        _ => 'Last days of Ramadan',
      };
    }
    if (daysRemaining <= 10) {
      return switch (l) {
        'ar' => _arabicDaysLeft(daysRemaining),
        'fr' => daysRemaining == 1
            ? '1 jour restant du Ramadan'
            : '$daysRemaining jours restants du Ramadan',
        _ => daysRemaining == 1
            ? '1 day left in Ramadan'
            : '$daysRemaining days left in Ramadan',
      };
    }
    return switch (l) {
      'ar' => 'رمضان كريم',
      'fr' => 'Ramadan Moubarak',
      _ => 'Ramadan Kareem',
    };
  }

  /// Eid greeting
  static String getEidGreeting(
    HijriDate date, {
    required bool isArabic,
    String? lang,
  }) {
    final l = _lang(isArabic, lang);
    if (isEidAlFitr(date)) {
      return switch (l) {
        'ar' => 'عيد فطر مبارك! 🎉',
        'fr' => 'Aïd Moubarak ! 🎉',
        _ => 'Eid Mubarak! 🎉',
      };
    } else if (isEidAlAdha(date)) {
      return switch (l) {
        'ar' => 'عيد أضحى مبارك! 🐑',
        'fr' => 'Aïd Moubarak ! 🐑',
        _ => 'Eid Mubarak! 🐑',
      };
    }
    return '';
  }

  /// Special labels for Suhoor (Fajr) and Iftar (Maghrib) during Ramadan.
  static String? getRamadanPrayerLabel(
    String prayerName,
    HijriDate date, {
    required bool isArabic,
    String? lang,
  }) {
    if (!isRamadan(date)) return null;
    final l = _lang(isArabic, lang);
    switch (prayerName.toLowerCase()) {
      case 'fajr':
        return switch (l) { 'ar' => 'السحور', 'fr' => 'Suhoor', _ => 'Suhoor' };
      case 'maghrib':
        return switch (l) { 'ar' => 'الإفطار', 'fr' => 'Iftar', _ => 'Iftar' };
      default:
        return null;
    }
  }
}
