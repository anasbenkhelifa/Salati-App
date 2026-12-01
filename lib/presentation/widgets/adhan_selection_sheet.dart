import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:just_audio/just_audio.dart';
import '../../core/theme/app_theme.dart';
import '../../core/theme/app_motion.dart';
import '../../core/localization/strings.dart';
import '../../core/localization/app_locale_provider.dart';
import '../../data/services/adhan_selection_service.dart';
import '../../data/models/adhan_option.dart';
import 'app_sheet.dart';
import 'salati_logo.dart';
import 'tap_target.dart';
import '../../core/localization/western_digits.dart';

/// Bottom sheet for selecting adhan for a prayer
class AdhanSelectionSheet extends StatefulWidget {
  final String prayerKey;
  final String prayerName;
  final VoidCallback? onChanged;

  const AdhanSelectionSheet({
    super.key,
    required this.prayerKey,
    required this.prayerName,
    this.onChanged,
  });

  static Future<void> show(
    BuildContext context, {
    required String prayerKey,
    required String prayerName,
    VoidCallback? onChanged,
  }) {
    HapticFeedback.lightImpact();
    return AppSheet.show(
      context,
      builder:
          (context) => AdhanSelectionSheet(
            prayerKey: prayerKey,
            prayerName: prayerName,
            onChanged: onChanged,
          ),
    );
  }

  @override
  State<AdhanSelectionSheet> createState() => _AdhanSelectionSheetState();
}

class _AdhanSelectionSheetState extends State<AdhanSelectionSheet> {
  final _service = AdhanSelectionService.instance;
  final AudioPlayer _audioPlayer = AudioPlayer();
  bool _applyToAll = false;
  bool _isLoading = false;
  String? _playingAdhanId;
  StreamSubscription<PlayerState>? _playerStateSub;

  /// Inline status line shown inside the sheet. (A SnackBar would render on
  /// the Scaffold *behind* the modal sheet, where nobody can see it.)
  String? _notice;
  bool _noticeIsError = false;
  Timer? _noticeTimer;

  @override
  void initState() {
    super.initState();
    // One subscription for the sheet's lifetime (not one per preview tap)
    _playerStateSub = _audioPlayer.playerStateStream.listen((state) {
      if (state.processingState == ProcessingState.completed && mounted) {
        setState(() => _playingAdhanId = null);
      }
    });
  }

  @override
  void dispose() {
    _noticeTimer?.cancel();
    _playerStateSub?.cancel();
    _audioPlayer.dispose();
    super.dispose();
  }

  void _showNotice(String message, {bool isError = false}) {
    _noticeTimer?.cancel();
    setState(() {
      _notice = message;
      _noticeIsError = isError;
    });
    _noticeTimer = Timer(const Duration(milliseconds: 2600), () {
      if (mounted) setState(() => _notice = null);
    });
  }

  /// Display name: bundled adhans are localized (incl. French), custom
  /// ones keep the file name the user gave them.
  String _adhanName(AdhanOption adhan, bool isArabic) {
    if (!adhan.isCustom) {
      final key = 'adhan_${adhan.id}';
      final localized = t(context, key);
      if (localized != key) return localized;
    }
    return isArabic ? adhan.nameAr : adhan.name;
  }

  /// The service returns localization keys for its errors.
  String _localizedAddError(String errorKey) {
    const known = {
      'invalidFormat': 'invalidFormat',
      'fileTooLong': 'fileTooLong',
      'fileAccessError': 'couldNotAccessFile',
      'fileReadError': 'couldNotReadAudio',
    };
    return t(context, known[errorKey] ?? 'somethingWentWrong');
  }

  Widget _buildNotice() {
    final message = _notice;
    return AnimatedSwitcher(
      duration: AppMotion.fast,
      child: message == null
          ? const SizedBox.shrink()
          : Semantics(
              key: ValueKey(message),
              liveRegion: true,
              child: Container(
                width: double.infinity,
                margin: const EdgeInsets.fromLTRB(16, 4, 16, 8),
                padding:
                    const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                decoration: BoxDecoration(
                  color: _noticeIsError
                      ? (AppTheme.isLightMode
                          ? AppTheme.currentDanger
                          : const Color(0xFFB71C1C))
                      : AppTheme.currentActiveGlow,
                  borderRadius: BorderRadius.circular(14),
                ),
                child: Text(
                  message,
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    color: _noticeIsError
                        ? Colors.white
                        : AppTheme.currentOnAccent,
                    fontSize: 14,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
            ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final isArabic = AppLocaleProvider.of(context).isArabic;
    final selectedAdhan = _service.getSelectedAdhan(widget.prayerKey);
    final allAdhans = _service.allAdhans;
    final customAdhans = _service.customAdhans;

    // Stagger index counter so every visible row cascades in order
    int stagger = 0;

    return AppSheet(
      maxHeightFactor: 0.7,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          SheetHeader(
            icon: Icons.mosque,
            iconWidget: const Center(child: SalatiLogo(size: 28)),
            title: t(context, 'selectAdhan'),
            subtitle: widget.prayerName,
          ),

          // Adhan list
          Flexible(
            child: ListView(
              shrinkWrap: true,
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
              children: [
                _buildSectionHeader(t(context, 'defaultAdhan'), stagger++),
                ...allAdhans.where((a) => !a.isCustom).map(
                      (adhan) => StaggerIn(
                        index: stagger++,
                        child: _buildAdhanTile(
                          adhan,
                          selectedAdhan.id == adhan.id,
                          isArabic,
                        ),
                      ),
                    ),

                // Custom adhans section
                if (customAdhans.isNotEmpty) ...[
                  const SizedBox(height: 12),
                  _buildSectionHeader(t(context, 'customAdhans'), stagger++),
                  ...customAdhans.map(
                    (adhan) => StaggerIn(
                      index: stagger++,
                      child: _buildAdhanTile(
                        adhan,
                        selectedAdhan.id == adhan.id,
                        isArabic,
                      ),
                    ),
                  ),
                ],

                // Add custom adhan button
                const SizedBox(height: 12),
                StaggerIn(index: stagger++, child: _buildAddCustomButton(context)),

                // Apply to all checkbox
                const SizedBox(height: 6),
                StaggerIn(
                  index: stagger++,
                  child: _buildApplyToAllRow(context),
                ),

                const SizedBox(height: 16),
              ],
            ),
          ),
          _buildNotice(),
        ],
      ),
    );
  }

  Widget _buildSectionHeader(String title, int staggerIndex) {
    return StaggerIn(
      index: staggerIndex,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(4, 4, 4, 8),
        child: Row(
          children: [
            Text(
              title,
              style: TextStyle(
                color: AppTheme.currentActiveGlow.withValues(alpha: 0.9),
                fontSize: 12,
                fontWeight: FontWeight.w700,
                letterSpacing: 1.2,
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Container(
                height: 1,
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    colors: [
                      AppTheme.currentActiveGlow.withValues(alpha: 0.35),
                      AppTheme.currentActiveGlow.withValues(alpha: 0.0),
                    ],
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildAdhanTile(AdhanOption adhan, bool isSelected, bool isArabic) {
    return SheetTile(
      icon: adhan.isCustom ? Icons.library_music : Icons.mosque,
      leadingWidget: adhan.isCustom
          ? null
          : const Center(child: SalatiLogo(size: 26)),
      title: _adhanName(adhan, isArabic),
      subtitle: adhan.duration != null ? _formatDuration(adhan.duration!) : null,
      selected: isSelected,
      onTap: () => _selectAdhan(adhan),
      onLongPress: adhan.isCustom ? () => _showDeleteDialog(adhan) : null,
      trailing: _buildPlayButton(adhan),
    );
  }

  /// Circular preview button; fills with the accent gradient while playing.
  Widget _buildPlayButton(AdhanOption adhan) {
    final isPlaying = _playingAdhanId == adhan.id;
    final glow = AppTheme.currentActiveGlow;
    final label = t(context, isPlaying ? 'stopPreview' : 'playPreview');

    // 38dp visual, 48dp touch target
    return TapTarget(
      child: Semantics(
        button: true,
        label: label,
        excludeSemantics: true,
        child: Tooltip(
          message: label,
          excludeFromSemantics: true,
          child: GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: () => _togglePlayPreview(adhan),
      child: AnimatedContainer(
        duration: AppMotion.fast,
        curve: AppMotion.pop,
        width: 38,
        height: 38,
        decoration: BoxDecoration(
          gradient: isPlaying ? AppTheme.currentAccentGradient : null,
          color: isPlaying ? null : glow.withValues(alpha: 0.10),
          shape: BoxShape.circle,
          border: Border.all(
            color: glow.withValues(alpha: isPlaying ? 0.0 : 0.4),
            width: 1.5,
          ),
          boxShadow: isPlaying ? AppTheme.glowShadow(intensity: 0.8) : null,
        ),
        child: Icon(
          isPlaying ? Icons.stop_rounded : Icons.play_arrow_rounded,
          color: isPlaying ? AppTheme.currentOnAccentGradient : glow,
          size: 22,
        ),
      ),
          ),
        ),
      ),
    );
  }

  Widget _buildAddCustomButton(BuildContext context) {
    final glow = AppTheme.currentActiveGlow;
    return Semantics(
      button: true,
      enabled: !_isLoading,
      child: GestureDetector(
      onTap: _isLoading ? null : _addCustomAdhan,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(18),
          border: Border.all(color: glow.withValues(alpha: 0.45), width: 1.2),
          color: glow.withValues(alpha: 0.06),
        ),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            if (_isLoading)
              SizedBox(
                width: 20,
                height: 20,
                child: CircularProgressIndicator(strokeWidth: 2, color: glow),
              )
            else
              Icon(Icons.add_circle_outline, color: glow, size: 22),
            const SizedBox(width: 10),
            Flexible(
              child: Text(
                t(context, 'addCustomAdhan'),
                style: TextStyle(
                  color: glow,
                  fontSize: 15,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
          ],
        ),
      ),
      ),
    );
  }

  Widget _buildApplyToAllRow(BuildContext context) {
    final selectedAdhan = _service.getSelectedAdhan(widget.prayerKey);

    return Semantics(
      checked: _applyToAll,
      label: t(context, 'applyToAllPrayers'),
      excludeSemantics: true,
      onTap: () => _toggleApplyToAll(selectedAdhan),
      child: GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: () => _toggleApplyToAll(selectedAdhan),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 8),
        child: Row(
          children: [
            AnimatedContainer(
              duration: AppMotion.fast,
              curve: AppMotion.pop,
              width: 23,
              height: 23,
              decoration: BoxDecoration(
                gradient: _applyToAll ? AppTheme.currentAccentGradient : null,
                borderRadius: BorderRadius.circular(7),
                border: Border.all(
                  color: _applyToAll
                      ? Colors.transparent
                      : AppTheme.currentTextSecondary.withValues(alpha: 0.5),
                  width: 2,
                ),
                boxShadow:
                    _applyToAll ? AppTheme.glowShadow(intensity: 0.5) : null,
              ),
              child: _applyToAll
                  ? Icon(
                      Icons.check,
                      color: AppTheme.currentOnAccentGradient,
                      size: 16,
                    )
                  : null,
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Text(
                t(context, 'applyToAllPrayers'),
                style: TextStyle(
                  color: AppTheme.currentTextPrimary,
                  fontSize: 14,
                ),
              ),
            ),
          ],
        ),
      ),
      ),
    );
  }

  Future<void> _toggleApplyToAll(AdhanOption selected) async {
    HapticFeedback.selectionClick();
    if (_applyToAll) {
      setState(() => _applyToAll = false);
      return;
    }

    // Overwrites all five prayers' choices: confirm first
    final isArabic = AppLocaleProvider.of(context).isArabic;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        scrollable: true,
        backgroundColor: AppTheme.currentElevatedSurface,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(24)),
        title: Text(
          t(dialogContext, 'applyToAllConfirmTitle'),
          style: TextStyle(color: AppTheme.currentTextPrimary),
        ),
        content: Text(
          tf(dialogContext, 'applyToAllConfirmBody', {
            'adhan': _adhanName(selected, isArabic),
          }),
          style: TextStyle(color: AppTheme.currentTextSecondary),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: Text(
              t(dialogContext, 'cancel'),
              style: TextStyle(color: AppTheme.currentTextSecondary),
            ),
          ),
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, true),
            child: Text(
              t(dialogContext, 'apply'),
              style: TextStyle(
                color: AppTheme.currentActiveGlow,
                fontWeight: FontWeight.w700,
              ),
            ),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;

    setState(() => _applyToAll = true);
    await _service.setSelectedAdhanForAll(selected.id);
    widget.onChanged?.call();
    if (mounted) _showNotice(t(context, 'appliedToAllPrayers'));
  }

  /// Bumped by every preview request: a load interrupted by a newer tap
  /// must neither show an error nor clear the newer preview's state.
  int _previewSeq = 0;

  Future<void> _togglePlayPreview(AdhanOption adhan) async {
    HapticFeedback.lightImpact();
    final seq = ++_previewSeq;

    // If already playing this adhan, stop it
    if (_playingAdhanId == adhan.id) {
      await _audioPlayer.stop();
      if (mounted) setState(() => _playingAdhanId = null);
      return;
    }

    // Stop any current playback
    await _audioPlayer.stop();

    try {
      // Set up the audio source
      if (adhan.isAsset) {
        await _audioPlayer.setAsset(adhan.filePath);
      } else {
        await _audioPlayer.setFilePath(adhan.filePath);
      }

      if (!mounted || seq != _previewSeq) return;
      setState(() => _playingAdhanId = adhan.id);

      // Completion is handled by the subscription set up in initState
      _audioPlayer.play();
    } catch (e) {
      debugPrint('[AdhanSelectionSheet] Preview failed: $e');
      // Interrupted by a newer tap (stop() aborts the load): not an error
      if (!mounted || seq != _previewSeq) return;
      setState(() => _playingAdhanId = null);
      _showNotice(t(context, 'couldNotPlay'), isError: true);
    }
  }

  Future<void> _selectAdhan(AdhanOption adhan) async {
    HapticFeedback.lightImpact();

    if (_applyToAll) {
      await _service.setSelectedAdhanForAll(adhan.id);
    } else {
      await _service.setSelectedAdhan(widget.prayerKey, adhan.id);
    }

    widget.onChanged?.call();
    if (mounted) {
      Navigator.of(context).pop();
    }
  }

  Future<void> _addCustomAdhan() async {
    setState(() => _isLoading = true);

    final error = await _service.addCustomAdhan();

    if (mounted) {
      setState(() => _isLoading = false);

      if (error != null) {
        _showNotice(_localizedAddError(error), isError: true);
      } else {
        _showNotice(t(context, 'adhanAdded'));
      }
    }
  }

  Future<void> _showDeleteDialog(AdhanOption adhan) async {
    HapticFeedback.heavyImpact();

    final confirmed = await showDialog<bool>(
      context: context,
      builder:
          (context) => AlertDialog(
            scrollable: true,
            backgroundColor:
                AppTheme.isLightMode ? Colors.white : AppTheme.currentSurface,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(24),
            ),
            title: Text(
              t(context, 'deleteAdhan'),
              style: TextStyle(color: AppTheme.currentTextPrimary),
            ),
            content: Text(
              _adhanName(adhan, AppLocaleProvider.of(context).isArabic),
              style: TextStyle(color: AppTheme.currentTextSecondary),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(context, false),
                child: Text(
                  t(context, 'cancel'),
                  style: TextStyle(color: AppTheme.currentTextSecondary),
                ),
              ),
              TextButton(
                onPressed: () => Navigator.pop(context, true),
                child: Text(
                  t(context, 'deleteAdhan'),
                  style: TextStyle(color: AppTheme.currentDanger),
                ),
              ),
            ],
          ),
    );

    if (confirmed == true) {
      // Don't leave the deleted adhan playing with no stop button
      if (_playingAdhanId == adhan.id) {
        _previewSeq++;
        await _audioPlayer.stop();
        if (mounted) setState(() => _playingAdhanId = null);
      }
      await _service.deleteCustomAdhan(adhan.id);
      widget.onChanged?.call();
      if (mounted) _showNotice(t(context, 'adhanDeleted'));
    }
  }

  /// "3 min 05 s" / "3 د 05 ث" — localized units, Western digits.
  String _formatDuration(Duration duration) {
    final minutes = duration.inMinutes;
    final seconds = duration.inSeconds % 60;
    return westernDigits(
      minutes > 0
          ? tf(context, 'durationMinSec', {
              'm': minutes,
              's': seconds.toString().padLeft(2, '0'),
            })
          : tf(context, 'durationSec', {'s': seconds}),
    );
  }
}
