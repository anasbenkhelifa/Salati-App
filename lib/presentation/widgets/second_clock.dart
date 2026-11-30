import 'dart:async';
import 'package:flutter/widgets.dart';

/// A per-second wall clock for a screen, exposed as [clock] so only the
/// widgets that show live time rebuild (via [ValueListenableBuilder]) —
/// never the whole screen.
///
/// The clock only runs while the screen can be seen: it pauses when
/// [TickerMode] is off (another route covers it, or AppShell has swiped the
/// page off-screen) and while the app is not in the foreground, and jumps to
/// the current time as soon as it resumes. Ticks are aligned to the second
/// boundary so displayed seconds don't lag.
mixin SecondClockMixin<T extends StatefulWidget> on State<T> {
  /// Current time, updated once per second while visible.
  late final ValueNotifier<DateTime> clock = ValueNotifier(DateTime.now());

  Timer? _clockTimer;
  AppLifecycleListener? _clockLifecycle;
  bool _clockTickerEnabled = true;
  bool _clockAppResumed = true;

  /// Called on every tick (after [clock] updates). Override to react to
  /// coarse changes (a new day, the next prayer changing) with setState.
  @protected
  void onClockTick(DateTime now) {}

  @override
  void initState() {
    super.initState();
    final lifecycle = WidgetsBinding.instance.lifecycleState;
    _clockAppResumed =
        lifecycle == null || lifecycle == AppLifecycleState.resumed;
    _clockLifecycle = AppLifecycleListener(
      onStateChange: (state) {
        _clockAppResumed = state == AppLifecycleState.resumed;
        _syncClock();
      },
    );
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    // TickerMode.of is used (not valuesOf) to stay compatible with older
    // Flutter SDKs.
    // ignore: deprecated_member_use
    _clockTickerEnabled = TickerMode.of(context);
    _syncClock();
  }

  /// Whether the clock is currently ticking (visible and foreground).
  bool get isClockRunning => _clockTimer != null;

  void _syncClock() {
    final shouldRun = _clockTickerEnabled && _clockAppResumed;
    if (shouldRun && _clockTimer == null) {
      // Catch up right after the current frame (never setState mid-build)
      _clockTimer = Timer(Duration.zero, () {
        if (mounted) _tick();
      });
    } else if (!shouldRun) {
      _clockTimer?.cancel();
      _clockTimer = null;
    }
  }

  void _tick() {
    final now = DateTime.now();
    clock.value = now;
    onClockTick(now);
    // Next tick just after the next whole second
    _clockTimer = Timer(
      Duration(milliseconds: 1000 - now.millisecond + 5),
      () {
        if (mounted) _tick();
      },
    );
  }

  @override
  void dispose() {
    _clockTimer?.cancel();
    _clockTimer = null;
    _clockLifecycle?.dispose();
    clock.dispose();
    super.dispose();
  }
}
