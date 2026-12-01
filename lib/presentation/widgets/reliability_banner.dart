import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../core/localization/strings.dart';
import '../../core/theme/app_theme.dart';
import '../../data/services/reliability_service.dart';
import '../screens/reliability_screen.dart';
import 'pressable_scale.dart';

/// Cached result of [ReliabilityService.check] shared by the reliability
/// screen, its Controls tile and the Prayer Times banner.
///
/// The check is one platform-channel call; it runs when a surface asks for
/// it (open, resume, pull-to-refresh), never from `build`, and the issue
/// list is computed once per check.
class ReliabilityStatus extends ChangeNotifier {
  ReliabilityStatus._();
  static final ReliabilityStatus instance = ReliabilityStatus._();

  /// Native check; replaceable in tests.
  @visibleForTesting
  static Future<ReliabilityReport?> Function() checker =
      ReliabilityService.check;

  /// Opens a settings page for a fix target; replaceable in tests.
  @visibleForTesting
  static Future<bool> Function(String target) settingsOpener =
      ReliabilityService.openSettings;

  /// Clock; replaceable in tests.
  @visibleForTesting
  static DateTime Function() now = DateTime.now;

  /// Non-forced refreshes within this window reuse the cached result.
  static const Duration _minInterval = Duration(seconds: 30);

  /// Pref: comma-joined ids of the critical issues the user dismissed the
  /// banner for. A different set of critical issues shows it again.
  static const String dismissedKey = 'reliability_banner_dismissed';

  ReliabilityReport? _report;
  List<ReliabilityIssue> _issues = const [];
  DateTime? _checkedAt;
  Future<void>? _running;
  String _dismissed = '';
  bool _dismissLoaded = false;

  /// Whether at least one check has finished.
  bool get hasChecked => _checkedAt != null;

  /// A check is in flight.
  bool get isChecking => _running != null;

  /// Null after a check on non-Android devices or when the check failed.
  ReliabilityReport? get report => _report;

  /// Problems from the last check, most severe first.
  List<ReliabilityIssue> get issues => _issues;

  List<ReliabilityIssue> get criticalIssues =>
      _issues.where((i) => i.severity == ReliabilitySeverity.critical).toList();

  String get _criticalSignature =>
      (criticalIssues.map((i) => i.id).toList()..sort()).join(',');

  /// The Prayer Times banner should be shown.
  bool get showBanner {
    if (!_dismissLoaded) return false;
    final sig = _criticalSignature;
    return sig.isNotEmpty && sig != _dismissed;
  }

  /// Re-run the check. Without [force], a result younger than 30 s is
  /// reused. Concurrent calls share one check.
  Future<void> refresh({bool force = false}) {
    final running = _running;
    if (running != null) return running;
    final at = _checkedAt;
    if (!force && at != null && now().difference(at) < _minInterval) {
      return Future.value();
    }
    return _running = _run();
  }

  Future<void> _run() async {
    ReliabilityReport? report;
    try {
      report = await checker();
    } catch (e) {
      debugPrint('[ReliabilityStatus] check failed: $e');
    }
    SharedPreferences? prefs;
    try {
      prefs = await SharedPreferences.getInstance();
    } catch (_) {}
    if (!_dismissLoaded) {
      _dismissed = prefs?.getString(dismissedKey) ?? '';
      _dismissLoaded = true;
    }
    _report = report;
    _issues = report?.issues(now()) ?? const [];
    _checkedAt = now();
    // Everything critical got fixed: a later problem shows the banner again
    if (_criticalSignature.isEmpty && _dismissed.isNotEmpty) {
      _dismissed = '';
      try {
        await prefs?.remove(dismissedKey);
      } catch (_) {}
    }
    _running = null;
    notifyListeners();
  }

  /// Open the settings page for an issue's fix target.
  Future<bool> openSettings(String target) => settingsOpener(target);

  /// Current time (the test clock in tests).
  DateTime currentTime() => now();

  /// Hide the banner until the set of critical issues changes.
  Future<void> dismissBanner() async {
    _dismissed = _criticalSignature;
    notifyListeners();
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(dismissedKey, _dismissed);
    } catch (_) {}
  }

  /// Reset all state (tests only).
  @visibleForTesting
  void resetForTesting() {
    _report = null;
    _issues = const [];
    _checkedAt = null;
    _running = null;
    _dismissed = '';
    _dismissLoaded = false;
    checker = ReliabilityService.check;
    settingsOpener = ReliabilityService.openSettings;
    now = DateTime.now;
  }
}

/// Dismissible warning on the Prayer Times screen when the reliability
/// check finds a CRITICAL issue (the adhan would not play). Opens the
/// reliability screen. Renders nothing otherwise.
class ReliabilityBanner extends StatefulWidget {
  const ReliabilityBanner({super.key});

  @override
  State<ReliabilityBanner> createState() => _ReliabilityBannerState();
}

class _ReliabilityBannerState extends State<ReliabilityBanner> {
  final ReliabilityStatus _status = ReliabilityStatus.instance;
  late final AppLifecycleListener _lifecycle;

  @override
  void initState() {
    super.initState();
    _status.addListener(_onChanged);
    // Back from a settings page (or the phone's own battery screen)
    _lifecycle = AppLifecycleListener(
      onResume: () => _status.refresh(force: true),
    );
    _status.refresh();
  }

  @override
  void dispose() {
    _status.removeListener(_onChanged);
    _lifecycle.dispose();
    super.dispose();
  }

  void _onChanged() {
    if (mounted) setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    if (!_status.showBanner) return const SizedBox.shrink();
    final danger = AppTheme.currentDanger;
    final first = _status.criticalIssues.first;
    final title = t(context, 'relBannerTitle');
    final detail = t(context, first.titleKey);
    final dismiss = t(context, 'relDismiss');
    void open() {
      HapticFeedback.lightImpact();
      ReliabilityScreen.open(context);
    }

    return Padding(
      padding: const EdgeInsets.only(bottom: 16),
      child: Container(
        decoration: BoxDecoration(
          gradient: LinearGradient(
            colors: [
              danger.withValues(alpha: 0.22),
              danger.withValues(alpha: 0.08),
            ],
            begin: AlignmentDirectional.topStart,
            end: AlignmentDirectional.bottomEnd,
          ),
          borderRadius: BorderRadius.circular(20),
          border: Border.all(color: danger.withValues(alpha: 0.45), width: 1.5),
        ),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(
              child: Semantics(
                container: true,
                button: true,
                label: '$title. $detail. ${t(context, 'relBannerAction')}',
                onTap: open,
                excludeSemantics: true,
                child: PressableScale(
                  pressedScale: 0.985,
                  onTap: open,
                  child: Padding(
                    padding: const EdgeInsetsDirectional.fromSTEB(
                      16,
                      14,
                      4,
                      14,
                    ),
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Icon(
                          Icons.notifications_off_outlined,
                          color: danger,
                          size: 26,
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                title,
                                style: TextStyle(
                                  color: AppTheme.currentTextPrimary,
                                  fontSize: 16,
                                  fontWeight: FontWeight.bold,
                                ),
                              ),
                              const SizedBox(height: 2),
                              Text(
                                detail,
                                style: TextStyle(
                                  color: AppTheme.currentTextSecondary,
                                  fontSize: 13,
                                ),
                              ),
                              const SizedBox(height: 6),
                              Text(
                                t(context, 'relBannerAction'),
                                style: TextStyle(
                                  color: danger,
                                  fontSize: 13,
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
            Padding(
              padding: const EdgeInsets.all(4),
              child: IconButton(
                tooltip: dismiss,
                onPressed: () {
                  HapticFeedback.selectionClick();
                  _status.dismissBanner();
                },
                icon: Icon(
                  Icons.close_rounded,
                  size: 20,
                  color: AppTheme.currentTextSecondary,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
