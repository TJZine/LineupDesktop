import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart'
    show TargetPlatform, defaultTargetPlatform, ValueListenable;
import 'package:flutter/rendering.dart' show OverflowBoxFit;
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';

import '../playback/subtitle_appearance_source.dart';
import '../playback/subtitle_cues.dart';
import '../playback/subtitle_layer.dart';
import '../settings/subtitle_style.dart';

import '../platform/device_profile.dart';
import '../settings/lineup_settings.dart';
import '../ui/app_theme.dart';
import '../ui/app_ui.dart';
import '../ui/lineup_canvas.dart';
import '../ui/text_measure.dart';
import '../ui/lineup_scroll_edge_fade.dart';
import '../ui/handheld_management.dart';
import '../ui/handheld_list_room.dart';
import 'lineup_controller.dart';

part 'settings_subtitles.dart';

enum SettingsCategory {
  appearance,
  guide,
  playback,
  subtitles,
  accessibility,
  account,
  support,
}

class SettingsView extends StatefulWidget {
  const SettingsView({
    required this.controller,
    this.subtitleAppearance,
    this.category = SettingsCategory.appearance,
    this.onCategoryChanged,
    this.authorizationTransitionPending = false,
    this.categoryPageOpen = false,
    this.onCloseCategoryPage,
    this.onSwitchProfile,
    this.onSwitchServer,
    this.onSignOut,
    this.onAddComputer,
    this.onPreviousLineup,
    this.onOpenDiagnostics,
    this.onOpenLicenses,
    this.openLicensesFocus,
    this.supportOnly = false,
    this.displayMatching = false,
    this.focusNode,
    this.menuFocusNode,
    this.onOpenMenu,
    this.onBack,
    this.backLabel = '‹ Back to Guide',
    super.key,
  });
  final LineupController controller;
  final SubtitleAppearanceSource? subtitleAppearance;
  final SettingsCategory category;
  final ValueChanged<SettingsCategory>? onCategoryChanged;
  final bool authorizationTransitionPending;
  final bool categoryPageOpen;
  final VoidCallback? onCloseCategoryPage;
  final VoidCallback? onSwitchProfile;
  final VoidCallback? onSwitchServer;
  final Future<void> Function()? onSignOut;

  /// Only a TV has these two.
  final VoidCallback? onAddComputer;
  final VoidCallback? onPreviousLineup;
  final VoidCallback? onOpenDiagnostics;
  final VoidCallback? onOpenLicenses;
  final FocusNode? openLicensesFocus;
  final bool supportOnly;
  final bool displayMatching;
  final FocusNode? focusNode;
  final FocusNode? menuFocusNode;
  final LineupMenuCallback? onOpenMenu;
  final VoidCallback? onBack;
  final String backLabel;

  static bool usesCategoryPages(BuildContext context, DeviceProfile profile) =>
      profile.isHandheld && MediaQuery.sizeOf(context).width < 900;

  @override
  State<SettingsView> createState() => SettingsViewState();
}

class SettingsViewState extends State<SettingsView> {
  late SettingsCategory _localCategory;
  late LineupSettings _displaySettings;
  late LineupSettings _lastControllerSettings;
  bool _categoryFocusPlaced = false;
  final List<_PendingSave> _pendingSaves = [];
  final _tvRailFocus = {
    for (final category in SettingsCategory.values)
      category: FocusNode(debugLabel: 'Settings ${category.name}'),
  };
  final _detailFocus = FocusNode(debugLabel: 'Settings detail');
  final _themeSwatchesKey = GlobalKey<_ThemeSwatchesState>();
  final _desktopSubtitleRailFocus = FocusNode(debugLabel: 'Subtitles category');
  Timer? _railDwell;
  final _subtitleFocus = <_SettingKey, FocusNode>{};
  final _subtitleScroll = ScrollController();
  bool _subtitleCustomising = false;

  _SettingKey get _firstSubtitleCustomiseSetting =>
      defaultTargetPlatform == TargetPlatform.android &&
          _displaySettings.subtitleStyle.useDeviceStyle
      ? _SettingKey.subtitleBold
      : _SettingKey.subtitleTextColor;

  void _openSubtitleCustomise() {
    setState(() => _subtitleCustomising = true);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) {
        // Both pages share one scroll view. Customize opens at its preview.
        if (_subtitleScroll.hasClients) _subtitleScroll.jumpTo(0);
        _subtitleFocus[_firstSubtitleCustomiseSetting]?.requestFocus();
      }
    });
  }

  bool handleSystemBack() {
    if (!_subtitleCustomising) return false;
    _closeSubtitleCustomise();
    return true;
  }

  void _closeSubtitleCustomise() {
    setState(() => _subtitleCustomising = false);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      // The restored button uses the same focus reveal as keyboard entry.
      _subtitleFocus[_SettingKey.subtitleCustomise]?.requestFocus();
    });
  }

  bool _saving(_SettingKey key) => _pendingSaves.any((p) => p.key == key);
  final Map<_SettingKey, String> _errors = {};

  SettingsCategory get _category =>
      widget.onCategoryChanged == null ? _localCategory : widget.category;

  @override
  void initState() {
    super.initState();
    _localCategory = widget.category;
    _lastControllerSettings = widget.controller.settings;
    _displaySettings = _lastControllerSettings;
    widget.controller.addListener(_controllerChanged);
    widget.subtitleAppearance?.addListener(_appearanceChanged);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _categoryFocusPlaced = true;
    });
  }

  @override
  void didUpdateWidget(covariant SettingsView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.subtitleAppearance != widget.subtitleAppearance) {
      oldWidget.subtitleAppearance?.removeListener(_appearanceChanged);
      widget.subtitleAppearance?.addListener(_appearanceChanged);
    }
    if ((oldWidget.category != widget.category &&
            widget.category != SettingsCategory.subtitles) ||
        (oldWidget.categoryPageOpen && !widget.categoryPageOpen)) {
      _subtitleCustomising = false;
    }
    if (oldWidget.controller == widget.controller) return;
    oldWidget.controller.removeListener(_controllerChanged);
    widget.controller.addListener(_controllerChanged);
    _lastControllerSettings = widget.controller.settings;
    _displaySettings = _lastControllerSettings;
  }

  void _appearanceChanged() {
    if (mounted) setState(() {});
  }

  void _controllerChanged() {
    final settings = widget.controller.settings;
    if (identical(settings, _lastControllerSettings)) return;
    _lastControllerSettings = settings;
    var refreshed = settings;
    for (final pending in _pendingSaves) {
      refreshed = pending.change(refreshed);
    }
    if (!mounted) return;
    setState(() => _displaySettings = refreshed);
  }

  @override
  void dispose() {
    widget.controller.removeListener(_controllerChanged);
    widget.subtitleAppearance?.removeListener(_appearanceChanged);
    _railDwell?.cancel();
    for (final node in _tvRailFocus.values) {
      node.dispose();
    }
    _detailFocus.dispose();
    _desktopSubtitleRailFocus.dispose();
    _subtitleScroll.dispose();
    for (final node in _subtitleFocus.values) {
      node.dispose();
    }
    for (final pending in _pendingSaves) {
      pending.timer?.cancel();
    }
    super.dispose();
  }

  Widget _handheldSettings() {
    final showCategory = widget.categoryPageOpen || widget.supportOnly;
    final onBack = showCategory && !widget.supportOnly
        ? widget.onCloseCategoryPage
        : widget.onBack;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        HandheldPageWidth(
          child: HandheldPageBar(
            title: showCategory ? _categoryLabel(_category) : 'Settings',
            tabRoot: !showCategory && onBack == null,
            onBack: onBack,
            backTooltip: showCategory && !widget.supportOnly
                ? 'Back to Settings'
                : widget.backLabel.replaceFirst('‹ ', ''),
          ),
        ),
        Expanded(
          child: LineupContentWidth(
            handheldContent: true,
            child: showCategory
                ? _categoryDetail(context, handheldPage: true)
                : SingleChildScrollView(
                    key: const PageStorageKey('handheld-settings-categories'),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        for (final category in SettingsCategory.values)
                          _handheldCategoryRow(category),
                      ],
                    ),
                  ),
          ),
        ),
      ],
    );
  }

  Widget _handheldCategoryRow(SettingsCategory category) {
    void open() => _selectCategory(category, openPage: true);
    final roles = LineupTheme.of(context);
    return LineupTouchTarget(
      onPressed: open,
      child: TextButton(
        onPressed: open,
        style: TextButton.styleFrom(
          minimumSize: const Size(0, 84),
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
        ),
        child: Row(
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    _categoryLabel(category),
                    style: LineupTypography.control.copyWith(
                      fontSize: 18,
                      fontWeight: FontWeight.w600,
                      color: roles.primaryText,
                    ),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    _categoryDescription(category),
                    style: TextStyle(
                      fontSize: 15,
                      fontWeight: FontWeight.w400,
                      color: roles.secondaryText,
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(width: 8),
            const Icon(Icons.chevron_right),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final settingsTheme = LineupTheme.forName(
      _displaySettings.theme,
      largeFocusIndicators: _displaySettings.largeFocusIndicators,
      formFactor: DeviceProfile.of(context).formFactor,
    );
    final roles = settingsTheme.extension<LineupThemeRoles>()!;
    return LineupFocusTheme(
      data: settingsTheme,
      child: Material(
        type: MaterialType.transparency,
        child: FocusTraversalGroup(
          child: ColoredBox(
            key: const Key('settings-immersive-scrim'),
            color: roles.deepBackground.withValues(alpha: 0.94),
            child: SafeArea(
              left: DeviceProfile.of(context).isTv,
              top: DeviceProfile.of(context).isTv,
              right: DeviceProfile.of(context).isTv,
              bottom: DeviceProfile.of(context).isTv,
              child: LayoutBuilder(
                builder: (context, constraints) {
                  if (SettingsView.usesCategoryPages(
                    context,
                    DeviceProfile.of(context),
                  )) {
                    return _handheldSettings();
                  }
                  final compact =
                      LineupLayout.isCompactWidth(constraints.maxWidth) ||
                      MediaQuery.textScalerOf(context).scale(1) >= 2;
                  final theme = Theme.of(context);
                  return DefaultTextStyle(
                    style: theme.textTheme.bodyMedium!,
                    child: Builder(
                      builder: (context) => Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          LineupTopBar(
                            menuKey: const Key('settings-app-menu'),
                            onOpenMenu: widget.onOpenMenu,
                            menuFocusNode: widget.menuFocusNode,
                          ),
                          Expanded(
                            child: LineupContentWidth(
                              vertical: 24,
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.stretch,
                                children: [
                                  _settingsHeader(context),
                                  const SizedBox(height: 24),
                                  Expanded(
                                    child: compact
                                        ? Column(
                                            crossAxisAlignment:
                                                CrossAxisAlignment.stretch,
                                            children: [
                                              _categoryRail(context, true),
                                              Expanded(
                                                child: _detailPane(
                                                  context,
                                                  true,
                                                ),
                                              ),
                                            ],
                                          )
                                        : Row(
                                            crossAxisAlignment:
                                                CrossAxisAlignment.stretch,
                                            children: [
                                              _categoryRail(context, false),
                                              Expanded(
                                                child: _detailPane(
                                                  context,
                                                  false,
                                                ),
                                              ),
                                            ],
                                          ),
                                  ),
                                ],
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  );
                },
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _settingsHeader(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      if (widget.onBack != null)
        LineupBackLink(
          onPressed: widget.onBack,
          child: Text(
            widget.backLabel,
            style: LineupTypography.tvLabelStyle(context),
          ),
        ),
      Text(
        'Settings',
        style: TextStyle(
          color: LineupTheme.of(context).secondaryText,
          fontSize: 16,
        ),
      ),
    ],
  );

  Widget _categoryRail(BuildContext context, bool compact) {
    final roles = LineupTheme.of(context);
    final content = Padding(
      padding: EdgeInsets.fromLTRB(
        compact ? 20 : 0,
        compact ? 14 : 8,
        compact ? 20 : 32,
        compact ? 12 : 0,
      ),
      child: compact
          ? _categorySelector(context, true)
          : _categorySelector(context, false),
    );
    return Focus(
      focusNode: DeviceProfile.of(context).isTv ? widget.focusNode : null,
      canRequestFocus:
          DeviceProfile.of(context).isTv && widget.focusNode != null,
      skipTraversal: true,
      onFocusChange: (_) {
        // Shell returns focus here after a route or overlay closes. The rail
        // rows keep their own nodes so a dwell never moves the focused row.
        if (DeviceProfile.of(context).isTv &&
            widget.focusNode?.hasPrimaryFocus == true) {
          _tvRailFocus[_category]!.requestFocus();
        }
      },
      child: DecoratedBox(
        key: const Key('settings-category-rail'),
        decoration: BoxDecoration(
          border: Border(
            right: compact
                ? BorderSide.none
                : BorderSide(color: roles.subtleBorder),
            bottom: compact
                ? BorderSide(color: roles.subtleBorder)
                : BorderSide.none,
          ),
        ),
        child: compact ? content : SizedBox(width: 312, child: content),
      ),
    );
  }

  double get _fadeHeight => MediaQuery.highContrastOf(context) ? 0 : 40;
  static const _rowInset = 16.0;
  static const _toggleContentInset =
      _rowInset - LineupRowSurface.selectionBorderWidth;

  Widget _detailPane(BuildContext context, bool compact) => Padding(
    key: const Key('settings-detail-pane'),
    padding: EdgeInsets.fromLTRB(
      (compact ? 20 : 48) - (DeviceProfile.of(context).isTv ? _rowInset : 0),
      (compact ? 20 : 8),
      (compact ? 20 : 24),
      (compact ? 20 : 24),
    ),
    child: Focus(
      focusNode: _detailFocus,
      canRequestFocus: false,
      skipTraversal: true,
      onKeyEvent: (_, event) {
        if (DeviceProfile.of(context).isTv &&
            event is KeyDownEvent &&
            event.logicalKey == LogicalKeyboardKey.arrowLeft) {
          _tvRailFocus[_category]!.requestFocus();
          return KeyEventResult.handled;
        }
        return KeyEventResult.ignored;
      },
      child: Align(
        alignment: Alignment.topLeft,
        child: ConstrainedBox(
          key: const Key('settings-content-column'),
          constraints: BoxConstraints(
            maxWidth: _category == SettingsCategory.subtitles
                ? double.infinity
                : 1040,
          ),
          child: _categoryDetail(context),
        ),
      ),
    ),
  );

  void _selectCategory(SettingsCategory category, {bool openPage = false}) {
    _railDwell?.cancel();
    if (_category == category && !openPage) return;
    setState(() {
      _localCategory = category;
      if (category != SettingsCategory.subtitles) {
        _subtitleCustomising = false;
      }
    });
    widget.onCategoryChanged?.call(category);
  }

  void _followRailFocus(SettingsCategory category, bool focused) {
    if (!focused) return;
    _railDwell?.cancel();
    if (category == _category) return;
    _railDwell = Timer(const Duration(milliseconds: 150), () {
      if (mounted && _tvRailFocus[category]!.hasPrimaryFocus) {
        _selectCategory(category);
      }
    });
  }

  void _enterDetail(SettingsCategory category) {
    if (category == _category) {
      _focusFirstSetting();
      return;
    }
    _selectCategory(category);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted &&
          category == _category &&
          _tvRailFocus[category]!.hasPrimaryFocus) {
        _focusFirstSetting();
      }
    });
  }

  void _focusFirstSetting() {
    if (_category == SettingsCategory.appearance) {
      _themeSwatchesKey.currentState?.focusFirst();
    } else if (_category == SettingsCategory.subtitles) {
      _subtitleFocus[_subtitleCustomising
              ? _firstSubtitleCustomiseSetting
              : defaultTargetPlatform == TargetPlatform.android
              ? _SettingKey.subtitleDevice
              : _SettingKey.subtitlePreset]
          ?.requestFocus();
    } else {
      _detailFocus.traversalDescendants.firstOrNull?.requestFocus();
    }
  }

  Widget _categorySelector(BuildContext context, bool compact) {
    final tv = DeviceProfile.of(context).isTv;
    final controls = [
      for (final category
          in widget.supportOnly
              ? [SettingsCategory.support]
              : SettingsCategory.values)
        Padding(
          padding: EdgeInsets.only(right: 10, bottom: 10),
          child: Focus(
            canRequestFocus: false,
            onFocusChange: tv
                ? (focused) => _followRailFocus(category, focused)
                : null,
            onKeyEvent: (_, event) {
              if (tv &&
                  !compact &&
                  event is KeyDownEvent &&
                  event.logicalKey == LogicalKeyboardKey.arrowRight) {
                _enterDetail(category);
                return KeyEventResult.handled;
              }
              return KeyEventResult.ignored;
            },
            child: LineupNavigationRow(
              selected: category == _category,
              focusNode: tv
                  ? _tvRailFocus[category]
                  : (category == _category ? widget.focusNode : null) ??
                        (category == SettingsCategory.subtitles
                            ? _desktopSubtitleRailFocus
                            : null),
              autofocus: category == _category && !_categoryFocusPlaced,
              onPressed: () {
                _selectCategory(category);
                if (!tv) {
                  WidgetsBinding.instance.addPostFrameCallback((_) {
                    if (mounted && category == _category) {
                      widget.focusNode?.requestFocus();
                    }
                  });
                }
              },
              child: Text(
                _categoryLabel(category),
                style: LineupTypography.tvLabelStyle(context),
              ),
            ),
          ),
        ),
    ];
    return compact
        ? SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: Row(children: controls),
          )
        : ListView(children: controls);
  }

  Widget _categoryDetail(BuildContext context, {bool handheldPage = false}) {
    if (_category == SettingsCategory.subtitles) {
      return _subtitleDetail(context, handheldPage: handheldPage);
    }
    final value = _displaySettings;
    final profile = DeviceProfile.of(context);
    final isTv = profile.isTv;
    final display = View.of(context).display;
    final hideHours =
        profile.isHandheld &&
        (display.size / display.devicePixelRatio).shortestSide < 600;

    final list = ListView(
      key: ValueKey(_category),
      padding: EdgeInsets.only(
        left: profile.isHandheld ? _switchInset : 0,
        right: profile.isHandheld ? _switchInset : 0,
        bottom: _fadeHeight,
      ),
      children: [
        _SettingsSection(
          title: handheldPage ? null : _categoryLabel(_category),
          description: _categoryDescription(_category),
          children: switch (_category) {
            SettingsCategory.appearance => [
              ..._settingControl<LineupThemeName>(
                _SettingKey.theme,
                (current, item) => current.copyWith(theme: item),
                (onChanged) => profile.isHandheld
                    ? _Dropdown<LineupThemeName>(
                        'Theme',
                        'Color and surface treatment throughout Lineup.',
                        value.theme,
                        LineupThemeName.values,
                        (theme) => theme.label,
                        onChanged,
                        first: true,
                      )
                    : _ThemeSwatches(
                        key: _themeSwatchesKey,
                        value: value.theme,
                        onChanged: onChanged,
                      ),
              ),
              ..._settingControl<GuideInfoBackgroundMode>(
                _SettingKey.guideInfoBackgroundMode,
                (current, item) =>
                    current.copyWith(guideInfoBackgroundMode: item),
                (onChanged) => _Dropdown<GuideInfoBackgroundMode>(
                  'Guide information background',
                  'Choose artwork colors, the theme, or an artwork backdrop.',
                  value.guideInfoBackgroundMode,
                  GuideInfoBackgroundMode.values,
                  (item) => switch (item) {
                    GuideInfoBackgroundMode.bleed => 'Artwork colors',
                    GuideInfoBackgroundMode.themeDefault => 'Theme background',
                    GuideInfoBackgroundMode.artwork => 'Artwork backdrop',
                  },
                  onChanged,
                ),
              ),
              ..._settingControl<bool>(
                _SettingKey.preferClearLogos,
                (current, item) => current.copyWith(preferClearLogos: item),
                (onChanged) => _SettingsSwitchTile(
                  title: 'Use title artwork',
                  subtitle: 'Use available Plex title artwork with a readable text fallback.',
                  value: value.preferClearLogos,
                  onChanged: onChanged,
                ),
              ),
              ..._settingControl<OverlayTransparency>(
                _SettingKey.overlayTransparency,
                (current, item) => current.copyWith(overlayTransparency: item),
                (onChanged) => _Dropdown<OverlayTransparency>(
                  'Player overlays',
                  'How much of the picture shows through Player controls and panels. More transparent can be harder to read on bright scenes.',
                  value.overlayTransparency,
                  OverlayTransparency.values,
                  (item) => item.label,
                  onChanged,
                  choiceDescription: (item) => switch (item) {
                    OverlayTransparency.moreTransparent => 'Lightest',
                    OverlayTransparency.standard => 'Default',
                    OverlayTransparency.reduced =>
                      'Most solid, easiest to read',
                  },
                ),
              ),
            ],
            SettingsCategory.guide => [
              if (!hideHours)
                ..._settingControl<int>(
                  _SettingKey.guideHours,
                  (current, item) => current.copyWith(guideHours: item),
                  (onChanged) => _Dropdown<int>(
                    'Visible hours',
                    profile.isHandheld
                        ? 'Choose how much of the schedule appears at once. This applies when the Guide is wide; a narrower Guide uses a fixed scale.'
                        : 'Choose how much of the schedule appears at once.',
                    value.guideHours,
                    LineupSettings.guideHoursOptions,
                    (item) => switch (item) {
                      2 => 'Detailed (2 hours)',
                      3 => 'Wide (3 hours)',
                      _ => 'Extended ($item hours)',
                    },
                    choiceDescription: (item) => switch (item) {
                      2 => 'More room for titles',
                      3 => 'Balanced view',
                      _ => 'See further ahead',
                    },
                    onChanged,
                    first: true,
                  ),
                ),
              ..._settingControl<bool>(
                _SettingKey.guideShowChannelSources,
                (current, item) =>
                    current.copyWith(guideShowChannelSources: item),
                (onChanged) => _SettingsSwitchTile(
                  title: 'Show channel sources',
                  subtitle: "Show where each channel’s programs come from under its name in the Guide.",
                  first: hideHours,
                  value: value.guideShowChannelSources,
                  onChanged: onChanged,
                ),
              ),
              ..._settingControl<bool>(
                _SettingKey.nowWatchingBanner,
                (current, item) => current.copyWith(nowWatchingBanner: item),
                (onChanged) => _SettingsSwitchTile(
                  title: 'Show now playing in Guide',
                  subtitle: 'Identify the playing channel and program while browsing other listings.',
                  value: value.nowWatchingBanner,
                  onChanged: onChanged,
                ),
              ),
            ],
            SettingsCategory.playback => [
              ..._settingControl<int>(
                _SettingKey.osdAutoHideSeconds,
                (current, item) => current.copyWith(osdAutoHideSeconds: item),
                (onChanged) => _Dropdown<int>(
                  'Player controls auto-hide',
                  'Set how long controls remain visible while playing.',
                  value.osdAutoHideSeconds,
                  LineupSettings.osdAutoHideSecondsOptions,
                  (item) => '$item seconds',
                  onChanged,
                  first: true,
                ),
              ),
              ..._settingControl<bool>(
                _SettingKey.dvrControlsEnabled,
                (current, item) => current.copyWith(dvrControlsEnabled: item),
                (onChanged) => _SettingsSwitchTile(
                  title: profile.isHandheld
                      ? 'Additional playback controls'
                      : 'Pause and seek controls',
                  subtitle: profile.isHandheld
                      ? 'Allow seeking and stopping, including from media keys.'
                      : 'Show transport controls in the Player and enable pause, seek, stop, and media-key shortcuts.',
                  value: value.dvrControlsEnabled,
                  onChanged: onChanged,
                ),
              ),
              if (widget.displayMatching)
                ..._settingControl<bool>(
                  _SettingKey.matchDisplayHdr,
                  (current, item) => current.copyWith(matchDisplayHdr: item),
                  (onChanged) => _SettingsSwitchTile(
                    title: 'Match display HDR in fullscreen',
                    subtitle: 'Switch Windows HDR on for HDR programs and off for SDR programs while fullscreen, then restore your display setting.',
                    value: value.matchDisplayHdr,
                    onChanged: onChanged,
                  ),
                ),
            ],
            SettingsCategory.subtitles => const [],
            SettingsCategory.accessibility => [
              ..._settingControl<LineupTextSize>(
                _SettingKey.textSize,
                (current, item) => current.copyWith(textSize: item),
                (onChanged) => _Dropdown<LineupTextSize>(
                  'Text size',
                  'Larger text can show fewer Guide rows.',
                  value.textSize,
                  LineupTextSize.values,
                  (item) => item.label,
                  onChanged,
                  first: true,
                ),
              ),
              ..._settingControl<bool>(
                _SettingKey.reduceMotion,
                (current, item) => current.copyWith(reduceMotion: item),
                (onChanged) => _SettingsSwitchTile(
                  title: 'Reduce motion',
                  subtitle: 'Disable nonessential application transitions.',
                  value: value.reduceMotion,
                  onChanged: onChanged,
                ),
              ),
              ..._settingControl<bool>(
                _SettingKey.largeFocusIndicators,
                (current, item) => current.copyWith(largeFocusIndicators: item),
                (onChanged) => _SettingsSwitchTile(
                  title: 'Large focus indicators',
                  subtitle: 'Use thicker outlines when navigating with a keyboard or remote.',
                  value: value.largeFocusIndicators,
                  onChanged: onChanged,
                ),
              ),
            ],
            SettingsCategory.account => [
              _SettingsRow(
                label: const Text('Plex Home profile'),
                helper: Row(
                  crossAxisAlignment: CrossAxisAlignment.center,
                  children: [
                    LineupProfileAvatar(
                      name:
                          widget.controller.profile?.name ??
                          widget.controller.account?.name ??
                          'Plex account',
                      identity:
                          widget.controller.profile?.id ??
                          widget.controller.account?.id ??
                          'account',
                      photo:
                          widget.controller.profile?.thumb?.isAbsolute == true
                          ? NetworkImage(
                              widget.controller.profile!.thumb.toString(),
                            )
                          : null,
                      size: 48,
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Text(
                        widget.controller.profile?.name ??
                            widget.controller.account?.name ??
                            'Plex account',
                      ),
                    ),
                  ],
                ),
                control: OutlinedButton(
                  onPressed:
                      widget.authorizationTransitionPending ||
                          widget.controller.profiles.isEmpty
                      ? null
                      : widget.onSwitchProfile ??
                            widget.controller.showProfiles,
                  child: Text(
                    'Switch profile',
                    style: LineupTypography.tvLabelStyle(context),
                  ),
                ),
                first: true,
              ),
              ..._settingControl<bool>(
                _SettingKey.profilePickerOnStartup,
                (current, item) =>
                    current.copyWith(profilePickerOnStartup: item),
                (onChanged) => _SettingsSwitchTile(
                  title: 'Show profile picker on startup',
                  subtitle: 'Ask who is watching when this Plex Home has multiple profiles.',
                  value: value.profilePickerOnStartup,
                  onChanged: onChanged,
                ),
              ),
              _SettingsRow(
                label: const Text('Plex Media Server'),
                helper: widget.controller.server == null
                    ? const Text('No server selected')
                    : Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(widget.controller.server!.name),
                          LineupConnectionStatus(
                            connection: widget.controller.connection,
                          ),
                        ],
                      ),
                control: OutlinedButton(
                  onPressed: widget.authorizationTransitionPending
                      ? null
                      : widget.onSwitchServer ?? widget.controller.showServers,
                  child: Text(
                    'Switch server',
                    style: LineupTypography.tvLabelStyle(context),
                  ),
                ),
              ),
              if (widget.onAddComputer case final addComputer?)
                _SettingsRow(
                  label: const Text('Continue from a computer'),
                  helper: const Text(
                    'Let Lineup on your computer open a channel on this TV.',
                  ),
                  control: OutlinedButton(
                    onPressed: addComputer,
                    child: Text(
                      'Add a computer',
                      style: LineupTypography.tvLabelStyle(context),
                    ),
                  ),
                ),
              if (widget.onPreviousLineup case final previousLineup?)
                _SettingsRow(
                  label: const Text('Earlier lineup'),
                  helper: const Text(
                    'Bring back the lineup that a computer replaced.',
                  ),
                  control: OutlinedButton(
                    onPressed: widget.authorizationTransitionPending
                        ? null
                        : previousLineup,
                    child: Text(
                      'Go back',
                      style: LineupTypography.tvLabelStyle(context),
                    ),
                  ),
                ),
              SizedBox(height: 24),
              _SettingsRow(
                label: const Text('Signed-in Plex account'),
                helper: Text(
                  '${widget.controller.account?.name ?? 'Plex account'}\n'
                  'Sign-out keeps saved lineup and media metadata on this device.',
                ),
                control: OutlinedButton(
                  onPressed:
                      widget.authorizationTransitionPending ||
                          widget.onSignOut == null
                      ? null
                      : () => unawaited(widget.onSignOut!()),
                  child: Text(
                    'Sign out of Plex',
                    style: LineupTypography.tvLabelStyle(context),
                  ),
                ),
              ),
            ],
            SettingsCategory.support => [
              ..._settingControl<bool>(
                _SettingKey.diagnosticsEnabled,
                (current, item) => current.copyWith(diagnosticsEnabled: item),
                (onChanged) => _SettingsSwitchTile(
                  title: 'Record redacted diagnostics',
                  subtitle: 'Tokens, URLs, paths, headers and credentials are excluded. Turning this off clears recorded events.',
                  value: value.diagnosticsEnabled,
                  onChanged: onChanged == null
                      ? null
                      : (enabled) {
                          // A key still held down would turn recording off
                          // again, which clears the events.
                          LineupFocusScope.endHeldPress(context);
                          onChanged(enabled);
                        },
                  first: true,
                ),
              ),
              _SettingsRow(
                label: const Text('Diagnostics'),
                helper: const Text(
                  'Review redacted support events from this session.',
                ),
                control: OutlinedButton(
                  onPressed: widget.onOpenDiagnostics,
                  child: Text(
                    'Open Diagnostics',
                    style: LineupTypography.tvLabelStyle(context),
                  ),
                ),
              ),
              if (defaultTargetPlatform == TargetPlatform.macOS ||
                  isTv ||
                  profile.isHandheld)
                _SettingsRow(
                  label: const Text('Licenses'),
                  helper: const Text(
                    'Read third-party licenses, notices, and source information.',
                  ),
                  control: OutlinedButton(
                    focusNode: widget.openLicensesFocus,
                    onPressed: widget.onOpenLicenses,
                    child: Text(
                      'Open Licenses',
                      style: LineupTypography.tvLabelStyle(context),
                    ),
                  ),
                ),
            ],
          },
        ),
      ],
    );
    final viewport = LineupScrollEdgeFade.mask(
      key: ValueKey(_category),
      height: _fadeHeight,
      child: list,
    );
    return profile.isHandheld ? _withSwitchGutter(viewport) : viewport;
  }

  void _changeSubtitle(
    _SettingKey key,
    SubtitleStyle Function(SubtitleStyle) change,
  ) {
    if (change(_displaySettings.subtitleStyle) ==
        _displaySettings.subtitleStyle) {
      return;
    }
    unawaited(
      _update(
        key,
        (current) =>
            current.copyWith(subtitleStyle: change(current.subtitleStyle)),
        keepEnabled: true,
      ),
    );
  }

  List<Widget> _settingControl<T>(
    _SettingKey key,
    LineupSettings Function(LineupSettings, T) change,
    Widget Function(ValueChanged<T>?) build,
  ) => [
    build(
      _saving(key)
          ? null
          : (value) =>
                unawaited(_update(key, (current) => change(current, value))),
    ),
    _settingFeedback(key),
  ];

  Widget _settingFeedback(_SettingKey key) {
    final error = _errors[key];
    final padding = DeviceProfile.of(context).isHandheld
        ? const EdgeInsets.symmetric(vertical: 8)
        : const EdgeInsets.fromLTRB(16, 0, 16, 8);
    if (error != null) {
      return Padding(
        padding: padding,
        child: Text(
          error,
          key: ValueKey('setting-error-${key.name}'),
          style: TextStyle(color: Theme.of(context).colorScheme.error),
        ),
      );
    }
    if (_pendingSaves.any((p) => p.key == key && p.showSaving)) {
      return Padding(padding: padding, child: Text('Saving…'));
    }
    return const SizedBox.shrink();
  }

  Future<void> _update(
    _SettingKey key,
    LineupSettings Function(LineupSettings) change, {
    bool keepEnabled = false,
  }) async {
    if (!keepEnabled && _saving(key)) return;
    final pending = _PendingSave(key, change);
    setState(() {
      _pendingSaves.add(pending);
      _errors.remove(key);
      _displaySettings = change(_displaySettings);
    });
    pending.timer = Timer(const Duration(milliseconds: 300), () {
      if (mounted && _pendingSaves.contains(pending)) {
        setState(() => pending.showSaving = true);
      }
    });
    String? error;
    try {
      await widget.controller.updateSettings(change);
    } catch (_) {
      error = 'Could not save. The previous value was restored.';
    } finally {
      pending.timer?.cancel();
      if (mounted) {
        setState(() {
          _pendingSaves.remove(pending);
          var refreshed = widget.controller.settings;
          for (final pending in _pendingSaves) {
            refreshed = pending.change(refreshed);
          }
          _displaySettings = refreshed;
          if (error != null) {
            _errors[key] = error;
          } else {
            _errors.remove(key);
          }
        });
      }
    }
  }

  static String _categoryLabel(SettingsCategory category) => switch (category) {
    SettingsCategory.appearance => 'Appearance',
    SettingsCategory.guide => 'Guide',
    SettingsCategory.playback => 'Playback',
    SettingsCategory.subtitles => 'Subtitles',
    SettingsCategory.accessibility => 'Accessibility',
    SettingsCategory.account => 'Account',
    SettingsCategory.support => 'Support',
  };

  static String _categoryDescription(SettingsCategory category) =>
      switch (category) {
        SettingsCategory.appearance => 'Choose the atmosphere of your lineup.',
        SettingsCategory.guide => 'Browse the schedule your way.',
        SettingsCategory.playback => 'Control how playback controls behave.',
        SettingsCategory.subtitles => 'Applies to text subtitles. Image subtitles follow Size and Position only.',
        SettingsCategory.accessibility =>
          'Make navigation easier to see and follow.',
        SettingsCategory.account =>
          'Manage who is watching and where your media comes from.',
        SettingsCategory.support =>
          'Collect useful information when something goes wrong.',
      };
}

class _SettingsSection extends StatelessWidget {
  const _SettingsSection({
    required this.title,
    required this.description,
    required this.children,
    this.trailingGap = 32,
  });

  final double trailingGap;
  final String? title;
  final String description;
  final List<Widget> children;

  TextStyle? _titleStyle(BuildContext context) =>
      Theme.of(context).textTheme.headlineMedium?.copyWith(
        color: LineupTheme.of(context).primaryText,
        fontSize: 44,
        fontWeight: FontWeight.w600,
        height: 1.08,
      );

  TextStyle? _descriptionStyle(BuildContext context) => Theme.of(context)
      .textTheme
      .bodyLarge
      ?.copyWith(
        color: LineupTheme.of(context).secondaryText,
        fontSize: 18,
        height: 1.5,
      );

  double naturalHeadingHeight(BuildContext context, double width) {
    final defaultStyle = DefaultTextStyle.of(context).style;
    double textHeight(String value, TextStyle? style) {
      final painter = TextPainter(
        text: TextSpan(text: value, style: defaultStyle.merge(style)),
        textDirection: Directionality.of(context),
        textScaler: MediaQuery.textScalerOf(context),
      )..layout(maxWidth: width);
      final height = painter.height;
      painter.dispose();
      return height;
    }

    return (title == null ? 0 : textHeight(title!, _titleStyle(context))) +
        6 +
        textHeight(description, _descriptionStyle(context)) +
        trailingGap;
  }

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: EdgeInsets.symmetric(
            horizontal: DeviceProfile.of(context).isTv
                ? SettingsViewState._rowInset
                : 0,
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (title case final title?)
                Semantics(
                  header: true,
                  child: Text(title, style: _titleStyle(context)),
                ),
              SizedBox(height: 6),
              Text(description, style: _descriptionStyle(context)),
            ],
          ),
        ),
        SizedBox(height: trailingGap),
        ...children,
      ],
    );
  }
}

class _ThemeSwatches extends StatefulWidget {
  const _ThemeSwatches({
    required this.value,
    required this.onChanged,
    super.key,
  });

  final LineupThemeName value;
  final ValueChanged<LineupThemeName>? onChanged;

  @override
  State<_ThemeSwatches> createState() => _ThemeSwatchesState();
}

class _ThemeSwatchesState extends State<_ThemeSwatches> {
  final _focus = {
    for (final theme in LineupThemeName.values)
      theme: FocusNode(debugLabel: 'Theme ${theme.label}'),
  };

  void focusFirst() => _focus[LineupThemeName.values.first]!.requestFocus();

  @override
  void dispose() {
    for (final node in _focus.values) {
      node.dispose();
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final roles = LineupTheme.of(context);
    final inset = DeviceProfile.of(context).isTv
        ? SettingsViewState._rowInset
        : 0.0;
    return Padding(
      padding: EdgeInsets.fromLTRB(inset, 16, inset, 28),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            'Theme',
            style: Theme.of(context).textTheme.titleMedium
                ?.copyWith(fontSize: 18),
          ),
          const SizedBox(height: 6),
          Text(
            'Color and surface treatment throughout Lineup.',
            style: TextStyle(
              color: roles.secondaryText,
              fontSize: 18,
              height: 1.5,
            ),
          ),
          const SizedBox(height: 20),
          LayoutBuilder(
            builder: (context, constraints) {
              const gap = 16.0;
              final columns = constraints.maxWidth >= 232 * 4 + gap * 3 ? 4 : 2;
              final width = math.min(
                232.0,
                (constraints.maxWidth - gap * (columns - 1)) / columns,
              );
              return Wrap(
                key: const ValueKey('settings-field-Theme'),
                spacing: gap,
                runSpacing: 20,
                children: [
                  for (final theme in LineupThemeName.values)
                    SizedBox(
                      width: width,
                      child: Builder(
                        builder: (context) {
                          final swatch = LineupTheme.forName(theme)
                              .extension<LineupThemeRoles>()!;
                          final selected = theme == widget.value;
                          final focus = _focus[theme]!;
                          final control = Focus(
                            canRequestFocus: false,
                            onKeyEvent: (_, event) {
                              if (!DeviceProfile.of(context).isTv ||
                                  event is! KeyDownEvent) {
                                return KeyEventResult.ignored;
                              }
                              final delta =
                                  event.logicalKey ==
                                      LogicalKeyboardKey.arrowRight
                                  ? 1
                                  : event.logicalKey ==
                                        LogicalKeyboardKey.arrowLeft
                                  ? -1
                                  : 0;
                              final index = theme.index + delta;
                              if (delta == 0 ||
                                  index < 0 ||
                                  index >= LineupThemeName.values.length) {
                                return KeyEventResult.ignored;
                              }
                              _focus[LineupThemeName.values[index]]!
                                  .requestFocus();
                              return KeyEventResult.handled;
                            },
                            child: ListenableBuilder(
                              listenable: focus,
                              builder: (context, child) => Semantics(
                                button: true,
                                label: theme.label,
                                selected: selected,
                                enabled: widget.onChanged != null,
                                focusable: focus.canRequestFocus,
                                focused: focus.canRequestFocus
                                    ? focus.hasPrimaryFocus
                                    : null,
                                onFocus: focus.canRequestFocus
                                    ? focus.requestFocus
                                    : null,
                                onTap: widget.onChanged == null
                                    ? null
                                    : () => widget.onChanged!(theme),
                                child: child,
                              ),
                              child: ExcludeSemantics(
                                child: OutlinedButton(
                                  focusNode: focus,
                                  key: ValueKey('settings-theme-${theme.name}'),
                                  onPressed: () {
                                    if (widget.onChanged != null) {
                                      focus.requestFocus();
                                      widget.onChanged!(theme);
                                    }
                                  },
                                  style:
                                      OutlinedButton.styleFrom(
                                        padding: const EdgeInsets.all(4),
                                        foregroundColor:
                                            widget.onChanged == null
                                            ? roles.mutedText
                                            : null,
                                        shape: RoundedRectangleBorder(
                                          borderRadius: BorderRadius.circular(
                                            roles.panelRadius,
                                          ),
                                        ),
                                      ).copyWith(
                                        side: WidgetStateProperty.resolveWith(
                                          (states) =>
                                              states.contains(
                                                WidgetState.focused,
                                              )
                                              ? null
                                              : BorderSide.none,
                                        ),
                                      ),
                                  child: Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.stretch,
                                    children: [
                                      Container(
                                        key: ValueKey(
                                          'settings-theme-preview-${theme.name}',
                                        ),
                                        height: 132,
                                        padding: const EdgeInsets.all(24),
                                        decoration: BoxDecoration(
                                          color: swatch.deepBackground,
                                          borderRadius: BorderRadius.circular(
                                            roles.panelRadius,
                                          ),
                                          border: Border.all(
                                            color: selected
                                                ? roles.progressFill
                                                : roles.subtleBorder,
                                            width: selected ? 3 : 1,
                                          ),
                                        ),
                                        child: Column(
                                          crossAxisAlignment:
                                              CrossAxisAlignment.start,
                                          children: [
                                            Container(
                                              width: 100,
                                              height: 8,
                                              color: swatch.primaryText,
                                            ),
                                            const SizedBox(height: 12),
                                            Container(
                                              width: 72,
                                              height: 6,
                                              color: swatch.primaryText
                                                  .withValues(alpha: .55),
                                            ),
                                            const Spacer(),
                                            Row(
                                              children: [
                                                Expanded(
                                                  child: Container(
                                                    height: 24,
                                                    color:
                                                        swatch.elevatedSurface,
                                                  ),
                                                ),
                                                const SizedBox(width: 8),
                                                Container(
                                                  width: 48,
                                                  height: 24,
                                                  color: swatch.progressFill,
                                                ),
                                              ],
                                            ),
                                          ],
                                        ),
                                      ),
                                      const SizedBox(height: 10),
                                      Text(
                                        theme.label,
                                        style: TextStyle(
                                          fontSize: 18,
                                          fontWeight: selected
                                              ? FontWeight.w600
                                              : FontWeight.w400,
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                              ),
                            ),
                          );
                          return LineupFocusReveal(child: control);
                        },
                      ),
                    ),
                ],
              );
            },
          ),
        ],
      ),
    );
  }
}

class _SettingsRow extends StatelessWidget {
  const _SettingsRow({
    required this.label,
    required this.helper,
    required this.control,
    this.fillControl = true,
    this.first = false,
    this.toggleSurface = false,
  });

  final Widget label;
  final Widget helper;
  final Widget control;

  /// Whether the control fills its column or keeps its own size at the edge.
  final bool fillControl;
  final bool first;
  final bool toggleSurface;

  static double _valueSize(BuildContext context) =>
      DeviceProfile.of(context).isTv ? LineupTypography.tvTextFloor : 18;

  @override
  Widget build(BuildContext context) {
    final row = LayoutBuilder(
      builder: (context, constraints) {
        final reflow =
            constraints.maxWidth < 900 ||
            MediaQuery.textScalerOf(context).scale(1) >= 1.5;
        final inset = DeviceProfile.of(context).isTv
            ? SettingsViewState._rowInset
            : 0.0;
        final padding = EdgeInsets.fromLTRB(
          inset > 0 && toggleSurface
              ? SettingsViewState._toggleContentInset
              : inset,
          (first ? 16 : 28),
          inset,
          28,
        );
        // One width for every row keeps controls in one column, which Up and
        // Down rely on. It grows with the values, whose scaling a platform may
        // apply unevenly across sizes.
        final valueSize = _valueSize(context);
        final valueScale =
            MediaQuery.textScalerOf(context).scale(valueSize) / valueSize;
        final sizedControl = SizedBox(
          width: math.min(
            280 * math.max(1, valueScale),
            math.max(0, constraints.maxWidth - padding.horizontal),
          ),
          child: fillControl
              ? control
              : Align(
                  alignment: reflow
                      ? Alignment.centerLeft
                      : Alignment.centerRight,
                  child: control,
                ),
        );
        final theme = Theme.of(context);
        final roles = LineupTheme.of(context);
        final description = Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            DefaultTextStyle.merge(
              style: theme.textTheme.titleMedium?.copyWith(
                color: roles.primaryText,
                fontSize: 18,
                fontWeight: FontWeight.w500,
                height: 1.2,
              ),
              child: label,
            ),
            SizedBox(height: 6),
            DefaultTextStyle.merge(
              style: theme.textTheme.bodyLarge?.copyWith(
                color: roles.secondaryText,
                fontSize: 18,
                height: 1.5,
              ),
              child: helper,
            ),
          ],
        );
        return Container(
          constraints: BoxConstraints(minHeight: 132),
          padding: padding,
          decoration: BoxDecoration(
            border: Border(bottom: BorderSide(color: roles.subtleBorder)),
          ),
          child: reflow
              ? Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    description,
                    SizedBox(height: 16),
                    Align(alignment: Alignment.centerLeft, child: sizedControl),
                  ],
                )
              : Row(
                  crossAxisAlignment: CrossAxisAlignment.center,
                  children: [
                    Expanded(child: description),
                    SizedBox(width: 32),
                    sizedControl,
                  ],
                ),
        );
      },
    );
    if (toggleSurface && DeviceProfile.of(context).isTv) {
      // The TV toggle surface already reveals its focus frame.
      return LineupToggleSurface(child: MergeSemantics(child: row));
    }
    return LineupFocusReveal(
      child: toggleSurface ? MergeSemantics(child: row) : row,
    );
  }
}

// Let a handheld row's focus frame occupy both gutters. The viewport includes
// that space too, so its scroll clip never cuts through the ring. Its matching
// padding keeps fields, headings and switches at the content edges.
const _switchInset = 8.0;

Widget _withSwitchGutter(Widget child) => LayoutBuilder(
  builder: (context, constraints) {
    final width = constraints.maxWidth + 2 * _switchInset;
    return OverflowBox(
      minWidth: width,
      maxWidth: width,
      fit: OverflowBoxFit.deferToChild,
      child: child,
    );
  },
);

class _HandheldSetting extends StatelessWidget {
  const _HandheldSetting.choice({
    required this.label,
    required this.enabled,
    required this.control,
    this.description,
    this.first = false,
    this.compact = false,
  }) : toggleValue = null,
       onToggle = null,
       focusNode = null,
       spoken = null;

  _HandheldSetting.toggle({
    required this.label,
    required bool value,
    required ValueChanged<bool>? onChanged,
    this.description,
    this.first = false,
    this.compact = false,
    this.focusNode,
    this.spoken,
    Key? switchKey,
  }) : enabled = onChanged != null,
       toggleValue = value,
       onToggle = onChanged == null ? null : (() => onChanged(!value)),
       control = Switch(
         key: switchKey,
         value: value,
         padding: EdgeInsets.zero,
         onChanged: onChanged,
       );

  final String label;
  final String? description;
  final bool enabled;
  final Widget control;
  final bool first;
  final bool compact;
  final bool? toggleValue;
  final VoidCallback? onToggle;
  final FocusNode? focusNode;
  final String? spoken;

  @override
  Widget build(BuildContext context) {
    final roles = LineupTheme.of(context);
    final text = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        HandheldWordText(
          label.replaceAll('-', '\u2011'),
          semanticsLabel: label,
          style: LineupTypography.control.copyWith(
            color: enabled ? roles.primaryText : roles.mutedText,
            fontSize: 18,
            height: 1.2,
          ),
        ),
        if (description case final helper?) ...[
          const SizedBox(height: 6),
          HandheldWordText(
            helper,
            style: LineupTypography.body.copyWith(
              color: roles.secondaryText,
              fontSize: 18,
              height: 1.5,
            ),
          ),
        ],
      ],
    );
    final toggle = toggleValue != null;
    final row = Container(
      constraints: BoxConstraints(
        minHeight: math.max(
          compact ? 72 : 132,
          LineupCanvas.minimumTouchExtentOf(context),
        ),
      ),
      padding: compact
          ? const EdgeInsets.symmetric(vertical: 8)
          : EdgeInsets.only(top: first ? 16 : 28, bottom: 28),
      decoration: BoxDecoration(
        border: Border(bottom: BorderSide(color: roles.subtleBorder)),
      ),
      child: toggle
          ? Row(
              children: [
                Expanded(child: text),
                const SizedBox(width: 16),
                SizedBox(
                  width: 60,
                  height: LineupCanvas.minimumTouchExtentOf(context),
                  child: ExcludeFocus(child: IgnorePointer(child: control)),
                ),
              ],
            )
          : Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                text,
                SizedBox(height: compact ? 8 : 16),
                control,
              ],
            ),
    );
    if (!toggle) return row;
    final content = Padding(
      // Room for the largest focus stroke. The row surface already
      // reserves its selection stripe on the leading edge.
      padding: const EdgeInsets.only(
        left: _switchInset - LineupRowSurface.selectionBorderWidth,
        right: _switchInset,
      ),
      child: row,
    );
    return Semantics(
      label: [spoken ?? label, ?description].join(', '),
      enabled: enabled,
      toggled: toggleValue,
      onTap: onToggle,
      excludeSemantics: true,
      child: _withSwitchGutter(
        LineupRowSurface(
          selected: false,
          child: InkWell(
            focusNode: focusNode,
            canRequestFocus: enabled,
            onTap: onToggle,
            child: content,
          ),
        ),
      ),
    );
  }
}

class _SettingsSwitchTile extends StatelessWidget {
  const _SettingsSwitchTile({
    required this.title,
    required this.subtitle,
    required this.value,
    required this.onChanged,
    this.first = false,
  });

  final String title;
  final String subtitle;
  final bool value;
  final ValueChanged<bool>? onChanged;
  final bool first;

  @override
  Widget build(BuildContext context) {
    if (DeviceProfile.of(context).isHandheld) {
      return _HandheldSetting.toggle(
        label: title,
        description: subtitle,
        value: value,
        onChanged: onChanged,
        first: first,
      );
    }
    return _SettingsRow(
      toggleSurface: true,
      label: Text(title),
      helper: Text(subtitle),
      fillControl: false,
      control: SizedBox(
        width: 56,
        height: 48,
        child: Switch(
          value: value,
          onChanged: onChanged,
          padding: EdgeInsets.zero,
        ),
      ),
      first: first,
    );
  }
}

class _Dropdown<T> extends StatelessWidget {
  const _Dropdown(
    this.label,
    this.description,
    this.value,
    this.values,
    this.display,
    this.changed, {
    this.choiceDescription,
    this.first = false,
  });
  final String label;
  final String description;
  final T value;
  final List<T> values;
  final String Function(T) display;
  final ValueChanged<T>? changed;
  final String Function(T)? choiceDescription;
  final bool first;
  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    if (DeviceProfile.of(context).isHandheld) {
      return LineupFocusReveal(
        child: _HandheldSetting.choice(
          label: label,
          description: description,
          enabled: changed != null,
          first: first,
          control: HandheldSelectField<T>(
            key: ValueKey('settings-field-$label'),
            saving: changed == null,
            label: label,
            value: value,
            choices: [
              for (final item in values)
                HandheldChoice(
                  value: item,
                  label: display(item),
                  detail: choiceDescription?.call(item),
                ),
            ],
            onChanged: changed,
          ),
        ),
      );
    }
    final items = <DropdownMenuItem<T>>[];
    final selectedItems = <Widget>[];
    for (final item in values) {
      final label = display(item);
      items.add(
        DropdownMenuItem(
          value: item,
          child: choiceDescription == null
              ? Text(label)
              : Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(label),
                    Builder(
                      builder: (context) => Text(
                        choiceDescription!(item),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          color: LineupTheme.of(context).secondaryText,
                          fontSize: 14,
                        ),
                      ),
                    ),
                  ],
                ),
        ),
      );
      selectedItems.add(
        Text(label, maxLines: 1, overflow: TextOverflow.ellipsis),
      );
    }
    return _SettingsRow(
      toggleSurface: true,
      label: Text(label),
      helper: Text(description),
      control: SizedBox(
        width: double.infinity,
        child: lineupDropdownField<T>(
          context: context,
          key: ValueKey('settings-field-$label'),
          initialValue: value,
          isExpanded: true,
          itemHeight: null,
          icon: const Icon(Icons.arrow_drop_down, size: 20),
          style: theme.textTheme.bodyLarge?.copyWith(
            fontSize: _SettingsRow._valueSize(context),
          ),
          decoration: InputDecoration(),
          items: items,
          selectedItemChildren: selectedItems,
          onChanged: changed == null
              ? null
              : (item) {
                  if (item != null) changed!(item);
                },
        ),
      ),
      first: first,
    );
  }
}

enum _SettingKey {
  theme,
  guideInfoBackgroundMode,
  preferClearLogos,
  overlayTransparency,
  guideHours,
  guideShowChannelSources,
  nowWatchingBanner,
  osdAutoHideSeconds,
  dvrControlsEnabled,
  matchDisplayHdr,
  textSize,
  reduceMotion,
  largeFocusIndicators,
  profilePickerOnStartup,
  diagnosticsEnabled,
  subtitleCustomise,
  subtitlePreset,
  subtitleSize,
  subtitlePosition,
  subtitleTextColor,
  subtitleTextOpacity,
  subtitleFont,
  subtitleBold,
  subtitleEdge,
  subtitleEdgeColor,
  subtitleBackgroundOpacity,
  subtitleBackgroundColor,
  subtitleWindowOpacity,
  subtitleWindowColor,
  subtitleStyled,
  subtitleDevice,
  subtitleReset,
}

class _PendingSave {
  _PendingSave(this.key, this.change);

  final _SettingKey key;

  final LineupSettings Function(LineupSettings) change;
  Timer? timer;
  bool showSaving = false;
}
