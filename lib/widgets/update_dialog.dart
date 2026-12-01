import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';

import '../core/localization/strings.dart';
import '../core/localization/western_digits.dart';
import '../services/apk_update_service.dart';
import '../services/update_service.dart';

/// Update dialog with full in-app flow: downloads the APK with a progress
/// bar and hands it straight to the system installer — no browser needed.
/// Falls back to the website when no direct APK URL is configured.
/// [autoStart] begins the download as soon as the dialog opens, for the path
/// where the user has already opted in by tapping the update notification —
/// making them press "Update" a second time would be pointless.
Future<void> showUpdateDialog(
  BuildContext context, {
  bool forced = false,
  String changelog = '',
  bool autoStart = false,
}) async {
  await showDialog<void>(
    context: context,
    barrierDismissible: !forced,
    builder: (_) => _UpdateDialog(
      forced: forced,
      changelog: changelog,
      autoStart: autoStart,
    ),
  );
}

class _UpdateDialog extends StatefulWidget {
  final bool forced;
  final String changelog;
  final bool autoStart;

  const _UpdateDialog({
    this.forced = false,
    this.changelog = '',
    this.autoStart = false,
  });

  @override
  State<_UpdateDialog> createState() => _UpdateDialogState();
}

enum _Phase { idle, needsPermission, downloading, readyToInstall, error }

class _UpdateDialogState extends State<_UpdateDialog>
    with WidgetsBindingObserver {
  _Phase _phase = _Phase.idle;
  double _progress = 0;

  // Foreground tracking: launching the system installer (startActivity) is
  // blocked while the app is backgrounded (Android 10+ background-activity
  // restriction). If the download finishes while away, hold the APK and
  // install on resume instead of silently failing.
  bool _foreground = true;
  String? _pendingPath;
  bool _integrityFailed = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    if (widget.autoStart) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _startUpdate();
      });
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _foreground = state == AppLifecycleState.resumed;
    if (_foreground && _pendingPath != null) {
      final path = _pendingPath!;
      _pendingPath = null;
      _install(path);
    }
  }

  Future<void> _startUpdate() async {
    final apkUrl = UpdateService.getApkUrl();

    // No direct APK configured → old behavior: open the website
    if (apkUrl.isEmpty) {
      try {
        await launchUrl(
          Uri.parse('https://salatiapp.vercel.app'),
          mode: LaunchMode.externalApplication,
        );
      } catch (_) {}
      if (mounted) Navigator.of(context).pop();
      return;
    }

    // One-time Android permission: allow Salati to install updates
    if (!await ApkUpdateService.canRequestPackageInstalls()) {
      setState(() => _phase = _Phase.needsPermission);
      await ApkUpdateService.openInstallPermissionSettings();
      return;
    }

    setState(() {
      _phase = _Phase.downloading;
      _progress = 0;
      _integrityFailed = false;
    });

    final path = await ApkUpdateService.downloadApk(apkUrl, (p) {
      if (mounted) setState(() => _progress = p);
    });

    if (!mounted) return;
    if (path == null) {
      setState(() => _phase = _Phase.error);
      return;
    }

    // Integrity check: reject a corrupted/tampered download before installing
    final ok = await ApkUpdateService.verifySha256(
      path,
      UpdateService.getApkSha256(),
    );
    if (!mounted) return;
    if (!ok) {
      _integrityFailed = true;
      setState(() => _phase = _Phase.error);
      return;
    }

    // Same package, same signing key, newer version — or Android would
    // refuse it with a vague "App not installed"
    final problem = await ApkUpdateService.checkDownloadedApk(path);
    if (!mounted) return;
    if (problem != null) {
      debugPrint('[UpdateDialog] Downloaded APK rejected: $problem');
      _integrityFailed = true;
      setState(() => _phase = _Phase.error);
      return;
    }

    // Only launch the installer in the foreground; otherwise defer to resume
    if (_foreground) {
      _install(path);
    } else {
      _pendingPath = path;
      if (mounted) setState(() => _phase = _Phase.readyToInstall);
    }
  }

  Future<void> _install(String path) async {
    final ok = await ApkUpdateService.installApk(path);
    if (!mounted) return;
    if (ok) {
      Navigator.of(context).pop(); // system installer takes over
    } else {
      // Background launch may still be blocked — keep the dialog with a
      // manual "Install" button rather than failing silently
      _pendingPath = path;
      setState(() => _phase = _Phase.readyToInstall);
    }
  }

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;

    final title = t(context, 'updateAvailable');

    final String body;
    switch (_phase) {
      case _Phase.needsPermission:
        body = t(context, 'updateNeedsPermission');
        break;
      case _Phase.downloading:
        body = t(context, 'updateDownloading');
        break;
      case _Phase.readyToInstall:
        body = t(context, 'updateReadyToInstall');
        break;
      case _Phase.error:
        body = t(
          context,
          _integrityFailed ? 'updateIntegrityFailed' : 'updateDownloadFailed',
        );
        break;
      case _Phase.idle:
        body = t(context, 'updateIdle');
    }

    final updateButton = t(context, 'updateNow');
    final retryButton = t(context, 'retry');
    final installButton = t(context, 'install');
    final laterButton = t(context, 'later');

    final String actionLabel;
    final VoidCallback actionTap;
    switch (_phase) {
      case _Phase.readyToInstall:
        actionLabel = installButton;
        actionTap = () {
          final path = _pendingPath;
          if (path != null) _install(path);
        };
        break;
      case _Phase.error:
        actionLabel = retryButton;
        actionTap = _startUpdate;
        break;
      default:
        actionLabel = updateButton;
        actionTap = _startUpdate;
    }

    // Forced update: block dismissal (no Later, swallow back button) — but
    // never trap the user: once the download or install has FAILED (file
    // missing, bad hash, wrong ABI, no network) the app must stay usable.
    final failedForced = widget.forced && _phase == _Phase.error;
    final dismissible =
        (!widget.forced || failedForced) && _phase != _Phase.downloading;
    final showLater = dismissible;

    // Forced update: never dismissible. Optional update: not dismissible
    // while the APK downloads (back and barrier taps both go through
    // PopScope), so the download can't be orphaned mid-way.
    return PopScope(
      canPop: dismissible,
      child: AlertDialog(
        // Long changelogs / large fonts / landscape: scroll, never overflow
        scrollable: true,
        backgroundColor: colorScheme.surface,
        title: Text(title),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(body),
            // "What's new" from Remote Config (idle phase only)
            if (_phase == _Phase.idle && widget.changelog.isNotEmpty) ...[
              const SizedBox(height: 12),
              Container(
                width: double.infinity,
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: colorScheme.primary.withValues(alpha: 0.08),
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Text(
                  widget.changelog,
                  style: Theme.of(context).textTheme.bodySmall,
                ),
              ),
            ],
            if (_phase == _Phase.downloading) ...[
              const SizedBox(height: 16),
              ClipRRect(
                borderRadius: BorderRadius.circular(6),
                child: LinearProgressIndicator(
                  value: _progress > 0 ? _progress : null,
                  minHeight: 8,
                ),
              ),
              const SizedBox(height: 6),
              Text(
                westernDigits('${(_progress * 100).toStringAsFixed(0)}%'),
                style: Theme.of(context).textTheme.bodySmall,
              ),
            ],
          ],
        ),
        actions: [
          if (showLater)
            TextButton(
              onPressed: () => Navigator.of(context).pop(),
              child: Text(laterButton),
            ),
          if (_phase != _Phase.downloading)
            FilledButton(
              onPressed: actionTap,
              child: Text(actionLabel),
            ),
        ],
      ),
    );
  }
}
