import 'package:adhan_app/core/tour/app_tour_service.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// On phones without a working magnetometer the Qibla dial (the tour's first
/// target) turns into the "no compass" card a few seconds in. The coach-mark
/// library then calls skip() by itself; that must not end the whole tour.
class _Host extends StatefulWidget {
  const _Host({super.key, required this.target});
  final GlobalKey target;
  @override
  State<_Host> createState() => _HostState();
}

class _HostState extends State<_Host> {
  bool showTarget = true;
  void hideTarget() => setState(() => showTarget = false);
  @override
  Widget build(BuildContext context) => Center(
        child: showTarget
            ? SizedBox(key: widget.target, width: 120, height: 120)
            : const SizedBox(width: 120, height: 120),
      );
}

void main() {
  testWidgets('a step whose target disappears does not end the tour',
      (tester) async {
    SharedPreferences.setMockInitialValues({});
    final target = GlobalKey();
    final host = GlobalKey<_HostState>();
    await tester.pumpWidget(MaterialApp(home: Scaffold(body: _Host(key: host, target: target))));

    AppTourService.running.value = true;
    var stepDone = false;
    AppTourService.debugShowStep(host.currentContext!, target)
        .then((_) => stepDone = true);
    for (var i = 0; i < 20; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    expect(find.text('Skip'), findsOneWidget);
    expect(find.text('Next'), findsOneWidget);

    // The dial goes away (no compass)
    host.currentState!.hideTarget();
    await tester.pump(const Duration(seconds: 1));
    // The next rebuild of the coach mark (on CI: the tap on Next) finds the
    // target gone and makes the library skip by itself
    await tester.tap(find.text('Next'), warnIfMissed: false);
    for (var i = 0; i < 20; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    await tester.pump(const Duration(seconds: 1));
    await tester.pump(const Duration(seconds: 1));

    expect(stepDone, isTrue, reason: 'the step ends…');
    expect(AppTourService.running.value, isTrue, reason: '…but the tour goes on');
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getBool('tour_completed'), isNot(true));
    AppTourService.running.value = false;
  });

  testWidgets('tapping Skip still ends the tour', (tester) async {
    SharedPreferences.setMockInitialValues({});
    final target = GlobalKey();
    final host = GlobalKey<_HostState>();
    await tester.pumpWidget(MaterialApp(home: Scaffold(body: _Host(key: host, target: target))));

    AppTourService.running.value = true;
    var stepDone = false;
    AppTourService.debugShowStep(host.currentContext!, target)
        .then((_) => stepDone = true);
    for (var i = 0; i < 20; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    await tester.tap(find.text('Skip'));
    await tester.pump(const Duration(seconds: 1));

    expect(stepDone, isTrue);
    expect(AppTourService.running.value, isFalse);
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getBool('tour_completed'), isTrue);
  });
}
