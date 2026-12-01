import 'dart:async';
import 'dart:math' as math;
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_compass/flutter_compass.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../../data/services/analytics_service.dart';
import '../../data/services/prayer_times_cache_service.dart';
import '../../data/services/qibla_api_service.dart';

/// State for the Qibla data
enum QiblaDataState {
  loading,
  success,
  noLocationCached, // User needs to set up location via Prayer Times
  noQiblaCached, // Location exists but the bearing couldn't be computed
  noCompass,
  error,
}

/// Whether the device delivers usable compass headings.
enum _CompassStatus { unknown, available, unavailable }

/// Qibla compass state — OFFLINE-FIRST, one shared instance.
///
/// Does NOT request GPS: it uses the location cached by Prayer Times and
/// computes the bearing locally. The magnetometer is only listened to while
/// the Qibla page is the active page AND the app is in the foreground.
class QiblaProvider extends ChangeNotifier with WidgetsBindingObserver {
  final QiblaApiService _apiService = QiblaApiService();
  final PrayerTimesCacheService _cacheService = PrayerTimesCacheService();

  static final QiblaProvider _shared = QiblaProvider._internal();

  /// The shared instance (never null; the nullable type keeps existing
  /// `QiblaProvider.instance?.` call sites valid).
  static QiblaProvider? get instance => _shared;

  /// Returns the shared instance.
  factory QiblaProvider() => _shared;

  QiblaProvider._internal() {
    WidgetsBinding.instance.addObserver(this);
  }

  /// Source of compass events; replaceable in tests.
  @visibleForTesting
  static Stream<CompassEvent>? Function() compassEvents =
      () => FlutterCompass.events;

  /// No heading within this window after listening starts = no compass.
  /// (Mutable for tests only.)
  @visibleForTesting
  static Duration compassProbeTimeout = const Duration(seconds: 3);

  /// A heading that has not changed by even a hundredth of a degree over
  /// [frozenMinEvents] events spanning [frozenWindow] comes from a stub
  /// sensor. (Mutable for tests only.)
  @visibleForTesting
  static int frozenMinEvents = 25;
  @visibleForTesting
  static Duration frozenWindow = const Duration(seconds: 5);

  QiblaDataState _state = QiblaDataState.loading;
  double? _qiblaBearing; // True-north bearing to the Kaaba (0-360)
  double _rawHeading = 0; // Raw device heading, true north (0-360)
  double _smoothedHeading = 0; // Smoothed heading for display (0-360)
  double _unwrappedHeading = 0; // Smoothed heading without 360° wrapping
  bool _hasHeading = false;
  double _declination = 0; // Magnetic → true north correction (east +)
  double? _latitude;
  double? _longitude;
  String? _errorMessage;
  bool _isFromCache = false;
  String _requestUrl = '';
  _CompassStatus _compassStatus = _CompassStatus.unknown;
  bool _isAligned = false;
  final bool _isUpdating = false; // Non-blocking update indicator
  bool _hapticsLoaded = false;
  Future<void>? _initializing;

  StreamSubscription<CompassEvent>? _compassSubscription;
  Timer? _probeTimer;
  DateTime _lastUpdateTime = DateTime.fromMillisecondsSinceEpoch(0);

  // Frozen-sensor detection
  double? _firstRawHeading;
  DateTime? _firstEventAt;
  int _eventCount = 0;

  // Haptics
  bool _compassHapticsEnabled = true;
  int? _lastTickStep;
  int _lastTickMs = 0;
  static const int _tickStepDegrees = 5; // one soft tick per 5° turned
  static const int _tickThrottleMs = 200; // and never more than 5 per second

  // Page visibility - sensors only run while Qibla is the active page
  bool _isQiblaActive = false;
  bool get isQiblaActive => _isQiblaActive;

  // App lifecycle state - stop compass when app is backgrounded
  AppLifecycleState _appLifecycleState = AppLifecycleState.resumed;
  AppLifecycleState get appLifecycleState => _appLifecycleState;

  bool get compassHapticsEnabled => _compassHapticsEnabled;

  // Smoothing settings
  static const double _smoothingAlpha = 0.22;
  static const int _minUpdateIntervalMs = 55; // ~18 FPS
  static const double _minChangeDegrees = 0.5;

  // Alignment thresholds with hysteresis
  static const double _alignOnThreshold = 2.0;
  static const double _alignOffThreshold = 4.0;

  // Getters
  QiblaDataState get state => _state;
  double? get qiblaBearing => _qiblaBearing;
  double get rawHeading => _rawHeading;
  double get smoothedHeading => _smoothedHeading;
  double? get latitude => _latitude;
  double? get longitude => _longitude;
  String? get errorMessage => _errorMessage;
  bool get isFromCache => _isFromCache;
  String get requestUrl => _requestUrl;
  bool get hasCompass => _compassStatus != _CompassStatus.unavailable;
  bool get isAligned => _isAligned;

  /// The live compass dial is on screen and locked onto the Qibla (drives
  /// the screen-edge glow). Never true for the numeric-bearing fallback.
  bool get showsAlignment =>
      _isAligned && _isQiblaActive && _state == QiblaDataState.success;
  bool get isUpdating => _isUpdating;

  /// Magnetic declination applied to the raw heading (degrees, east +).
  double get declination => _declination;

  /// Whether at least one real heading has been received.
  bool get hasHeading => _hasHeading;

  /// Get the heading as integer degrees (0-359) for center display
  int get headingDegrees => _smoothedHeading.round() % 360;

  /// Dial rotation in turns, unwrapped: crossing north never makes the
  /// dial spin the long way round (359° → 1° is +2°, not −358°).
  double get dialTurns => -_unwrappedHeading / 360;

  /// Get the rotation for the compass dial (in radians)
  double get dialRotationRadians => -_unwrappedHeading * (math.pi / 180);

  /// Normalize angle to [0, 360)
  static double _normalizeAngle360(double angle) {
    final a = angle % 360;
    return a < 0 ? a + 360 : a;
  }

  /// Calculate shortest angular difference (handles wrap-around), (-180, 180]
  static double _shortestAngleDiff(double from, double to) {
    var diff = (to - from) % 360;
    if (diff > 180) diff -= 360;
    if (diff <= -180) diff += 360;
    return diff;
  }

  /// Load compass haptics setting from SharedPreferences
  Future<void> _loadHapticsSetting() async {
    if (_hapticsLoaded) return;
    try {
      final prefs = await SharedPreferences.getInstance();
      _compassHapticsEnabled = prefs.getBool('compass_haptics_enabled') ?? true;
      _hapticsLoaded = true;
    } catch (e) {
      debugPrint('[QiblaProvider] Error loading haptics setting: $e');
    }
  }

  /// Set compass haptics enabled/disabled and save
  Future<void> setCompassHaptics(bool enabled) async {
    _hapticsLoaded = true;
    if (_compassHapticsEnabled == enabled) return;
    _compassHapticsEnabled = enabled;
    notifyListeners();
    AnalyticsService.instance.logCompassHapticsToggled(enabled);

    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setBool('compass_haptics_enabled', enabled);
    } catch (e) {
      debugPrint('[QiblaProvider] Error saving haptics setting: $e');
    }
  }

  /// Load the haptics preference (for settings screens) without touching
  /// the Qibla state or sensors.
  Future<void> loadSettings() async {
    final wasLoaded = _hapticsLoaded;
    await _loadHapticsSetting();
    if (!wasLoaded) notifyListeners();
  }

  /// Load (or reload) the cached location and bearing — CACHE-FIRST, no
  /// GPS. Never shows a loading state once a bearing is known, and never
  /// starts the sensors by itself: that only happens while the Qibla page
  /// is active.
  Future<void> initialize() {
    return _initializing ??= _doInitialize().whenComplete(() {
      _initializing = null;
    });
  }

  Future<void> _doInitialize() async {
    if (_qiblaBearing == null && _state != QiblaDataState.loading) {
      _state = QiblaDataState.loading;
      notifyListeners();
    }

    await _loadHapticsSetting();
    await _loadFromCache();
    _syncCompass();
  }

  QiblaDataState get _readyState =>
      _compassStatus == _CompassStatus.unavailable
          ? QiblaDataState.noCompass
          : QiblaDataState.success;

  /// Load qibla from cache - uses cached location from Prayer Times
  Future<void> _loadFromCache() async {
    final appState = await _cacheService.loadAppState();

    if (appState == null) {
      if (_qiblaBearing == null) {
        _state = QiblaDataState.noLocationCached;
        _errorMessage = 'locationNotSetDesc';
        notifyListeners();
      }
      return;
    }

    _setLocation(appState.latitude, appState.longitude);

    // Always recompute from the cached coordinates: it's pure offline math
    // and keeps the bearing in sync with the location.
    await _computeBearing();
  }

  void _setLocation(double latitude, double longitude) {
    _latitude = latitude;
    _longitude = longitude;
    try {
      _declination = WorldMagneticModel.declination(latitude, longitude);
    } catch (e) {
      debugPrint('[QiblaProvider] Declination failed: $e');
      _declination = 0;
    }
  }

  /// Compute the bearing locally (adhan package) and cache it.
  Future<void> _computeBearing() async {
    if (_latitude == null || _longitude == null) {
      _state = QiblaDataState.noLocationCached;
      notifyListeners();
      return;
    }

    try {
      final response = await _apiService.fetchQiblaDirection(
        latitude: _latitude!,
        longitude: _longitude!,
      );
      _qiblaBearing = response.direction;
      _isFromCache = response.isFromCache;
      _requestUrl = response.requestUrl;
      await _cacheService.saveQiblaDirection(response.direction);
      _state = _readyState;
      _errorMessage = null;
    } catch (e) {
      debugPrint('[QiblaProvider] Failed to compute qibla: $e');
      final cached = await _cacheService.loadQiblaDirection();
      if (cached != null) {
        _qiblaBearing = cached;
        _isFromCache = true;
        _state = _readyState;
      } else if (_qiblaBearing == null) {
        _state = QiblaDataState.noQiblaCached;
        _errorMessage = 'qiblaUnavailableDesc';
      }
    }
    notifyListeners();
  }

  /// Refresh qibla when location is updated (called by Prayer Times provider)
  void refreshFromNewLocation(
    double latitude,
    double longitude,
    double qiblaDirection,
  ) {
    _setLocation(latitude, longitude);
    _qiblaBearing = qiblaDirection;
    _isFromCache = false;
    _state = _readyState;
    _errorMessage = null;
    _syncCompass();
    notifyListeners();
  }

  /// Start or stop the sensor so it runs only while it is actually needed.
  void _syncCompass() {
    final shouldListen =
        _isQiblaActive &&
        _appLifecycleState == AppLifecycleState.resumed &&
        _qiblaBearing != null;
    if (shouldListen) {
      _startCompassListening();
    } else {
      _stopCompassListening();
    }
  }

  /// Start listening to compass events
  void _startCompassListening() {
    if (_compassSubscription != null) return;

    final stream = compassEvents();
    if (stream == null) {
      _markCompassUnavailable();
      return;
    }

    _firstRawHeading = null;
    _firstEventAt = null;
    _eventCount = 0;
    _lastUpdateTime = DateTime.fromMillisecondsSinceEpoch(0);

    _compassSubscription = stream.listen(
      _onCompassEvent,
      onError: (Object e) {
        debugPrint('[QiblaProvider] Compass error: $e');
        _markCompassUnavailable();
      },
      cancelOnError: true,
    );

    // A real sensor reports within a few hundred ms; silence means none.
    if (_compassStatus != _CompassStatus.available) {
      _probeTimer?.cancel();
      _probeTimer = Timer(compassProbeTimeout, () {
        if (_eventCount == 0) _markCompassUnavailable();
      });
    }
  }

  void _markCompassUnavailable() {
    _probeTimer?.cancel();
    _probeTimer = null;
    _compassSubscription?.cancel();
    _compassSubscription = null;
    _compassStatus = _CompassStatus.unavailable;
    _isAligned = false;
    if (_qiblaBearing != null) _state = QiblaDataState.noCompass;
    notifyListeners();
  }

  void _markCompassAvailable() {
    if (_compassStatus == _CompassStatus.available) return;
    _compassStatus = _CompassStatus.available;
    _probeTimer?.cancel();
    _probeTimer = null;
    if (_qiblaBearing != null) _state = QiblaDataState.success;
  }

  void _onCompassEvent(CompassEvent event) {
    final magnetic = event.heading;
    if (magnetic == null || magnetic.isNaN || _qiblaBearing == null) return;
    if (!_isQiblaActive) return;

    final now = DateTime.now();

    // Detect stub sensors that report one constant value forever.
    _eventCount++;
    if (_compassStatus != _CompassStatus.available) {
      _firstRawHeading ??= magnetic;
      _firstEventAt ??= now;
      if ((magnetic - _firstRawHeading!).abs() > 0.01) {
        _markCompassAvailable();
      } else if (_eventCount >= frozenMinEvents &&
          now.difference(_firstEventAt!) >= frozenWindow) {
        _markCompassUnavailable();
        return;
      }
    }

    final elapsed = now.difference(_lastUpdateTime).inMilliseconds;
    if (elapsed < _minUpdateIntervalMs) return;

    final trueHeading = _normalizeAngle360(magnetic + _declination);
    _rawHeading = trueHeading;

    if (!_hasHeading) {
      // First reading: jump straight there instead of sweeping from 0°.
      _hasHeading = true;
      _unwrappedHeading = trueHeading;
      _smoothedHeading = trueHeading;
    } else {
      // EMA smoothing on the unwrapped heading (shortest signed delta)
      final diff = _shortestAngleDiff(_smoothedHeading, trueHeading);
      if (diff.abs() < _minChangeDegrees) return;
      _unwrappedHeading += _smoothingAlpha * diff;
      _smoothedHeading = _normalizeAngle360(_unwrappedHeading);
    }
    _lastUpdateTime = now;

    final canHaptic =
        _appLifecycleState == AppLifecycleState.resumed &&
        _isQiblaActive &&
        _compassHapticsEnabled;

    // Alignment check with hysteresis
    final absError = _shortestAngleDiff(_smoothedHeading, _qiblaBearing!).abs();
    if (_isAligned) {
      if (absError >= _alignOffThreshold) _isAligned = false;
    } else if (absError <= _alignOnThreshold) {
      _isAligned = true;
      // One firm pulse when locking onto the Qibla
      if (canHaptic) HapticFeedback.heavyImpact();
    }

    // Soft, rate-limited tick while turning
    final step = (_unwrappedHeading / _tickStepDegrees).floor();
    if (canHaptic && _lastTickStep != null && step != _lastTickStep) {
      final nowMs = now.millisecondsSinceEpoch;
      if (nowMs - _lastTickMs >= _tickThrottleMs && !_isAligned) {
        HapticFeedback.selectionClick();
        _lastTickMs = nowMs;
      }
    }
    _lastTickStep = step;

    notifyListeners();
  }

  /// Stop listening to compass events
  void _stopCompassListening() {
    _probeTimer?.cancel();
    _probeTimer = null;
    if (_compassSubscription != null) {
      _compassSubscription?.cancel();
      _compassSubscription = null;
      // Reset haptic state to prevent a burst on resume, and jump to the
      // first new reading instead of sweeping from the stale heading
      _lastTickStep = null;
      _lastTickMs = 0;
      _hasHeading = false;
    }
  }

  /// Set Qibla page active/inactive - controls compass and haptics
  void setActive(bool active) {
    if (_isQiblaActive == active) return;
    _isQiblaActive = active;

    if (active) {
      // A sensor that was missing may have been a fluke (e.g. app started
      // in the background): probe again each time the page opens.
      if (_compassStatus == _CompassStatus.unavailable) {
        _compassStatus = _CompassStatus.unknown;
      }
      if (_state == QiblaDataState.noLocationCached ||
          _state == QiblaDataState.noQiblaCached ||
          _state == QiblaDataState.error ||
          _state == QiblaDataState.loading) {
        initialize();
        return;
      }
    } else {
      _isAligned = false;
    }
    _syncCompass();
    // Lets the screen stop its alignment ripple when the page is left
    notifyListeners();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    onAppLifecycleChanged(state);
  }

  /// Handle app lifecycle changes - stop compass when app goes to background
  void onAppLifecycleChanged(AppLifecycleState state) {
    if (_appLifecycleState == state) return;
    _appLifecycleState = state;
    _syncCompass();
  }

  /// Soft refresh from cache (on resume) - no GPS, no network
  Future<void> softRefresh() => initialize();

  /// Reset all state (tests only).
  @visibleForTesting
  void resetForTesting() {
    _stopCompassListening();
    _state = QiblaDataState.loading;
    _qiblaBearing = null;
    _latitude = null;
    _longitude = null;
    _declination = 0;
    _compassStatus = _CompassStatus.unknown;
    _hasHeading = false;
    _unwrappedHeading = 0;
    _smoothedHeading = 0;
    _isAligned = false;
    _isQiblaActive = false;
    _appLifecycleState = AppLifecycleState.resumed;
    _hapticsLoaded = false;
    _initializing = null;
    compassEvents = () => FlutterCompass.events;
    compassProbeTimeout = const Duration(seconds: 3);
    frozenMinEvents = 25;
    frozenWindow = const Duration(seconds: 5);
    _compassHapticsEnabled = true;
    _lastTickStep = null;
    _lastTickMs = 0;
  }
}

// ───────────────────────── Magnetic declination (WMM2025) ─────────────────

/// Offline World Magnetic Model (WMM2025, NOAA/BGS — public domain) used to
/// turn the compass's *magnetic* heading into a *true* heading, since the
/// Qibla bearing is measured from true north.
///
/// Full degree/order-12 spherical-harmonic synthesis — the same model and
/// coefficients Android's `GeomagneticField` uses — so it agrees with the
/// official calculator to well under 0.1° (the model itself is good to
/// ~0.5° in populated areas). Valid 2025.0–2030.0; outside that window the
/// secular variation is clamped to the nearest edge rather than extrapolated.
class WorldMagneticModel {
  WorldMagneticModel._();

  static const double _epoch = 2025.0;
  static const int _maxDegree = 12;

  /// WGS-84 ellipsoid and the geomagnetic reference radius (km).
  static const double _a = 6378.137;
  static const double _f = 1 / 298.257223563;
  static const double _refRadius = 6371.2;

  /// Rows of (g, h, ġ, ḣ) in nT and nT/yr for n = 1..12, m = 0..n, from
  /// WMM.COF 2025 (released 2024-11-13).
  // dart format off
  static const List<double> _coef = [
    -29351.8, 0.0, 12.0, 0.0, -1410.8, 4545.4, 9.7, -21.5,
    -2556.6, 0.0, -11.6, 0.0, 2951.1, -3133.6, -5.2, -27.7,
    1649.3, -815.1, -8.0, -12.1, 1361.0, 0.0, -1.3, 0.0,
    -2404.1, -56.6, -4.2, 4.0, 1243.8, 237.5, 0.4, -0.3,
    453.6, -549.5, -15.6, -4.1, 895.0, 0.0, -1.6, 0.0,
    799.5, 278.6, -2.4, -1.1, 55.7, -133.9, -6.0, 4.1,
    -281.1, 212.0, 5.6, 1.6, 12.1, -375.6, -7.0, -4.4,
    -233.2, 0.0, 0.6, 0.0, 368.9, 45.4, 1.4, -0.5,
    187.2, 220.2, 0.0, 2.2, -138.7, -122.9, 0.6, 0.4,
    -142.0, 43.0, 2.2, 1.7, 20.9, 106.1, 0.9, 1.9,
    64.4, 0.0, -0.2, 0.0, 63.8, -18.4, -0.4, 0.3,
    76.9, 16.8, 0.9, -1.6, -115.7, 48.8, 1.2, -0.4,
    -40.9, -59.8, -0.9, 0.9, 14.9, 10.9, 0.3, 0.7,
    -60.7, 72.7, 0.9, 0.9, 79.5, 0.0, 0.0, 0.0,
    -77.0, -48.9, -0.1, 0.6, -8.8, -14.4, -0.1, 0.5,
    59.3, -1.0, 0.5, -0.8, 15.8, 23.4, -0.1, 0.0,
    2.5, -7.4, -0.8, -1.0, -11.1, -25.1, -0.8, 0.6,
    14.2, -2.3, 0.8, -0.2, 23.2, 0.0, -0.1, 0.0,
    10.8, 7.1, 0.2, -0.2, -17.5, -12.6, 0.0, 0.5,
    2.0, 11.4, 0.5, -0.4, -21.7, -9.7, -0.1, 0.4,
    16.9, 12.7, 0.3, -0.5, 15.0, 0.7, 0.2, -0.6,
    -16.8, -5.2, 0.0, 0.3, 0.9, 3.9, 0.2, 0.2,
    4.6, 0.0, 0.0, 0.0, 7.8, -24.8, -0.1, -0.3,
    3.0, 12.2, 0.1, 0.3, -0.2, 8.3, 0.3, -0.3,
    -2.5, -3.3, -0.3, 0.3, -13.1, -5.2, 0.0, 0.2,
    2.4, 7.2, 0.3, -0.1, 8.6, -0.6, -0.1, -0.2,
    -8.7, 0.8, 0.1, 0.4, -12.9, 10.0, -0.1, 0.1,
    -1.3, 0.0, 0.1, 0.0, -6.4, 3.3, 0.0, 0.0,
    0.2, 0.0, 0.1, 0.0, 2.0, 2.4, 0.1, -0.2,
    -1.0, 5.3, 0.0, 0.1, -0.6, -9.1, -0.3, -0.1,
    -0.9, 0.4, 0.0, 0.1, 1.5, -4.2, -0.1, 0.0,
    0.9, -3.8, -0.1, -0.1, -2.7, 0.9, 0.0, 0.2,
    -3.9, -9.1, 0.0, 0.0, 2.9, 0.0, 0.0, 0.0,
    -1.5, 0.0, 0.0, 0.0, -2.5, 2.9, 0.0, 0.1,
    2.4, -0.6, 0.0, 0.0, -0.6, 0.2, 0.0, 0.1,
    -0.1, 0.5, -0.1, 0.0, -0.6, -0.3, 0.0, 0.0,
    -0.1, -1.2, 0.0, 0.1, 1.1, -1.7, -0.1, 0.0,
    -1.0, -2.9, -0.1, 0.0, -0.2, -1.8, -0.1, 0.0,
    2.6, -2.3, -0.1, 0.0, -2.0, 0.0, 0.0, 0.0,
    -0.2, -1.3, 0.0, 0.0, 0.3, 0.7, 0.0, 0.0,
    1.2, 1.0, 0.0, -0.1, -1.3, -1.4, 0.0, 0.1,
    0.6, 0.0, 0.0, 0.0, 0.6, 0.6, 0.1, 0.0,
    0.5, -0.1, 0.0, 0.0, -0.1, 0.8, 0.0, 0.0,
    -0.4, 0.1, 0.0, 0.0, -0.2, -1.0, -0.1, 0.0,
    -1.3, 0.1, 0.0, 0.0, -0.7, 0.2, -0.1, -0.1,
  ];
  // dart format on

  /// Magnetic declination in degrees (east positive) at the given geodetic
  /// position and sea-level height, for [date] (defaults to now).
  static double declination(
    double latitude,
    double longitude, {
    DateTime? date,
    double heightKm = 0,
  }) {
    final when = date ?? DateTime.now();
    final yearStart = DateTime.utc(when.year);
    final yearLength =
        DateTime.utc(when.year + 1).difference(yearStart).inSeconds;
    final decimalYear =
        when.year + when.toUtc().difference(yearStart).inSeconds / yearLength;
    final dt = (decimalYear - _epoch).clamp(0.0, 5.0);

    // Keep away from the poles, where declination is undefined and the
    // Legendre derivative below divides by cos(latitude).
    final lat = latitude.clamp(-89.9, 89.9) * math.pi / 180;
    final lon = longitude * math.pi / 180;

    // Geodetic → geocentric spherical coordinates.
    const e2 = _f * (2 - _f);
    final sinLat = math.sin(lat);
    final rc = _a / math.sqrt(1 - e2 * sinLat * sinLat);
    final p = (rc + heightKm) * math.cos(lat);
    final z = (rc * (1 - e2) + heightKm) * sinLat;
    final r = math.sqrt(p * p + z * z);
    final latC = math.asin(z / r);

    // Schmidt semi-normalised associated Legendre functions of
    // x = sin(geocentric latitude), and their derivatives w.r.t. latitude.
    final x = math.sin(latC);
    final s = math.cos(latC);
    final pnm = List.generate(
      _maxDegree + 1,
      (_) => List.filled(_maxDegree + 1, 0.0),
    );
    // Unnormalised Ferrers functions (no Condon–Shortley phase).
    pnm[0][0] = 1;
    for (var m = 0; m <= _maxDegree; m++) {
      if (m > 0) pnm[m][m] = (2 * m - 1) * s * pnm[m - 1][m - 1];
      if (m + 1 <= _maxDegree) pnm[m + 1][m] = (2 * m + 1) * x * pnm[m][m];
      for (var n = m + 2; n <= _maxDegree; n++) {
        pnm[n][m] =
            ((2 * n - 1) * x * pnm[n - 1][m] - (n + m - 1) * pnm[n - 2][m]) /
            (n - m);
      }
    }

    double factorial(int k) {
      var v = 1.0;
      for (var i = 2; i <= k; i++) {
        v *= i;
      }
      return v;
    }

    var bx = 0.0; // northward (geocentric)
    var by = 0.0; // eastward
    var bz = 0.0; // downward
    var row = 0;
    for (var n = 1; n <= _maxDegree; n++) {
      final ratio = math.pow(_refRadius / r, n + 2).toDouble();
      for (var m = 0; m <= n; m++, row++) {
        final g = _coef[row * 4] + dt * _coef[row * 4 + 2];
        final h = _coef[row * 4 + 1] + dt * _coef[row * 4 + 3];
        final norm = math.sqrt(
          (m == 0 ? 1 : 2) * factorial(n - m) / factorial(n + m),
        );
        final pn = norm * pnm[n][m];
        final pPrev = n - 1 >= m ? norm * pnm[n - 1][m] : 0.0;
        // dP/dφ = -(n·x·P(n,m) − (n+m)·P(n−1,m)) / cos φ
        final dpn = -(n * x * pn - (n + m) * pPrev) / s;
        final cosM = math.cos(m * lon);
        final sinM = math.sin(m * lon);
        final gh = g * cosM + h * sinM;
        bx += -ratio * gh * dpn;
        by += ratio * m * (g * sinM - h * cosM) * pn / s;
        bz += -(n + 1) * ratio * gh * pn;
      }
    }

    // Rotate the northward component from geocentric to geodetic frame.
    final psi = latC - lat;
    final north = bx * math.cos(psi) - bz * math.sin(psi);
    return math.atan2(by, north) * 180 / math.pi;
  }
}
