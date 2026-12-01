import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:intl/intl.dart' show DateFormat;

import '../../core/localization/app_locale_provider.dart';
import '../../core/localization/prayer_clock.dart';
import '../../core/localization/strings.dart';
import '../../core/localization/western_digits.dart';
import '../../core/theme/app_theme.dart';
import '../../data/services/adhan_alarm_service.dart';
import '../../data/services/reliability_service.dart';
import '../../domain/providers/prayer_times_api_provider.dart';
import '../widgets/glass_container.dart';
import '../widgets/reliability_banner.dart';

/// "Adhan reliability": why the adhan might not fire on this phone, with a
/// one-tap fix per problem. Re-checks on open, when the user comes back
/// from a settings page, on pull-to-refresh and from the refresh button.
class ReliabilityScreen extends StatefulWidget {
  const ReliabilityScreen({super.key});

  static Future<void> open(BuildContext context) {
    return Navigator.of(
      context,
    ).push(MaterialPageRoute(builder: (_) => const ReliabilityScreen()));
  }

  @override
  State<ReliabilityScreen> createState() => _ReliabilityScreenState();
}

class _ReliabilityScreenState extends State<ReliabilityScreen> {
  final ReliabilityStatus _status = ReliabilityStatus.instance;
  late final AppLifecycleListener _lifecycle;
  bool _refreshing = false;

  @override
  void initState() {
    super.initState();
    _status.addListener(_onChanged);
    _lifecycle = AppLifecycleListener(onResume: _recheck);
    _recheck();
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

  Future<void> _recheck() async {
    if (mounted && _status.hasChecked) setState(() => _refreshing = true);
    await _status.refresh(force: true);
    if (mounted) setState(() => _refreshing = false);
  }

  Future<void> _fix(ReliabilityIssue issue) async {
    final target = issue.fixTarget;
    if (target == null) return;
    HapticFeedback.lightImpact();
    final opened = await _status.openSettings(target);
    if (!opened && mounted) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text(t(context, 'relFixFailed'))));
    }
  }

  @override
  Widget build(BuildContext context) {
    final isArabic = AppLocaleProvider.of(context).isArabic;
    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: AppTheme.systemOverlayStyle,
      child: Directionality(
        textDirection: isArabic ? TextDirection.rtl : TextDirection.ltr,
        child: GlassStyle(
          isBlurLayer: false,
          isContentLayer: true,
          child: Scaffold(
            backgroundColor: Colors.transparent,
            body: Container(
              decoration: BoxDecoration(
                gradient: AppTheme.currentBackgroundGradient,
                image: AppTheme.currentBackgroundImage,
              ),
              child: SafeArea(
                child: Column(
                  children: [
                    _buildHeader(context),
                    const SizedBox(height: 12),
                    Expanded(
                      child: Center(
                        child: ConstrainedBox(
                          constraints: const BoxConstraints(maxWidth: 600),
                          child: RefreshIndicator(
                            color: AppTheme.currentActiveGlow,
                            onRefresh: () => _status.refresh(force: true),
                            child: ListView(
                              physics: const AlwaysScrollableScrollPhysics(),
                              padding: const EdgeInsets.fromLTRB(20, 0, 20, 24),
                              children: _buildBody(context),
                            ),
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildHeader(BuildContext context) {
    final busy = _refreshing || !_status.hasChecked;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 8),
      child: Row(
        children: [
          IconButton(
            onPressed: () => Navigator.of(context).pop(),
            tooltip: t(context, 'back'),
            icon: Icon(
              Icons.arrow_back_ios,
              color: AppTheme.currentTextPrimary,
            ),
          ),
          Expanded(
            child: Center(
              child: FittedBox(
                fit: BoxFit.scaleDown,
                child: Text(
                  t(context, 'relTitle'),
                  maxLines: 1,
                  style: TextStyle(
                    color: AppTheme.currentTextPrimary,
                    fontSize: 20,
                    fontWeight: FontWeight.bold,
                  ),
                ),
              ),
            ),
          ),
          IconButton(
            onPressed: busy ? null : _recheck,
            tooltip: t(context, 'relRecheck'),
            icon: Icon(
              Icons.refresh_rounded,
              color:
                  busy
                      ? AppTheme.currentTextMuted
                      : AppTheme.currentTextPrimary,
            ),
          ),
        ],
      ),
    );
  }

  List<Widget> _buildBody(BuildContext context) {
    final intro = Padding(
      padding: const EdgeInsets.only(bottom: 16),
      child: Text(
        t(context, 'relIntro'),
        style: TextStyle(color: AppTheme.currentTextSecondary, fontSize: 14),
      ),
    );

    if (!_status.hasChecked) {
      return [
        intro,
        const SizedBox(height: 32),
        Semantics(
          label: t(context, 'relChecking'),
          child: Center(
            child: CircularProgressIndicator(color: AppTheme.currentActiveGlow),
          ),
        ),
      ];
    }

    final report = _status.report;
    if (report == null) {
      return [intro, _buildUnavailable(context)];
    }

    final issues = _status.issues;
    return [
      intro,
      _buildStatusCard(context, issues),
      const SizedBox(height: 12),
      _buildFacts(context, report),
      for (final issue in issues) ...[
        const SizedBox(height: 12),
        _IssueCard(issue: issue, onFix: () => _fix(issue)),
      ],
    ];
  }

  Widget _buildUnavailable(BuildContext context) {
    return GlassContainer(
      borderRadius: 20,
      padding: const EdgeInsets.all(18),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(
                Icons.info_outline_rounded,
                color: AppTheme.currentTextSecondary,
                size: 26,
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Text(
                  t(context, 'relUnavailable'),
                  style: TextStyle(
                    color: AppTheme.currentTextPrimary,
                    fontSize: 17,
                    fontWeight: FontWeight.bold,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          Text(
            t(context, 'relUnavailableDesc'),
            style: TextStyle(
              color: AppTheme.currentTextSecondary,
              fontSize: 14,
            ),
          ),
          const SizedBox(height: 12),
          Align(
            alignment: AlignmentDirectional.centerEnd,
            child: _FixButton(
              label: t(context, 'batteryOpt'),
              semanticsLabel: t(context, 'batteryOpt'),
              color: AppTheme.currentActiveGlow,
              onPressed: () {
                HapticFeedback.lightImpact();
                AdhanAlarmService.openBatterySettings();
              },
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildStatusCard(
    BuildContext context,
    List<ReliabilityIssue> allIssues,
  ) {
    // Only real problems count towards the verdict; tips (info) are still
    // listed below but no longer make it read "needs review" forever.
    final issues = allIssues
        .where((i) => i.severity != ReliabilitySeverity.info)
        .toList();
    final ok = issues.isEmpty;
    final worst = ok ? null : issues.first.severity;
    final color = ok ? AppTheme.currentSuccess : _severityColor(worst!);
    final title =
        ok
            ? t(context, 'relAllGood')
            : issues.length == 1
            ? westernDigits(t(context, 'relOneIssue'))
            : westernDigits(
              tf(context, 'relIssuesFound', {'n': issues.length}),
            );

    return Semantics(
      container: true,
      liveRegion: true,
      child: GlassContainer(
        borderRadius: 20,
        padding: const EdgeInsets.all(18),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Container(
              width: 48,
              height: 48,
              decoration: BoxDecoration(
                color: color.withValues(alpha: 0.15),
                shape: BoxShape.circle,
              ),
              child: Icon(
                ok ? Icons.verified_rounded : _severityIcon(worst!),
                color: color,
                size: 28,
              ),
            ),
            const SizedBox(width: 14),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    title,
                    style: TextStyle(
                      color: AppTheme.currentTextPrimary,
                      fontSize: 18,
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                  if (ok) ...[
                    const SizedBox(height: 4),
                    Text(
                      t(context, 'relAllGoodDesc'),
                      style: TextStyle(
                        color: AppTheme.currentTextSecondary,
                        fontSize: 14,
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  /// Next adhan, last adhan played, days of saved times, phone maker.
  Widget _buildFacts(BuildContext context, ReliabilityReport report) {
    final next = report.nextPrayerAt;
    final last = report.lastFiredAt;
    final maker = report.manufacturer.trim();
    return GlassContainer(
      borderRadius: 20,
      padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 8),
      child: Column(
        children: [
          _FactRow(
            icon: Icons.alarm_rounded,
            label: t(context, 'relNextAdhan'),
            value:
                next == null
                    ? t(context, 'relNotScheduled')
                    : _formatMoment(context, next),
          ),
          if (last != null)
            _FactRow(
              icon: Icons.history_rounded,
              label: t(context, 'relLastAdhan'),
              value: _formatMoment(context, last),
            ),
          if (report.cacheDaysLeft >= 0)
            _FactRow(
              icon: Icons.event_available_rounded,
              label: t(context, 'relOfflineDays'),
              value: westernDigits('${report.cacheDaysLeft}'),
            ),
          if (maker.isNotEmpty)
            _FactRow(
              icon: Icons.smartphone_rounded,
              label: t(context, 'relPhone'),
              value: maker[0].toUpperCase() + maker.substring(1),
            ),
        ],
      ),
    );
  }

  /// Clock time, prefixed with a short date when it isn't today — at the
  /// prayer location, like the prayer list (a city picked in another
  /// timezone showed "Next adhan 15:56" next to Maghrib 16:56).
  String _formatMoment(BuildContext context, DateTime instant) {
    final provider = PrayerTimesApiProvider.instance;
    final time = provider.locationWallClock(instant);
    final clock = formatPrayerClock(context, time: time);
    final now =
        provider.locationWallClock(ReliabilityStatus.instance.currentTime());
    if (time.year == now.year &&
        time.month == now.month &&
        time.day == now.day) {
      return clock;
    }
    final lang = AppLocaleProvider.of(context).locale.languageCode;
    String date;
    try {
      date = DateFormat.MMMd(lang).format(time);
    } catch (_) {
      date = '${time.day}/${time.month}';
    }
    return westernDigits('$date · $clock');
  }
}

Color _severityColor(ReliabilitySeverity s) {
  switch (s) {
    case ReliabilitySeverity.critical:
      return AppTheme.currentDanger;
    case ReliabilitySeverity.warning:
      return AppTheme.currentCaution;
    case ReliabilitySeverity.info:
      return AppTheme.currentActiveGlow;
  }
}

IconData _severityIcon(ReliabilitySeverity s) {
  switch (s) {
    case ReliabilitySeverity.critical:
      return Icons.error_outline_rounded;
    case ReliabilitySeverity.warning:
      return Icons.warning_amber_rounded;
    case ReliabilitySeverity.info:
      return Icons.lightbulb_outline_rounded;
  }
}

String _severityKey(ReliabilitySeverity s) {
  switch (s) {
    case ReliabilitySeverity.critical:
      return 'relSevCritical';
    case ReliabilitySeverity.warning:
      return 'relSevWarning';
    case ReliabilitySeverity.info:
      return 'relSevInfo';
  }
}

class _FactRow extends StatelessWidget {
  final IconData icon;
  final String label;
  final String value;

  const _FactRow({
    required this.icon,
    required this.label,
    required this.value,
  });

  @override
  Widget build(BuildContext context) {
    return MergeSemantics(
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 8),
        child: Row(
          children: [
            Icon(icon, size: 20, color: AppTheme.currentActiveGlow),
            const SizedBox(width: 12),
            Expanded(
              child: Text(
                label,
                style: TextStyle(
                  color: AppTheme.currentTextSecondary,
                  fontSize: 14,
                ),
              ),
            ),
            const SizedBox(width: 8),
            Flexible(
              child: Text(
                value,
                textAlign: TextAlign.end,
                style: TextStyle(
                  color: AppTheme.currentTextPrimary,
                  fontSize: 15,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _IssueCard extends StatelessWidget {
  final ReliabilityIssue issue;
  final VoidCallback onFix;

  const _IssueCard({required this.issue, required this.onFix});

  @override
  Widget build(BuildContext context) {
    final color = _severityColor(issue.severity);
    final title = t(context, issue.titleKey);
    return GlassContainer(
      key: ValueKey('reliability_issue_${issue.id}'),
      borderRadius: 20,
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          MergeSemantics(
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Container(
                  width: 40,
                  height: 40,
                  decoration: BoxDecoration(
                    color: color.withValues(alpha: 0.15),
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: Icon(
                    _severityIcon(issue.severity),
                    color: color,
                    size: 22,
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        t(context, _severityKey(issue.severity)),
                        style: TextStyle(
                          color: color,
                          fontSize: 12,
                          fontWeight: FontWeight.w700,
                          letterSpacing: 0.3,
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        title,
                        style: TextStyle(
                          color: AppTheme.currentTextPrimary,
                          fontSize: 16,
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 10),
          Text(
            t(context, issue.descKey),
            style: TextStyle(
              color: AppTheme.currentTextSecondary,
              fontSize: 14,
            ),
          ),
          if (issue.fixTarget != null) ...[
            const SizedBox(height: 12),
            Align(
              alignment: AlignmentDirectional.centerEnd,
              child: _FixButton(
                label: t(context, 'relFix'),
                semanticsLabel: tf(context, 'relFixFor', {'issue': title}),
                color: color,
                onPressed: onFix,
              ),
            ),
          ],
        ],
      ),
    );
  }
}

/// Tinted pill button (≥48dp tall) in the issue's severity colour.
class _FixButton extends StatelessWidget {
  final String label;
  final String semanticsLabel;
  final Color color;
  final VoidCallback onPressed;

  const _FixButton({
    required this.label,
    required this.semanticsLabel,
    required this.color,
    required this.onPressed,
  });

  @override
  Widget build(BuildContext context) {
    return TextButton.icon(
      onPressed: onPressed,
      icon: Icon(Icons.build_circle_outlined, size: 20, color: color),
      label: Text(
        label,
        semanticsLabel: semanticsLabel,
        style: TextStyle(
          color: AppTheme.currentTextPrimary,
          fontSize: 15,
          fontWeight: FontWeight.w700,
        ),
      ),
      style: TextButton.styleFrom(
        minimumSize: const Size(48, 48),
        padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 10),
        backgroundColor: color.withValues(alpha: 0.14),
        foregroundColor: color,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(14),
          side: BorderSide(color: color.withValues(alpha: 0.45)),
        ),
      ),
    );
  }
}
