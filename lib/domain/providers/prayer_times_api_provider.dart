import 'dart:async';
import 'package:flutter/widgets.dart';
import 'package:intl/intl.dart';
import 'package:geolocator/geolocator.dart';
import 'package:timezone/timezone.dart' as tz;
import '../../data/services/prayer_times_api_service.dart';
import '../../data/services/night_times.dart';
import '../../data/services/prayer_schedule.dart';
import '../../data/services/prayer_cache_builder.dart';
import '../../data/services/prayer_times_cache_service.dart';
import '../../data/services/bilingual_location_service.dart';
import '../../data/services/qibla_api_service.dart';
import '../../data/services/adhan_alarm_service.dart';
import '../../notification_manager.dart';
import '../../data/services/prayer_method_resolver.dart';
import '../../data/services/hijri_date_service.dart';
import 'qibla_provider.dart';

/// State for the prayer times data
enum PrayerDataState {
  loading,
  success,
  permissionDenied,
  locationDisabled,
  error,
  offline, // Using cached data, couldn't refresh
}

/// Provider to manage prayer times data from AlAdhan API using GPS
/// Implements OFFLINE-FIRST behavior: loads from cache first, only refreshes when needed
class PrayerTimesApiProvider extends ChangeNotifier with WidgetsBindingObserver {
  final PrayerTimesApiService _apiService = PrayerTimesApiService();
  final PrayerTimesCacheService _cacheService = PrayerTimesCacheService();
  final BilingualLocationService _locationService = BilingualLocationService();
  final QiblaApiService _qiblaApiService = QiblaApiService();

  PrayerDataState _state = PrayerDataState.loading;
  AlAdhanResponse? _response;
  String? _errorMessage;
  bool _isOfflineMode = false;

  // Settings
  CalculationMethodId _method = CalculationMethodId.mwl;
  bool _isManualMethod = false;
  MadhabId _madhab = MadhabId.shafi;
  bool _isManualMadhab = false;
  bool _elevationCorrection = false;
  // User's Hijri day offset (affects Umm al-Qura's Ramadan Isha rule)
  int _hijriOffset = 0;
  HighLatitudeRuleSetting _highLatRule = HighLatitudeRuleSetting.auto;
  PrayerTimeAdjustments _adjustments = const PrayerTimeAdjustments();

  HighLatitudeRuleSetting get highLatitudeRule => _highLatRule;
  PrayerTimeAdjustments get adjustments => _adjustments;

  // Location (from cache)
  double? _latitude;
  double? _longitude;
  double _elevation = 0; // GPS altitude in metres, for horizon-dip correction
  String _cityEn = '';
  String _cityAr = '';
  String _countryEn = '';
  String _countryAr = '';
  // Country of the current location ('' = unknown). Persisted so "Auto"
  // method detection works after a restart (it used to default to 'DZ' and
  // switch every user to the Algeria method).
  String _isoCountryCode = '';
  DateTime? _lastUpdatedAt;

  // Debug info
  String _requestUrl = '';
  String _deviceTimezone = '';
  bool _isFromCache = false;
  String? _prayerTimesDate;
  Timer? _midnightTimer;

  // Guard against concurrent location refresh calls
  bool _isRefreshingLocation = false;

  // Singleton instance
  static final PrayerTimesApiProvider instance = PrayerTimesApiProvider._internal();

  PrayerTimesApiProvider._internal() {
    WidgetsBinding.instance.addObserver(this);
    _setupMidnightTimer();
    HijriDateService.onOffsetChanged = onHijriOffsetChanged;
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _midnightTimer?.cancel();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      // If setup failed earlier (GPS off, permission denied, or the location
      // permission request collided with the notification dialog on first
      // run), retry now — the user may have just granted permission, and
      // dismissing any permission dialog triggers a resume.
      if (!_setupInProgress &&
          (_state == PrayerDataState.locationDisabled ||
              _state == PrayerDataState.permissionDenied ||
              (_state == PrayerDataState.error && _response == null))) {
        debugPrint('[PrayerTimesApiProvider] App resumed — retrying setup...');
        _firstTimeSetup();
        return;
      }
      _checkMidnightAndRefresh();
    }
  }

  void _checkMidnightAndRefresh() { // Dual-architecture refresh
    if (_prayerTimesDate == null || _latitude == null || _longitude == null) return;
    
    final today = DateFormat('yyyy-MM-dd', 'en_US').format(DateTime.now());
    if (_prayerTimesDate != today) {
      debugPrint('[PrayerTimesApiProvider] Midnight passed! Auto-refreshing prayer times...');
      _setupMidnightTimer(); // Re-schedule next midnight precisely
      _refreshPrayerTimesOnly(_latitude!, _longitude!, today);
    }
  }

  void _setupMidnightTimer() {
    _midnightTimer?.cancel();
    final now = DateTime.now();
    // Schedule exactly 1 second after midnight tomorrow
    final tomorrow = DateTime(now.year, now.month, now.day + 1, 0, 0, 1);
    final durationToMidnight = tomorrow.difference(now);
    
    _midnightTimer = Timer(durationToMidnight, () {
      debugPrint('[PrayerTimesApiProvider] Midnight Timer fired!');
      // Always re-arm: the check below returns early (setup not finished,
      // or fired early after a timezone change) without scheduling another
      _setupMidnightTimer();
      _checkMidnightAndRefresh();
    });
  }

  // Getters
  PrayerDataState get state => _state;
  AlAdhanResponse? get response => _response;
  String? get errorMessage => _errorMessage;
  CalculationMethodId get method => _method;
  bool get isManualMethod => _isManualMethod;
  MadhabId get madhab => _madhab;
  bool get isManualMadhab => _isManualMadhab;
  bool get elevationCorrection => _elevationCorrection;
  String get isoCountryCode => _isoCountryCode;

  /// Altitude used for the horizon-dip correction (0 when disabled).
  double get _effectiveElevation => _elevationCorrection ? _elevation : 0;
  double? get latitude => _latitude;
  double? get longitude => _longitude;
  String get requestUrl => _requestUrl;
  String get deviceTimezone => _deviceTimezone;
  bool get isFromCache => _isFromCache;
  bool get isOfflineMode => _isOfflineMode;
  DateTime? get lastUpdatedAt => _lastUpdatedAt;

  /// Get location name for Prayer Times screen (full: Country • City)
  String getLocationName(bool isArabic) {
    final city = isArabic ? _cityAr : _cityEn;
    final country = isArabic ? _countryAr : _countryEn;
    final fallback = isArabic ? 'الموقع الحالي' : 'Current Location';

    // A city-state, or a geocoder that answered with the country as the
    // locality, otherwise renders as "Singapore • Singapore".
    if (country.isNotEmpty &&
        city.isNotEmpty &&
        country.trim().toLowerCase() != city.trim().toLowerCase()) {
      return '$country • $city';
    }
    if (city.isNotEmpty) return city;
    return country.isNotEmpty ? country : fallback;
  }

  /// Get city-only name for notification
  String getCityOnly(bool isArabic) {
    if (isArabic) {
      return _cityAr.isNotEmpty ? _cityAr : _countryAr;
    } else {
      return _cityEn.isNotEmpty ? _cityEn : _countryEn;
    }
  }

  /// Get "last updated" display string
  String get lastUpdatedDisplay {
    if (_lastUpdatedAt == null) return '';
    final format = DateFormat('MMM d, HH:mm');
    return format.format(_lastUpdatedAt!);
  }

  // Legacy getters for backwards compatibility
  String get locationNameEn => getLocationName(false);
  String get locationNameAr => getLocationName(true);

  /// Instant-based schedule for the current prayer data (null if none).
  /// The single source of truth for "next prayer" / countdown logic.
  PrayerSchedule? get schedule {
    final r = _response;
    if (r == null) return null;
    DateTime? base;
    if (_prayerTimesDate != null) base = DateTime.tryParse(_prayerTimesDate!);
    return PrayerSchedule.fromTimings(
      r.timings,
      baseDate: base,
      previousDay: _previousDayTimings,
    );
  }

  /// The day before [_prayerTimesDate], from the multi-day cache (an Isha
  /// after midnight at high latitudes is still upcoming early next morning).
  AlAdhanTimings? _previousDayTimings;

  Future<void> _loadPreviousDayTimings() async {
    final base = _prayerTimesDate != null
        ? DateTime.tryParse(_prayerTimesDate!)
        : null;
    final day = base ?? DateTime.now();
    _previousDayTimings = await _cacheService
        .loadTimingsForDate(DateTime(day.year, day.month, day.day - 1));
  }

  /// The night relevant at [now]: last night (yesterday's Maghrib → today's
  /// Fajr) until today's Fajr, then tonight. Null without instants.
  NightTimes? nightAt(DateTime now) {
    final today = _response?.timings;
    if (today == null) return null;
    final fajrMs = today.fajrMs;
    final prev = _previousDayTimings;
    // prev must really be the night ending at today's Fajr (not a stale
    // day while the caches are being rebuilt)
    final prevFajr = prev?.nextFajrMs;
    if (fajrMs != null &&
        prev != null &&
        prevFajr != null &&
        (prevFajr - fajrMs).abs() < const Duration(minutes: 30).inMilliseconds &&
        now.millisecondsSinceEpoch < fajrMs) {
      final lastNight = NightTimes.fromTimings(prev);
      if (lastNight != null) return lastNight;
    }
    return NightTimes.fromTimings(today);
  }

  /// [instant] as wall-clock time at the prayer location (what the prayer
  /// list shows). Equals the device-local time unless the user picked a
  /// city in another timezone.
  DateTime locationWallClock(DateTime instant) {
    final tzName = _response?.meta.timezone ?? '';
    final loc =
        tzName.isEmpty ? null : PrayerTimesApiService.locationFor(tzName);
    return loc == null ? instant : tz.TZDateTime.from(instant, loc);
  }

  /// Get next prayer index (0=fajr, 1=dhuhr, 2=asr, 3=maghrib, 4=isha)
  int get nextPrayerIndex => schedule?.next(DateTime.now()).index ?? 0;

  /// Get countdown to next prayer
  Duration getCountdown() {
    final s = schedule;
    if (s == null) return Duration.zero;
    final now = DateTime.now();
    final d = s.next(now).time.difference(now);
    return d.isNegative ? Duration.zero : d;
  }

  /// Initialize - CACHE FIRST, instant rendering, background refresh
  /// Phase A: Load from cache immediately and notify
  /// Phase B: Background refresh (unawaited) if needed
  bool _initialized = false;

  Future<void> initialize() async {
    debugPrint('[PrayerTimesApiProvider] initialize() called');

    // Guard against multiple initializations
    if (_initialized) {
      debugPrint('[PrayerTimesApiProvider] Already initialized, skipping');
      return;
    }
    _initialized = true;

    _deviceTimezone = DateTime.now().timeZoneName;

    // Load settings synchronously-ish
    _method = await _cacheService.loadMethod();
    _isManualMethod = await _cacheService.loadIsManualMethod();
    _madhab = await _cacheService.loadMadhab();
    _isManualMadhab = await _cacheService.loadIsManualMadhab();
    _elevationCorrection = await _cacheService.loadElevationCorrection();
    _hijriOffset = await HijriDateService().getHijriOffset();
    _highLatRule = await _cacheService.loadHighLatitudeRule();
    _adjustments = await _cacheService.loadAdjustments();

    // Check if setup was already done
    final setupDone = await _cacheService.isSetupDone();
    debugPrint('[PrayerTimesApiProvider] setupDone=$setupDone');

    if (setupDone) {
      // PHASE A: Load cache immediately and notify UI
      await _loadFromCacheInstant();
      // PHASE B: Refresh in background if needed (unawaited)
      _refreshIfNeeded();
    } else {
      // FIRST RUN: Need GPS + network. Never awaited here — main() awaits
      // initialize(), and blocking would hold runApp() hostage behind the
      // permission dialog (black screen). The setup itself is triggered by
      // NotificationManager via ensureFirstTimeSetup() AFTER the
      // notification-permission flow settles, so the two permission dialogs
      // never collide. The timer is a safety net in case that path fails.
      debugPrint(
        '[PrayerTimesApiProvider] FIRST RUN - waiting for permission flow...',
      );
      _state = PrayerDataState.loading;
      notifyListeners();
      _scheduleSetupFallback();
    }
  }

  /// True while NotificationManager shows the notification-permission
  /// dialog; the setup fallback waits for it so the location dialog can't
  /// collide with it (which used up the one allowed location request).
  static bool permissionFlowActive = false;

  void _scheduleSetupFallback() {
    Timer(const Duration(seconds: 10), () {
      if (_state != PrayerDataState.loading || _response != null) return;
      if (permissionFlowActive || _setupInProgress) {
        _scheduleSetupFallback(); // dialog still open: check again later
        return;
      }
      debugPrint('[PrayerTimesApiProvider] Fallback: starting first-time setup');
      unawaited(_firstTimeSetup());
    });
  }

  /// Run first-time setup if it hasn't completed yet. Called by
  /// NotificationManager once the notification permission flow settles,
  /// sequencing the permission dialogs (notification → location).
  Future<void> ensureFirstTimeSetup() async {
    final setupDone = await _cacheService.isSetupDone();
    if (setupDone) return;
    await _firstTimeSetup();
  }

  /// Phase A: Load from cache immediately and notify UI - NO network calls
  Future<void> _loadFromCacheInstant() async {
    debugPrint('[PrayerTimesApiProvider] Loading from cache (instant)...');

    final cached = await _cacheService.loadAppState();
    if (cached == null) {
      // Cache damaged (e.g. partial backup restore): redo setup, but never
      // await it here — main() awaits initialize(), and setup can wait on
      // the location permission dialog + GPS (black screen / ANR).
      _state = PrayerDataState.loading;
      notifyListeners();
      unawaited(_firstTimeSetup());
      return;
    }

    // Set cached values IMMEDIATELY
    _latitude = cached.latitude;
    _longitude = cached.longitude;
    _elevation = cached.elevation;
    _cityEn = cached.cityEn;
    _cityAr = cached.cityAr;
    _countryEn = cached.countryEn;
    _countryAr = cached.countryAr;
    _method = cached.method;
    _isManualMethod = cached.isManualMethod;
    _madhab = cached.madhab;
    _isoCountryCode = cached.isoCountryCode;
    _lastUpdatedAt = cached.updatedAt;
    _response = cached.prayerTimes;
    _isFromCache = true;
    _prayerTimesDate = cached.prayerTimesDate;
    if (_response == null) {
      // Location known but no times (the cache-schema migration clears them
      // after an update): recalculate instead of showing a loader forever.
      _state = PrayerDataState.loading;
      notifyListeners();
      final today = DateFormat('yyyy-MM-dd', 'en_US').format(DateTime.now());
      unawaited(_refreshPrayerTimesOnly(_latitude!, _longitude!, today));
      return;
    }
    _state = PrayerDataState.success;
    await _loadPreviousDayTimings();

    // NOTIFY UI IMMEDIATELY - Home can now render with cached data
    notifyListeners();
    debugPrint('[PrayerTimesApiProvider] UI notified with cached data');

    // Schedule Adhan alarms from cached prayer times
    AdhanAlarmService.scheduleAllAlarms();
  }

  /// Force reload from cache - skips initialization guard
  /// Used by HomeScreen when it needs to retry loading after Prayer Times tab populated cache
  Future<void> reloadFromCache() async {
    debugPrint('[PrayerTimesApiProvider] reloadFromCache called');
    final setupDone = await _cacheService.isSetupDone();
    if (setupDone) {
      await _loadFromCacheInstant();
    }
  }

  /// Phase B: Background refresh - always recalculate to ensure params are fresh
  /// (e.g. Isha interval changes depending on Ramadan)
  void _refreshIfNeeded() {
    if (_response == null || _latitude == null || _longitude == null) return;

    // Always recalculate in background to pick up any parameter changes
    debugPrint(
      '[PrayerTimesApiProvider] Refreshing prayer times in background...',
    );
    final today = DateFormat('yyyy-MM-dd', 'en_US').format(DateTime.now());
    _refreshPrayerTimesOnly(_latitude!, _longitude!, today);
  }

  /// Number of days to pre-calculate ahead so alarms, the live notification
  /// and the widget stay exact while the app isn't opened (fully offline).
  /// ~55 KB of JSON; computed in a background isolate.
  static const int _daysToCacheAhead = prayerCacheDaysAhead;

  /// Bumped on every multi-day cache build; a build that finishes after a
  /// newer one started (location/method changed meanwhile) is discarded
  /// instead of overwriting fresher data.
  int _cacheGeneration = 0;

  /// Pre-calculate prayer times for the next [_daysToCacheAhead] days and
  /// store them date-keyed for the native side (alarms, foreground service,
  /// widget). Pure offline math - no network involved.
  ///
  /// Must complete BEFORE alarms are (re)scheduled so the native scheduler
  /// reads fresh data.
  Future<void> _cacheMultiDayPrayerTimes(double lat, double lng) async {
    final generation = ++_cacheGeneration;
    final method = _method;
    final madhab = _madhab;
    final elevation = _effectiveElevation;
    final hijriOffset = _hijriOffset;
    final highLatRule = _highLatRule;
    final adjustments = _adjustments.minutes;
    final now = DateTime.now();
    // Start at YESTERDAY: after midnight, yesterday's Isha (which can fall
    // after midnight at high latitudes) and the grace window still need it.
    final startDay = DateTime(now.year, now.month, now.day - 1);
    try {
      final byDate = await computePrayerTimesByDateInBackground(
        lat: lat,
        lng: lng,
        method: method,
        madhab: madhab,
        elevation: elevation,
        startDay: startDay,
        days: _daysToCacheAhead + 1,
        hijriOffsetDays: hijriOffset,
        highLatitudeRule: highLatRule,
        adjustments: adjustments,
      );
      if (generation != _cacheGeneration) {
        debugPrint('[PrayerTimesApiProvider] Discarding stale multi-day cache');
        return;
      }

      await _cacheService.savePrayerTimesByDate(byDate);
      await _loadPreviousDayTimings();

      // Keep the Hijri per-date cache in sync with the same offline window,
      // even when the live notification (its other refresher) is disabled
      await HijriDateService().cacheUpcomingDays();
    } catch (e) {
      debugPrint('[PrayerTimesApiProvider] Multi-day cache failed: $e');
    }
  }

  /// Refresh only prayer times using cached location (no GPS).
  /// Returns false if the calculation failed (state is set accordingly).
  Future<bool> _refreshPrayerTimesOnly(
    double lat,
    double lng,
    String dateStr,
  ) async {
    debugPrint(
      '[PrayerTimesApiProvider] Refreshing prayer times for $dateStr...',
    );

    try {
      final response = await _apiService.fetchPrayerTimesByCoordinates(
        latitude: lat,
        longitude: lng,
        method: _method,
        madhab: _madhab,
        date: DateTime.now(),
        elevation: _effectiveElevation,
        isoCountryCode: _isoCountryCode,
        hijriOffsetDays: _hijriOffset,
        highLatitudeRule: _highLatRule,
        adjustments: _adjustments,
      );

      _response = response;
      _requestUrl = response.requestUrl;
      _isFromCache = false;
      _isOfflineMode = false;
      _prayerTimesDate = dateStr;
      _state = PrayerDataState.success;
      // The day before is now the old "today": load it right away rather
      // than after the slow multi-day rebuild below
      await _loadPreviousDayTimings();

      // Update cache with new prayer times
      await _cacheService.updatePrayerTimes(
        prayerTimes: response,
        prayerTimesDate: dateStr,
      );

      // Refresh the 30-day offline cache BEFORE rescheduling so the native
      // scheduler picks up exact per-date times
      await _cacheMultiDayPrayerTimes(lat, lng);

      // Reschedule alarms so they match the freshly calculated times
      AdhanAlarmService.scheduleAllAlarms();

      debugPrint('[PrayerTimesApiProvider] Prayer times refreshed');
      notifyListeners();
      return true;
    } catch (e) {
      // The calculation is fully offline, so a failure here is a calculation
      // error (never "no internet"). Keep any existing times on screen.
      debugPrint('[PrayerTimesApiProvider] Calculation failed, keeping cached times: $e');
      _isOfflineMode = true;
      if (_response != null) {
        _state = PrayerDataState.offline;
      } else {
        _state = PrayerDataState.error;
        _errorMessage = 'calculationFailed';
      }
      notifyListeners();
      return false;
    }
  }

  /// Re-entry guard: dialogs trigger app resumes which trigger retries —
  /// without this, a retry could start a second setup mid-flight.
  bool _setupInProgress = false;

  /// Whether setup has already auto-requested location permission this
  /// session (Android only allows two denials before blocking the dialog).
  bool _hasRequestedLocationPermission = false;

  /// First time setup - requires GPS and network
  Future<void> _firstTimeSetup() async {
    if (_setupInProgress) {
      debugPrint('[PrayerTimesApiProvider] Setup already in progress');
      return;
    }
    _setupInProgress = true;
    try {
      await _firstTimeSetupInner();
    } catch (e) {
      // A permission request that collides with another plugin's dialog can
      // throw (or time out). Land in permissionDenied so the resume-retry
      // and the error-state UI both offer a way forward — never stay stuck
      // in loading.
      debugPrint('[PrayerTimesApiProvider] Setup permission phase failed: $e');
      _state = PrayerDataState.permissionDenied;
      _errorMessage = 'locationPermissionDenied';
      notifyListeners();
    } finally {
      _setupInProgress = false;
    }
  }

  Future<void> _firstTimeSetupInner() async {
    debugPrint('[PrayerTimesApiProvider] First time setup...');

    // Check location services
    debugPrint('[PrayerTimesApiProvider] Checking location services...');
    final serviceEnabled = await Geolocator.isLocationServiceEnabled();
    debugPrint(
      '[PrayerTimesApiProvider] Location services enabled: $serviceEnabled',
    );
    if (!serviceEnabled) {
      _state = PrayerDataState.locationDisabled;
      _errorMessage = 'locationServicesDisabled';
      notifyListeners();
      return;
    }

    // Check permission
    debugPrint('[PrayerTimesApiProvider] Checking location permission...');
    var permission = await Geolocator.checkPermission();
    debugPrint('[PrayerTimesApiProvider] Current permission: $permission');
    if (permission == LocationPermission.denied) {
      // Auto-request only ONCE per session. Android permanently blocks the
      // dialog after two denials, and the resume-retry used to fire a second
      // request right after the user denied the first — burning both prompts
      // and leaving the GPS button dead ("location unavailable") forever.
      if (_hasRequestedLocationPermission) {
        _state = PrayerDataState.permissionDenied;
        _errorMessage = 'locationPermissionDenied';
        notifyListeners();
        return;
      }
      _hasRequestedLocationPermission = true;
      debugPrint('[PrayerTimesApiProvider] Requesting permission...');
      // Timeout: a request colliding with another permission dialog can
      // hang forever; recover instead of freezing first-run
      permission = await Geolocator.requestPermission()
          .timeout(const Duration(seconds: 60));
      debugPrint(
        '[PrayerTimesApiProvider] Permission after request: $permission',
      );
      if (permission == LocationPermission.denied) {
        _state = PrayerDataState.permissionDenied;
        _errorMessage = 'locationPermissionDenied';
        notifyListeners();
        return;
      }
    }

    if (permission == LocationPermission.deniedForever) {
      _state = PrayerDataState.permissionDenied;
      _errorMessage = 'locationPermissionDeniedForever';
      notifyListeners();
      return;
    }

    // Get GPS location - OPTIMIZED: try last known first, then fresh
    try {
      debugPrint('[PrayerTimesApiProvider] Getting location...');

      Position? position;

      // Try last known position first for instant result — but only a
      // recent, reasonably precise one (as in 3.0.2): Android can hand back a
      // fix that is hours old from a place the user has since left, which
      // would silently give prayer times for the wrong location.
      try {
        final last = await Geolocator.getLastKnownPosition();
        if (last != null &&
            DateTime.now().difference(last.timestamp).abs() <
                const Duration(minutes: 15) &&
            last.accuracy <= 5000) {
          position = last;
          debugPrint(
            '[PrayerTimesApiProvider] Using recent last known position',
          );
        }
      } catch (e) {
        debugPrint('[PrayerTimesApiProvider] No last known position: $e');
      }

      // If no last known, get fresh position (reduced timeout: 8s instead of 15s)
      position ??= await Geolocator.getCurrentPosition(
        locationSettings: const LocationSettings(
          accuracy: LocationAccuracy.medium, // Medium is faster than high
          timeLimit: Duration(seconds: 8),
        ),
      );

      _latitude = position.latitude;
      _longitude = position.longitude;
      _elevation = position.altitude; // metres above sea level (for horizon dip)
      debugPrint(
        '[PrayerTimesApiProvider] Got position: $_latitude, $_longitude, alt=${_elevation}m',
      );

      // OPTIMIZATION: Resolve location first to get country code
      final today = DateFormat('yyyy-MM-dd', 'en_US').format(DateTime.now());

      debugPrint('[PrayerTimesApiProvider] Resolving location & country code...');
      final location = await _locationService.getLocationNames(
        position.latitude,
        position.longitude,
      );

      if (location != null) {
        final loc = location;
        _cityEn = loc.cityEn;
        _cityAr = loc.cityAr;
        _countryEn = loc.countryEn;
        _countryAr = loc.countryAr;
        // Country → method & Asr school (unless chosen manually)
        await _applyCountry(loc.isoCountryCode);
      }

      debugPrint('[PrayerTimesApiProvider] Fetching data in parallel using resolved method...');
      final results = await Future.wait([
        // 1. Prayer times
        _apiService.fetchPrayerTimesByCoordinates(
          latitude: position.latitude,
          longitude: position.longitude,
          method: _method,
          madhab: _madhab,
          date: DateTime.now(),
          elevation: _effectiveElevation,
          isoCountryCode: _isoCountryCode,
          hijriOffsetDays: _hijriOffset,
          highLatitudeRule: _highLatRule,
          adjustments: _adjustments,
        ),
        // 2. Qibla (from IslamicAPI - included in prayer times response but fetch separately for reliability)
        _qiblaApiService.fetchQiblaDirection(
          latitude: position.latitude,
          longitude: position.longitude,
        ),
      ], eagerError: false);

      // Process results
      final response = results[0] as AlAdhanResponse;
      final qiblaResponse = results[1];

      _response = response;
      _requestUrl = response.requestUrl;
      _isFromCache = false;
      _lastUpdatedAt = DateTime.now();
      _prayerTimesDate = today;

      // Save to cache (AWAIT during first-time setup to ensure data persists)
      await _cacheService.saveAppState(
        latitude: position.latitude,
        longitude: position.longitude,
        elevation: _elevation, // raw GPS altitude (used only if enabled)
        cityEn: _cityEn,
        cityAr: _cityAr,
        countryEn: _countryEn,
        countryAr: _countryAr,
        prayerTimes: response,
        prayerTimesDate: today,
        method: _method,
        isManualMethod: _isManualMethod,
        madhab: _madhab,
      );

      // Save qibla direction
      if (qiblaResponse is QiblaResponse) {
        _cacheService.saveQiblaDirection(qiblaResponse.direction);
      }

      // Reinitialize Qibla so it picks up the new location/direction
      QiblaProvider.instance?.initialize();

      _state = PrayerDataState.success;

      // Build the 30-day offline cache before the notification service starts
      // (starting it schedules the native alarms)
      await _cacheMultiDayPrayerTimes(position.latitude, position.longitude);

      // CRITICAL: Mark setup as done so NotificationManager will start
      await _cacheService.markSetupDone();

      // Start live notification now that setup is complete
      await NotificationManager.instance?.refreshFromCache();

      debugPrint(
        '[PrayerTimesApiProvider] First time setup complete (optimized)',
      );
    } catch (e) {
      _state = PrayerDataState.error;
      _errorMessage = 'setupFailed';
      debugPrint('[PrayerTimesApiProvider] First time setup error: $e');
    }

    notifyListeners();
  }

  /// Remember the location's country and, unless the user chose them
  /// manually, pick the country's usual calculation method and Asr school.
  Future<void> _applyCountry(String iso) async {
    if (iso.isEmpty) return;
    _isoCountryCode = iso.toUpperCase();
    await _cacheService.saveIsoCountry(_isoCountryCode);
    if (!_isManualMethod) {
      _method = PrayerMethodResolver.resolveFromCountry(_isoCountryCode);
    }
    if (!_isManualMadhab) {
      _madhab = PrayerMethodResolver.resolveMadhab(_isoCountryCode);
    }
  }

  /// Manually refresh location - ONLY called when user taps "Update Location"
  Future<bool> refreshLocation() async {
    if (_isRefreshingLocation) {
      debugPrint('[PrayerTimesApiProvider] Refresh already in progress, ignoring');
      return false;
    }
    _isRefreshingLocation = true;
    debugPrint('[PrayerTimesApiProvider] Manual location refresh requested...');
    // First-run setup that failed (GPS timeout…) and is completed by Retry:
    // NotificationManager skipped its start then and must start now.
    final wasSetUp = await _cacheService.isSetupDone();

    final previousState = _state;
    _state = PrayerDataState.loading;
    notifyListeners();

    try {
      // Check location services
      final serviceEnabled = await Geolocator.isLocationServiceEnabled();
      if (!serviceEnabled) {
        throw Exception('Location services disabled');
      }

      // Check permission
      var permission = await Geolocator.checkPermission();
      if (permission == LocationPermission.denied) {
        permission = await Geolocator.requestPermission();
      }
      if (permission == LocationPermission.deniedForever) {
        // Android won't show the dialog anymore (two denials) — take the
        // user to app settings where they can grant it manually
        await Geolocator.openAppSettings();
        throw Exception('Location permission permanently denied');
      }
      if (permission == LocationPermission.denied) {
        throw Exception('Location permission denied');
      }

      // Get fresh GPS location (reduced timeout: 8s). If the provider throttles
      // or times out — common when stationary and tapping repeatedly, the OS
      // blocks fresh fixes as "too fast"/"too close" — fall back to the last
      // known position, which is never throttled and accurate enough here.
      Position? position;
      try {
        position = await Geolocator.getCurrentPosition(
          locationSettings: const LocationSettings(
            accuracy: LocationAccuracy.medium, // Medium is faster
            timeLimit: Duration(seconds: 8),
          ),
        );
      } catch (e) {
        debugPrint(
          '[PrayerTimesApiProvider] Fresh fix failed ($e), using last known...',
        );
        position = await Geolocator.getLastKnownPosition();
      }

      if (position == null) {
        throw Exception('No location available (fresh fix throttled, no cached fix)');
      }

      final prevLat = _latitude;
      final prevLng = _longitude;
      _latitude = position.latitude;
      _longitude = position.longitude;
      _elevation = position.altitude; // metres above sea level (for horizon dip)

      // OPTIMIZATION: Resolve location first to get country code
      final today = DateFormat('yyyy-MM-dd', 'en_US').format(DateTime.now());

      debugPrint('[PrayerTimesApiProvider] Resolving location & country code...');
      final location = await _locationService.getLocationNames(
        position.latitude,
        position.longitude,
      );

      if (location != null) {
        final loc = location;
        _cityEn = loc.cityEn;
        _cityAr = loc.cityAr;
        _countryEn = loc.countryEn;
        _countryAr = loc.countryAr;
        // Country → method & Asr school (unless chosen manually)
        await _applyCountry(loc.isoCountryCode);
      } else if (prevLat == null ||
          prevLng == null ||
          (prevLat - position.latitude).abs() > 0.1 ||
          (prevLng - position.longitude).abs() > 0.1) {
        // Reverse geocoding failed (offline / no Google services) and the
        // user moved >~10 km: don't keep showing the OLD city's name for the
        // NEW coordinates. The UI falls back to "Current location".
        _cityEn = '';
        _cityAr = '';
        _countryEn = '';
        _countryAr = '';
      }

      debugPrint('[PrayerTimesApiProvider] Fetching data in parallel using resolved method...');
      final results = await Future.wait([
        // 1. Prayer times
        _apiService.fetchPrayerTimesByCoordinates(
          latitude: position.latitude,
          longitude: position.longitude,
          method: _method,
          madhab: _madhab,
          date: DateTime.now(),
          elevation: _effectiveElevation,
          isoCountryCode: _isoCountryCode,
          hijriOffsetDays: _hijriOffset,
          highLatitudeRule: _highLatRule,
          adjustments: _adjustments,
        ),
        // 2. Qibla
        _qiblaApiService.fetchQiblaDirection(
          latitude: position.latitude,
          longitude: position.longitude,
        ),
      ], eagerError: false);

      // Process results
      final response = results[0] as AlAdhanResponse;
      final qiblaResponse = results[1];

      _response = response;
      _requestUrl = response.requestUrl;
      _isFromCache = false;
      _isOfflineMode = false;
      _lastUpdatedAt = DateTime.now();
      _prayerTimesDate = today;

      // Save to cache (don't await)
      _cacheService.saveAppState(
        latitude: position.latitude,
        longitude: position.longitude,
        elevation: _elevation, // raw GPS altitude (used only if enabled)
        cityEn: _cityEn,
        cityAr: _cityAr,
        countryEn: _countryEn,
        countryAr: _countryAr,
        prayerTimes: response,
        prayerTimesDate: today,
        method: _method,
        isManualMethod: _isManualMethod,
        madhab: _madhab,
      );

      _state = PrayerDataState.success;
      notifyListeners();

      // Rebuild the 30-day offline cache for the new location, then reschedule
      // the native alarms (previously alarms kept the old location's times
      // until the next midnight refresh)
      await _cacheMultiDayPrayerTimes(position.latitude, position.longitude);
      AdhanAlarmService.scheduleAllAlarms();
      if (!wasSetUp) await NotificationManager.instance?.refreshFromCache();

      // Update Qibla provider
      if (qiblaResponse is QiblaResponse) {
        final dir = qiblaResponse.direction;
        _cacheService.saveQiblaDirection(dir);
        QiblaProvider.instance?.refreshFromNewLocation(
          position.latitude,
          position.longitude,
          dir,
        );
      }

      debugPrint(
        '[PrayerTimesApiProvider] Location refresh complete (optimized)',
      );
      return true;
    } catch (e) {
      debugPrint('[PrayerTimesApiProvider] Location refresh failed: $e');
      _state = previousState;
      _errorMessage = 'locationUpdateFailed';
      notifyListeners();
      return false;
    } finally {
      _isRefreshingLocation = false;
    }
  }

  /// Update calculation method and refetch
  Future<void> setMethod(CalculationMethodId method, {bool isManual = true}) async {
    if (_method != method || _isManualMethod != isManual) {
      _method = method;
      _isManualMethod = isManual;
      await _cacheService.saveMethod(method, isManual: isManual);

      // Refresh prayer times with new method (using cached location)
      if (_latitude != null && _longitude != null) {
        final today = DateFormat('yyyy-MM-dd', 'en_US').format(DateTime.now());
        await _refreshPrayerTimesOnly(_latitude!, _longitude!, today);
      }
    }
  }

  /// Automatically resolve method based on the location's country.
  Future<void> autoDetectMethod() async {
    if (_isoCountryCode.isEmpty && _latitude != null && _longitude != null) {
      // Country unknown (e.g. geocoding failed earlier): try again now.
      final loc = await _locationService.getLocationNames(_latitude!, _longitude!);
      if (loc != null && loc.isoCountryCode.isNotEmpty) {
        _isoCountryCode = loc.isoCountryCode.toUpperCase();
        await _cacheService.saveIsoCountry(_isoCountryCode);
      }
    }
    final detectedMethod = _isoCountryCode.isEmpty
        ? _method // still unknown: keep the current method, just mark it auto
        : PrayerMethodResolver.resolveFromCountry(_isoCountryCode);
    await setMethod(detectedMethod, isManual: false);
  }

  /// Update madhab (Asr school) and refetch. [isManual]=false lets future
  /// location changes pick the country's usual school again.
  Future<void> setMadhab(MadhabId madhab, {bool isManual = true}) async {
    if (_madhab != madhab || _isManualMadhab != isManual) {
      _madhab = madhab;
      _isManualMadhab = isManual;
      await _cacheService.saveMadhab(madhab, isManual: isManual);

      // Refresh prayer times with new madhab (using cached location)
      if (_latitude != null && _longitude != null) {
        final today = DateFormat('yyyy-MM-dd', 'en_US').format(DateTime.now());
        await _refreshPrayerTimesOnly(_latitude!, _longitude!, today);
      }
    }
  }

  /// The user changed the Hijri day offset: re-apply it to Hijri-dependent
  /// calculation rules (Umm al-Qura's Ramadan Isha) and refetch.
  Future<void> onHijriOffsetChanged() async {
    final offset = await HijriDateService().getHijriOffset();
    if (offset == _hijriOffset) return;
    _hijriOffset = offset;
    if (_latitude != null && _longitude != null) {
      final today = DateFormat('yyyy-MM-dd', 'en_US').format(DateTime.now());
      await _refreshPrayerTimesOnly(_latitude!, _longitude!, today);
    }
  }

  /// Change how Fajr/Isha are bounded at high latitudes and refetch.
  Future<void> setHighLatitudeRule(HighLatitudeRuleSetting rule) async {
    if (rule == _highLatRule) return;
    _highLatRule = rule;
    notifyListeners(); // tiles update now; times follow after recalculation
    await _cacheService.saveHighLatitudeRule(rule);
    await _recalculate();
  }

  /// Change the per-prayer minute offsets and refetch.
  Future<void> setAdjustments(PrayerTimeAdjustments adjustments) async {
    _adjustments = adjustments;
    notifyListeners(); // tiles update now; times follow after recalculation
    await _cacheService.saveAdjustments(adjustments);
    await _recalculate();
  }

  Future<void> _recalculate() async {
    if (_latitude != null && _longitude != null) {
      final today = DateFormat('yyyy-MM-dd', 'en_US').format(DateTime.now());
      await _refreshPrayerTimesOnly(_latitude!, _longitude!, today);
    } else {
      notifyListeners();
    }
  }

  /// Enable/disable the GPS-altitude horizon-dip correction and refetch.
  Future<void> setElevationCorrection(bool enabled) async {
    if (_elevationCorrection == enabled) return;
    _elevationCorrection = enabled;
    await _cacheService.saveElevationCorrection(enabled);
    if (_latitude != null && _longitude != null) {
      final today = DateFormat('yyyy-MM-dd', 'en_US').format(DateTime.now());
      await _refreshPrayerTimesOnly(_latitude!, _longitude!, today);
    }
  }

  /// Request permission and retry (for first-time setup)
  Future<void> requestPermission() async {
    if (_setupInProgress) return;
    // Show the loader while retrying: the error card used to stay on screen
    // for the whole (up to 8 s) location attempt, so Retry looked dead.
    // Every path of _firstTimeSetup sets a final state.
    _state = PrayerDataState.loading;
    _errorMessage = null;
    notifyListeners();
    try {
      await Geolocator.requestPermission();
    } catch (e) {
      debugPrint('[PrayerTimesApiProvider] Permission request failed: $e');
    }
    await _firstTimeSetup();
  }

  /// Open app settings
  Future<void> openAppSettings() async {
    await Geolocator.openAppSettings();
  }

  /// Open location settings
  Future<void> openLocationSettings() async {
    await Geolocator.openLocationSettings();
  }

  /// Set manual location from place picker (no GPS).
  ///
  /// The prayer times for the new place are calculated FIRST; nothing (in
  /// memory or on disk) is changed unless that succeeds, so a failed
  /// calculation never leaves the new city's name showing the old city's
  /// times and alarms.
  Future<bool> setManualLocation({
    required double lat,
    required double lng,
    required String cityAr,
    required String cityEn,
    required String countryAr,
    required String countryEn,
    String isoCountryCode = '',
  }) async {
    debugPrint(
      '[PrayerTimesApiProvider] setManualLocation: $cityEn, $countryEn ($lat, $lng), iso=$isoCountryCode',
    );

    final previousState = _state;
    _state = PrayerDataState.loading;
    notifyListeners();

    // Auto-resolve the calculation method from the chosen country (e.g. an
    // Algerian city → Algeria method with its calibrated offsets), unless the
    // user has explicitly picked a method. Mirrors the GPS path.
    final newIso = isoCountryCode.isNotEmpty
        ? isoCountryCode.toUpperCase()
        : _isoCountryCode;
    final newMethod = (!_isManualMethod && isoCountryCode.isNotEmpty)
        ? PrayerMethodResolver.resolveFromCountry(isoCountryCode)
        : _method;
    final newMadhab = (!_isManualMadhab && isoCountryCode.isNotEmpty)
        ? PrayerMethodResolver.resolveMadhab(isoCountryCode)
        : _madhab;

    final AlAdhanResponse response;
    try {
      response = await _apiService.fetchPrayerTimesByCoordinates(
        latitude: lat,
        longitude: lng,
        method: newMethod,
        madhab: newMadhab,
        date: DateTime.now(),
        elevation: 0, // manual city: no GPS altitude → no horizon-dip correction
        isoCountryCode: newIso,
        hijriOffsetDays: _hijriOffset,
        highLatitudeRule: _highLatRule,
        adjustments: _adjustments,
      );
    } catch (e) {
      debugPrint('[PrayerTimesApiProvider] setManualLocation calculation failed: $e');
      // Nothing was changed — restore the previous state.
      _state = _response != null ? previousState : PrayerDataState.error;
      if (_response == null) _errorMessage = 'calculationFailed';
      notifyListeners();
      return false;
    }

    try {
      // Commit in-memory state
      _latitude = lat;
      _longitude = lng;
      _elevation = 0;
      _cityAr = cityAr.isNotEmpty ? cityAr : cityEn;
      _cityEn = cityEn.isNotEmpty ? cityEn : cityAr;
      _countryAr = countryAr.isNotEmpty ? countryAr : countryEn;
      _countryEn = countryEn.isNotEmpty ? countryEn : countryAr;
      _lastUpdatedAt = DateTime.now();
      _isoCountryCode = newIso;
      await _cacheService.saveIsoCountry(newIso);
      if (newMethod != _method) {
        _method = newMethod;
        await _cacheService.saveMethod(_method, isManual: false);
      }
      if (newMadhab != _madhab) {
        _madhab = newMadhab;
        await _cacheService.saveMadhab(_madhab, isManual: false);
      }

      // Save to cache with manual source
      await _cacheService.saveManualLocation(
        lat: lat,
        lng: lng,
        cityAr: _cityAr,
        cityEn: _cityEn,
        countryAr: _countryAr,
        countryEn: _countryEn,
      );

      final today = DateFormat('yyyy-MM-dd', 'en_US').format(DateTime.now());
      _response = response;
      _requestUrl = response.requestUrl;
      _prayerTimesDate = today;
      await _cacheService.updatePrayerTimes(
        prayerTimes: response,
        prayerTimesDate: today,
      );

      // Rebuild the multi-day native cache for the new place BEFORE alarms
      // are rescheduled (refreshFromCache below reschedules them).
      await _cacheMultiDayPrayerTimes(lat, lng);
      AdhanAlarmService.scheduleAllAlarms();

      // GPS-less onboarding: a manual city completes first-run setup just
      // like the GPS path does, so alarms + live notification start without
      // location permission ever being granted
      await _cacheService.markSetupDone();
      await NotificationManager.instance?.refreshFromCache();

      // Qibla by coordinates (pure math, offline)
      try {
        final qiblaResponse = await _qiblaApiService.fetchQiblaDirection(
          latitude: lat,
          longitude: lng,
        );
        await _cacheService.saveQiblaDirection(qiblaResponse.direction);
        QiblaProvider.instance?.refreshFromNewLocation(
          lat,
          lng,
          qiblaResponse.direction,
        );
      } catch (e) {
        debugPrint('[PrayerTimesApiProvider] Qibla fetch failed: $e');
      }

      _isFromCache = false;
      _isOfflineMode = false;
      _state = PrayerDataState.success;
      notifyListeners();

      debugPrint('[PrayerTimesApiProvider] Manual location set successfully');
      return true;
    } catch (e) {
      debugPrint('[PrayerTimesApiProvider] setManualLocation failed: $e');
      // Times for the new place were calculated and are in memory; keep them
      // visible even if a cache write failed.
      _state = PrayerDataState.success;
      _errorMessage = e.toString();
      notifyListeners();
      return true;
    }
  }
}
