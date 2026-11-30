import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart' show AppLifecycleState;
import 'package:flutter_compass/flutter_compass.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:adhan_app/domain/providers/qibla_provider.dart';

CompassEvent heading(double deg) => CompassEvent.fromList([deg, deg, 5]);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('WorldMagneticModel (WMM2025)', () {
    test('matches the NOAA reference value (Seattle, 2025.25)', () {
      // pygeomag / NOAA calculator: 15.0656° E at 47.6205, -122.3493
      final d = WorldMagneticModel.declination(
        47.6205,
        -122.3493,
        date: DateTime.utc(2025, 4, 2, 7, 30), // ≈ 2025.25
      );
      expect(d, closeTo(15.0656, 0.02));
    });

    test('agrees with published declinations of major cities (±1.5°)', () {
      final when = DateTime.utc(2025, 7, 1);
      const expected = {
        'Paris': [48.8566, 2.3522, 1.9],
        'London': [51.5074, -0.1278, 1.0],
        'New York': [40.7128, -74.0060, -12.6],
        'Los Angeles': [34.0522, -118.2437, 11.4],
        'Sydney': [-33.8688, 151.2093, 12.8],
        'Tokyo': [35.6762, 139.6503, -7.9],
        'Cape Town': [-33.9249, 18.4241, -26.4],
        'São Paulo': [-23.5505, -46.6333, -21.8],
      };
      expected.forEach((city, v) {
        final d = WorldMagneticModel.declination(v[0], v[1], date: when);
        expect(d, closeTo(v[2], 1.5), reason: city);
      });
    });

    test('is finite at the poles and on the antimeridian', () {
      for (final p in [
        [90.0, 0.0],
        [-90.0, 0.0],
        [0.0, 180.0],
        [0.0, -180.0],
      ]) {
        final d = WorldMagneticModel.declination(p[0], p[1]);
        expect(d.isFinite, isTrue);
      }
    });
  });

  group('QiblaProvider compass', () {
    late QiblaProvider provider;
    late StreamController<CompassEvent> events;
    late List<String> haptics;

    setUp(() async {
      SharedPreferences.setMockInitialValues({
        'cached_lat': 35.5559,
        'cached_lng': 6.1741,
        'compass_haptics_enabled': true,
      });
      provider = QiblaProvider.instance!..resetForTesting();
      events = StreamController<CompassEvent>.broadcast();
      QiblaProvider.compassEvents = () => events.stream;

      haptics = [];
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(SystemChannels.platform, (call) async {
        if (call.method == 'HapticFeedback.vibrate') {
          haptics.add(call.arguments as String);
        }
        return null;
      });
      await provider.initialize();
    });

    tearDown(() {
      provider.resetForTesting();
      events.close();
    });

    test('loads the bearing offline without touching the sensor', () {
      expect(provider.state, QiblaDataState.success);
      // Great-circle initial bearing Batna → Kaaba ≈ 106.6° (true north)
      expect(provider.qiblaBearing, closeTo(106.6, 0.2));
      expect(events.hasListener, isFalse,
          reason: 'sensor must stay off while Qibla is not the active page');
    });

    test('listens only while active and in the foreground', () {
      provider.setActive(true);
      expect(events.hasListener, isTrue);
      provider.onAppLifecycleChanged(AppLifecycleState.paused);
      expect(events.hasListener, isFalse);
      provider.onAppLifecycleChanged(AppLifecycleState.resumed);
      expect(events.hasListener, isTrue);
      provider.setActive(false);
      expect(events.hasListener, isFalse);
    });

    test('no events within the probe window → noCompass, with onError too',
        () async {
      QiblaProvider.compassProbeTimeout = const Duration(milliseconds: 150);
      provider.setActive(true);
      await pumpEvents(ms: 250);
      expect(provider.state, QiblaDataState.noCompass);
      expect(provider.hasCompass, isFalse);
      expect(events.hasListener, isFalse, reason: 'gave up on the sensor');

      // Re-opening the page probes again; a stream error also means "none"
      provider.setActive(false);
      provider.setActive(true);
      events.addError(Exception('sensor unavailable'));
      await pumpEvents();
      expect(provider.state, QiblaDataState.noCompass);
    });

    test('a heading frozen to one value → noCompass', () async {
      QiblaProvider.frozenMinEvents = 8;
      QiblaProvider.frozenWindow = const Duration(milliseconds: 500);
      provider.setActive(true);
      for (var i = 0; i < 12; i++) {
        events.add(heading(42.0));
        await pumpEvents(ms: 60);
      }
      expect(provider.state, QiblaDataState.noCompass);
    });

    test('a late real sensor recovers from noCompass', () async {
      QiblaProvider.compassProbeTimeout = const Duration(milliseconds: 100);
      provider.setActive(true);
      await pumpEvents(ms: 200);
      expect(provider.state, QiblaDataState.noCompass);
      provider.setActive(false);
      provider.setActive(true);
      events.add(heading(100));
      await pumpEvents(ms: 60);
      events.add(heading(103));
      await pumpEvents(ms: 60);
      expect(provider.state, QiblaDataState.success);
    });

    test('moving headings → available, true heading = magnetic + declination',
        () async {
      provider.setActive(true);
      events.add(heading(10.0));
      await pumpEvents();
      events.add(heading(10.5));
      await pumpEvents();
      expect(provider.state, QiblaDataState.success);
      expect(provider.hasHeading, isTrue);
      final expectedTrue = (10.0 + provider.declination) % 360;
      expect(provider.headingDegrees, closeTo(expectedTrue, 1.0));
    });

    test('crossing north turns the dial a few degrees, not a full turn',
        () async {
      provider.setActive(true);
      final decl = provider.declination;
      // Magnetic readings chosen so the TRUE heading goes 358° → 2°
      events.add(heading(358 - decl));
      await pumpEvents(ms: 80);
      final before = provider.dialTurns;
      for (var i = 0; i < 25; i++) {
        events.add(heading((2 - decl) % 360));
        await pumpEvents(ms: 80);
      }
      final delta = (provider.dialTurns - before).abs() * 360;
      expect(delta, lessThan(10), reason: 'dial moved $delta° for a 4° turn');
      expect(provider.headingDegrees, anyOf(inInclusiveRange(0, 5), 360));
    });

    test('one haptic pulse on alignment, none when haptics are off',
        () async {
      provider.setActive(true);
      final qibla = provider.qiblaBearing!;
      final decl = provider.declination;
      // Start far away, then sit on the Qibla bearing
      events.add(heading((qibla + 90 - decl) % 360));
      await pumpEvents(ms: 80);
      for (var i = 0; i < 40; i++) {
        events.add(heading((qibla - decl) % 360));
        await pumpEvents(ms: 70);
      }
      expect(provider.isAligned, isTrue);
      final impacts = haptics.where((h) => h.contains('heavyImpact')).length;
      expect(impacts, 1);

      // Haptics disabled: nothing at all
      provider.setActive(false);
      await provider.setCompassHaptics(false);
      haptics.clear();
      provider.setActive(true);
      events.add(heading((qibla + 90 - decl) % 360));
      await pumpEvents(ms: 80);
      for (var i = 0; i < 40; i++) {
        events.add(heading((qibla - decl) % 360));
        await pumpEvents(ms: 70);
      }
      expect(haptics, isEmpty);
    }, timeout: const Timeout(Duration(seconds: 30)));
  });
}

Future<void> pumpEvents({int ms = 0}) =>
    Future<void>.delayed(Duration(milliseconds: ms));
