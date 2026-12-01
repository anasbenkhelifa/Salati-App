import 'package:flutter/material.dart';
import '../../core/theme/app_theme.dart';
import '../../core/localization/strings.dart';
import 'tap_target.dart';

/// Building blocks shared by the month grids (Hijri calendar, prayer
/// journal calendar): the navigation buttons and the weekday header.

/// Weekday label keys, week starting on Sunday. The grid is a plain Row,
/// so Directionality puts Sunday on the right in Arabic.
const List<String> calendarWeekdayKeys = [
  'weekdaySun', 'weekdayMon', 'weekdayTue', 'weekdayWed',
  'weekdayThu', 'weekdayFri', 'weekdaySat',
];

/// Grid column of [date] in a Sunday-first week (DateTime: Mon=1..Sun=7).
int calendarColumnOf(DateTime date) => date.weekday % 7;

/// Square month-navigation button: 36dp visual, 48dp touch target (keep
/// the row around it at least 48dp tall), labelled for screen readers.
/// A null [onTap] shows it dimmed and disabled (e.g. no month after the
/// current one).
class CalendarNavButton extends StatelessWidget {
  final IconData icon;
  final String label;
  final VoidCallback? onTap;

  const CalendarNavButton({
    super.key,
    required this.icon,
    required this.label,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final enabled = onTap != null;
    return TapTarget(
      child: Semantics(
        button: true,
        enabled: enabled,
        label: label,
        excludeSemantics: true,
        onTap: onTap,
        child: Tooltip(
          message: label,
          excludeFromSemantics: true,
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: onTap,
            child: Opacity(
              opacity: enabled ? 1 : 0.35,
              child: Container(
                width: 36,
                height: 36,
                decoration: BoxDecoration(
                  color: AppTheme.inactiveBackground,
                  borderRadius: BorderRadius.circular(11),
                  border: Border.all(color: AppTheme.inactiveBorder),
                ),
                child: Icon(icon, color: AppTheme.currentActiveGlow, size: 19),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// One row of seven short weekday names (Friday in the accent colour),
/// scaled down rather than overflowing at large text sizes.
class CalendarWeekdayHeader extends StatelessWidget {
  final EdgeInsetsGeometry padding;

  const CalendarWeekdayHeader({
    super.key,
    this.padding = const EdgeInsets.symmetric(horizontal: 16),
  });

  @override
  Widget build(BuildContext context) {
    return ExcludeSemantics(
      // Every day cell announces its full date
      child: Padding(
        padding: padding,
        child: Row(
          children: [
            for (int i = 0; i < calendarWeekdayKeys.length; i++)
              Expanded(
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 2),
                  child: FittedBox(
                    fit: BoxFit.scaleDown,
                    child: Text(
                      t(context, calendarWeekdayKeys[i]),
                      style: TextStyle(
                        color: i == 5 // Friday
                            ? AppTheme.currentActiveGlow
                            : AppTheme.currentTextSecondary
                                .withValues(alpha: 0.7),
                        fontSize: 11,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}
