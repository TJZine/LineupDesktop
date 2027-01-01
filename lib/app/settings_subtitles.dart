part of 'settings_view.dart';

bool _subtitleUsesColumns(BuildContext context, double detailWidth) =>
    detailWidth >= 1212;

const _previewCaption =
    'Preview. Applies to text subtitles; image subtitles follow Size and Position only.';

extension _SubtitleSettingsPage on SettingsViewState {
  /// The tallest preview that leaves two whole settings rows below it.
  double _subtitlePreviewHeight(
    BuildContext context, {
    required TextStyle captionStyle,
    required double columnWidth,
    required double viewportHeight,
  }) {
    double text(String value, TextStyle style) => TextMeasure.size(
      text: value,
      style: DefaultTextStyle.of(context).style.merge(style),
      textDirection: Directionality.of(context),
      textScaler: MediaQuery.textScalerOf(context),
      maxWidth: columnWidth,
    ).height;
    // A dropdown row: its padding, field insets and one line of text.
    final row = 24 + 36 + text('M', const TextStyle(fontSize: 18, height: 1.4));
    final caption = 12 + text(_previewCaption, captionStyle) + 24;
    final group = _subtitleCustomising
        ? 32 + text('TEXT', LineupTypography.small)
        : 0.0;
    final below = caption + group + 2 * row + _fadeHeight;
    return math.max(180, viewportHeight - below);
  }

  FocusNode _subtitleNode(_SettingKey key) =>
      _subtitleFocus.putIfAbsent(key, () => FocusNode(debugLabel: key.name));

  Widget _subtitleDetail(BuildContext context, {required bool handheldPage}) {
    final style = _displaySettings.subtitleStyle;
    final handheld = DeviceProfile.of(context).isHandheld;
    final android = defaultTargetPlatform == TargetPlatform.android;
    final device = android && style.useDeviceStyle;
    final snapshot = widget.subtitleAppearance?.deviceCaptions;
    final appearance = device && snapshot != null
        ? snapshot.resolve(style)
        : style.resolve();
    Widget row(
      _SettingKey key,
      String label,
      Widget control, {
      bool enabled = true,
      String? helper,
      bool toggle = false,
      bool action = false,
    }) => _SubtitleSettingRow(
      key: ValueKey('subtitle-row-${key.name}'),
      label: label,
      helper: helper,
      enabled: enabled,
      toggle: toggle,
      action: action,
      feedback: _settingFeedback(key),
      control: control,
      focusNode: _subtitleNode(key),
    );
    Widget dropdown<T>(
      _SettingKey key,
      String label,
      String spoken,
      T value,
      List<T> values,
      String Function(T) name,
      SubtitleStyle Function(SubtitleStyle, T) change, {
      bool enabled = true,
      String? displayed,
      bool custom = false,
      bool font = false,
    }) {
      void update(T? item) {
        if (item != null) {
          _changeSubtitle(key, (current) => change(current, item));
        }
      }

      final onChanged = enabled ? update : null;
      return row(
        key,
        label,
        handheld
            ? HandheldSelectField<T?>(
                key: ValueKey('subtitle-field-${key.name}'),
                focusNode: _subtitleNode(key),
                label: spoken,
                value: custom ? null : value,
                fallbackText: displayed ?? '',
                choices: [
                  for (final item in values)
                    HandheldChoice<T?>(
                      value: item,
                      label: name(item),
                      labelWidget: font
                          ? _SubtitleFontName(font: item as SubtitleFont)
                          : null,
                    ),
                  if (custom)
                    HandheldChoice<T?>(
                      value: null,
                      label: 'Custom',
                      enabled: false,
                    ),
                ],
                onChanged: onChanged,
              )
            : Semantics(
                label: spoken,
                enabled: enabled,
                child: lineupDropdownField<T>(
                  context: context,
                  key: ValueKey('subtitle-field-${key.name}'),
                  focusNode: _subtitleNode(key),
                  initialValue: value,
                  isDense: false,
                  itemHeight: null,
                  style: Theme.of(context).textTheme.bodyLarge
                      ?.copyWith(fontSize: 18),
                  icon: const Icon(Icons.arrow_drop_down, size: 20),
                  selectedItemChildren: [
                    for (final item in values) Text(displayed ?? name(item)),
                    if (custom) const Text('Custom'),
                  ],
                  items: [
                    for (final item in values)
                      DropdownMenuItem<T>(
                        value: item,
                        child: font
                            ? _SubtitleFontName(font: item as SubtitleFont)
                            : Text(name(item)),
                      ),
                    if (custom)
                      DropdownMenuItem<T>(
                        enabled: false,
                        child: Text('Custom'),
                      ),
                  ],
                  onChanged: onChanged,
                ),
              ),
        enabled: enabled,
      );
    }

    Widget toggle(
      _SettingKey key,
      String label,
      bool value,
      SubtitleStyle Function(SubtitleStyle, bool) change, {
      String? helper,
    }) {
      void update(bool item) =>
          _changeSubtitle(key, (current) => change(current, item));
      final spoken = label == 'Bold' ? 'Text Bold' : label;
      if (handheld) {
        final focus = _subtitleNode(key);
        return _SubtitleRowReveal(
          key: ValueKey('subtitle-row-${key.name}'),
          focusNode: focus,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              _HandheldSetting.toggle(
                compact: true,
                label: label,
                spoken: spoken,
                description: helper,
                value: value,
                onChanged: update,
                focusNode: focus,
                switchKey: ValueKey('subtitle-field-${key.name}'),
              ),
              _settingFeedback(key),
            ],
          ),
        );
      }
      return row(
        key,
        label,
        Semantics(
          label: spoken,
          child: SizedBox(
            height: 48,
            child: Switch(
              key: ValueKey('subtitle-field-${key.name}'),
              focusNode: _subtitleNode(key),
              value: value,
              padding: EdgeInsets.zero,
              onChanged: update,
            ),
          ),
        ),
        helper: helper,
        toggle: true,
      );
    }

    _SubtitleRowReveal customizeButton() {
      final tv = DeviceProfile.of(context).isTv;
      final inset = tv ? SettingsViewState._rowInset : 0.0;
      final focus = _subtitleNode(_SettingKey.subtitleCustomise);
      final button = TextButton(
        key: const ValueKey('subtitle-field-subtitleCustomise'),
        focusNode: focus,
        onPressed: _openSubtitleCustomise,
        style: TextButton.styleFrom(
          minimumSize: const Size(0, 72),
          padding: EdgeInsets.fromLTRB(
            tv ? inset : _switchInset,
            12,
            handheld ? _switchInset : inset,
            12,
          ),
        ),
        child: const Row(
          children: [
            Expanded(child: _SubtitleCustomiseLabel()),
            SizedBox(width: 24),
            Icon(Icons.chevron_right),
          ],
        ),
      );
      return _SubtitleRowReveal(
        focusNode: focus,
        child: handheld ? _withSwitchGutter(button) : button,
      );
    }

    final children = <Widget>[
      if (!_subtitleCustomising) ...[
        if (android)
          toggle(
            _SettingKey.subtitleDevice,
            'Use device subtitle settings',
            style.useDeviceStyle,
            (s, v) => s.copyWith(useDeviceStyle: v),
            helper: snapshot?.enabled == false
                ? 'Uses the style from Android settings. Captions are off there; Lineup uses their style anyway.'
                : 'Uses the caption style from Android settings. Position and Bold stay here.',
          ),
        // Custom is a status, never a selectable value. Use the first enabled
        // preset as the menu anchor while the selected child displays Custom.
        dropdown(
          _SettingKey.subtitlePreset,
          'Style',
          'Style',
          style.preset ?? SubtitlePreset.standard,
          SubtitlePreset.values,
          (v) => v.label,
          (s, v) => s.applying(v),
          enabled: !device,
          custom: style.preset == null,
          displayed: style.preset == null ? 'Custom' : null,
        ),
        dropdown(
          _SettingKey.subtitleSize,
          'Size',
          'Size',
          style.size,
          SubtitleSize.values,
          (v) => v.label,
          (s, v) => s.copyWith(size: v),
          enabled: !device,
        ),
        dropdown(
          _SettingKey.subtitlePosition,
          'Position',
          'Position',
          style.position,
          SubtitlePosition.values,
          (v) => v.label,
          (s, v) => s.copyWith(position: v),
        ),
      ],
      if (!_subtitleCustomising) customizeButton(),
      if (_subtitleCustomising) ...[
        const _SubtitleGroup('TEXT'),
        dropdown(
          _SettingKey.subtitleTextColor,
          handheld ? 'Color' : 'Text color',
          'Text Color',
          style.textColor,
          SubtitleColor.values,
          (v) => v.label,
          (s, v) => s.copyWith(textColor: v),
          enabled: !device,
        ),
        dropdown(
          _SettingKey.subtitleTextOpacity,
          'Opacity',
          'Text Opacity',
          style.textOpacity,
          SubtitleTextOpacity.values,
          (v) => v.label,
          (s, v) => s.copyWith(textOpacity: v),
          enabled: !device,
        ),
        dropdown(
          _SettingKey.subtitleFont,
          'Font',
          'Text Font',
          style.font,
          SubtitleFont.values,
          (v) => v.label,
          (s, v) => s.copyWith(font: v),
          enabled: !device,
          font: true,
        ),
        toggle(
          _SettingKey.subtitleBold,
          'Bold',
          style.bold,
          (s, v) => s.copyWith(bold: v),
        ),
        const _SubtitleGroup('EDGES'),
        dropdown(
          _SettingKey.subtitleEdge,
          'Style',
          'Edge Style',
          style.edge,
          SubtitleEdge.values,
          (v) => v.label,
          (s, v) => s.copyWith(edge: v),
          enabled: !device,
        ),
        dropdown(
          _SettingKey.subtitleEdgeColor,
          handheld ? 'Color' : 'Edge color',
          'Edge Color',
          style.edgeColor,
          SubtitleColor.values,
          (v) => v.label,
          (s, v) => s.copyWith(edgeColor: v),
          enabled: !device && style.edge != SubtitleEdge.none,
        ),
        const _SubtitleGroup('BACKGROUND (BEHIND EACH LINE)'),
        dropdown(
          _SettingKey.subtitleBackgroundOpacity,
          'Opacity',
          'Background Opacity',
          style.backgroundOpacity,
          SubtitleBoxOpacity.values,
          (v) => v.label,
          (s, v) => s.copyWith(backgroundOpacity: v),
          enabled: !device,
        ),
        dropdown(
          _SettingKey.subtitleBackgroundColor,
          'Color',
          'Background Color',
          style.backgroundColor,
          SubtitleColor.values,
          (v) => v.label,
          (s, v) => s.copyWith(backgroundColor: v),
          enabled: !device && style.backgroundOpacity != SubtitleBoxOpacity.off,
        ),
        const _SubtitleGroup('WINDOW (ONE BOX BEHIND THE CAPTION)'),
        dropdown(
          _SettingKey.subtitleWindowOpacity,
          'Opacity',
          'Window Opacity',
          style.windowOpacity,
          SubtitleBoxOpacity.values,
          (v) => v.label,
          (s, v) => s.copyWith(windowOpacity: v),
          enabled: !device,
        ),
        dropdown(
          _SettingKey.subtitleWindowColor,
          'Color',
          'Window Color',
          style.windowColor,
          SubtitleColor.values,
          (v) => v.label,
          (s, v) => s.copyWith(windowColor: v),
          enabled: !device && style.windowOpacity != SubtitleBoxOpacity.off,
        ),
      ],
      if (!_subtitleCustomising) ...[
        toggle(
          _SettingKey.subtitleStyled,
          'Apply my style to styled subtitles',
          style.styleStyledSubtitles,
          (s, v) => s.copyWith(styleStyledSubtitles: v),
          helper: 'ASS/SSA dialogue uses your style. Signs and author positioning are dropped.',
        ),
        row(
          _SettingKey.subtitleReset,
          '',
          OutlinedButton(
            key: const ValueKey('subtitle-field-subtitleReset'),
            focusNode: _subtitleNode(_SettingKey.subtitleReset),
            onPressed:
                !_saving(_SettingKey.subtitleReset) &&
                    style.copyWith(useDeviceStyle: false) ==
                        const SubtitleStyle()
                ? null
                : () => _changeSubtitle(
                    _SettingKey.subtitleReset,
                    (s) => SubtitleStyle(useDeviceStyle: s.useDeviceStyle),
                  ),
            child: const Text('Reset to standard'),
          ),
          enabled:
              _saving(_SettingKey.subtitleReset) ||
              style.copyWith(useDeviceStyle: false) != const SubtitleStyle(),
          action: true,
        ),
      ],
    ];
    final backHeight = math.max(
      56.0,
      LineupCanvas.minimumTouchExtentOf(context),
    );
    final customisePage = _subtitleCustomising && !handheld;
    final heading = _SettingsSection(
      title: handheldPage
          ? null
          : customisePage
          ? 'Customize'
          : 'Subtitles',
      trailingGap: 16,
      description: customisePage
          ? 'Text, edges, background and window.'
          : 'How subtitles look over the picture.',
      children: [
        if (_subtitleCustomising && handheld)
          Align(
            alignment: Alignment.centerLeft,
            child: TextButton(
              key: const ValueKey('subtitle-customise-back'),
              style: TextButton.styleFrom(minimumSize: Size(0, backHeight)),
              onPressed: _closeSubtitleCustomise,
              child: const Text('Back'),
            ),
          ),
      ],
    );
    final backLink = customisePage
        ? Align(
            alignment: Alignment.centerLeft,
            child: LineupBackLink(
              key: const ValueKey('subtitle-customise-back'),
              onPressed: _closeSubtitleCustomise,
              child: Text(
                '‹ Subtitles',
                style: LineupTypography.tvLabelStyle(context),
              ),
            ),
          )
        : null;
    final captionStyle = TextStyle(
      color: LineupTheme.of(context).secondaryText,
      fontSize: 16,
      height: 1.4,
    );
    // A capped preview is small enough for its border to show in the picture's
    // shape, so [capped] measures 16:9 inside the border.
    Widget preview(double width, {bool capped = false}) => Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Align(
          alignment: Alignment.centerLeft,
          child: SizedBox(
            width: width,
            child: _SubtitlePreview(
              height: capped ? (width - 2) * 9 / 16 + 2 : width * 9 / 16,
              frameHeight: (capped ? width - 2 : width) * 9 / 16,
              appearance: appearance,
            ),
          ),
        ),
        const SizedBox(height: 12),
        Text(_previewCaption, style: captionStyle),
      ],
    );
    final frame = LineupTheme.of(context).largeFocusIndicators
        ? LineupFocusFrame.contentClearance
        : 0.0;
    Widget rows({Widget? before, required bool scrollHeading}) {
      final viewport = LineupScrollEdgeFade.mask(
        // In a short pane the fade's focus clearance would push the
        // focused field's label above the viewport.
        height: scrollHeading ? 0 : _fadeHeight,
        child: SingleChildScrollView(
          key: const ValueKey('subtitle-rows'),
          controller: handheld ? null : _subtitleScroll,
          padding: EdgeInsets.only(
            left: handheld ? _switchInset : 0,
            right: handheld ? _switchInset : 0,
            top: frame,
            bottom: frame + (scrollHeading ? 0 : _fadeHeight),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (scrollHeading) heading,
              if (before != null) ...[before, const SizedBox(height: 24)],
              ...children,
            ],
          ),
        ),
      );
      return handheld ? _withSwitchGutter(viewport) : viewport;
    }

    return Focus(
      canRequestFocus: false,
      onKeyEvent: (_, event) {
        if (_subtitleCustomising &&
            {
              LogicalKeyboardKey.escape,
              LogicalKeyboardKey.goBack,
              LogicalKeyboardKey.backspace,
            }.contains(event.logicalKey)) {
          if (event is KeyDownEvent) _closeSubtitleCustomise();
          return KeyEventResult.handled;
        }
        if (!DeviceProfile.of(context).isTv ||
            (event is! KeyDownEvent && event is! KeyRepeatEvent)) {
          return KeyEventResult.ignored;
        }
        final direction = switch (event.logicalKey) {
          LogicalKeyboardKey.arrowUp => -1,
          LogicalKeyboardKey.arrowDown => 1,
          _ => null,
        };
        if (direction == null) return KeyEventResult.ignored;
        // Directional traversal can leave the column for a nearby rail row.
        // Consume repeats at both ends, including on the Customize subpage.
        final order = [
          for (final child in children)
            if (child is _SubtitleSettingRow && child.enabled)
              child.focusNode
            else if (child is _SubtitleRowReveal)
              child.focusNode,
        ];
        final current = order.indexWhere((node) => node.hasPrimaryFocus);
        if (current < 0) return KeyEventResult.ignored;
        final next = current + direction;
        if (next >= 0 && next < order.length) order[next].requestFocus();
        return KeyEventResult.handled;
      },
      child: LayoutBuilder(
        builder: (context, page) {
          final scrollHeading =
              handheld &&
              !HandheldListRoom.resolve(
                context,
                availableHeight: page.maxHeight,
                overviewHeight:
                    heading.naturalHeadingHeight(context, page.maxWidth) +
                    (_subtitleCustomising ? backHeight : 0),
              ).pinOverview;
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              ?backLink,
              if (!scrollHeading) heading,
              Expanded(
                child: LayoutBuilder(
                  builder: (context, constraints) {
                    if (_subtitleUsesColumns(context, constraints.maxWidth)) {
                      final previewWidth = math.min(
                        800.0,
                        constraints.maxWidth - 620 - 32,
                      );
                      return Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          SizedBox(
                            width: 620,
                            height: constraints.maxHeight,
                            child: rows(scrollHeading: scrollHeading),
                          ),
                          const SizedBox(width: 32),
                          SizedBox(
                            width: previewWidth,
                            child: SingleChildScrollView(
                              child: preview(previewWidth),
                            ),
                          ),
                        ],
                      );
                    }
                    final columnWidth = math.min(800.0, constraints.maxWidth);
                    return rows(
                      scrollHeading: scrollHeading,
                      before: Align(
                        alignment: Alignment.centerLeft,
                        child: SizedBox(
                          width: columnWidth,
                          child: preview(
                            handheld
                                ? columnWidth
                                : math.min(
                                    columnWidth,
                                    _subtitlePreviewHeight(
                                          context,
                                          captionStyle: captionStyle,
                                          columnWidth: columnWidth,
                                          viewportHeight: constraints.maxHeight,
                                        ) *
                                        16 /
                                        9,
                                  ),
                            capped: !handheld,
                          ),
                        ),
                      ),
                    );
                  },
                ),
              ),
            ],
          );
        },
      ),
    );
  }
}

class _SubtitleCustomiseLabel extends StatelessWidget {
  const _SubtitleCustomiseLabel();

  @override
  Widget build(BuildContext context) {
    final roles = LineupTheme.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(
          'Customize',
          style: LineupTypography.control.copyWith(
            height: 1.2,
            color: DeviceProfile.of(context).isHandheld
                ? null
                : roles.primaryText,
          ),
        ),
        const SizedBox(height: 4),
        FactsText(
          'Text, edges, background and window · 10 options',
          style: LineupTypography.body.copyWith(
            fontSize: 16,
            height: 1.4,
            color: roles.secondaryText,
          ),
        ),
      ],
    );
  }
}

class _SubtitleGroup extends StatelessWidget {
  const _SubtitleGroup(this.label);
  final String label;
  @override
  Widget build(BuildContext context) => Padding(
    padding: EdgeInsets.fromLTRB(
      DeviceProfile.of(context).isTv ? SettingsViewState._rowInset : 0,
      24,
      0,
      8,
    ),
    child: Semantics(
      header: true,
      child: Text(
        label,
        style: LineupTypography.small.copyWith(
          letterSpacing: 1.2,
          color: LineupTheme.of(context).mutedText,
        ),
      ),
    ),
  );
}

/// Measures the entire focus context, including asynchronous feedback. The
/// parent crops only the preview, then this row reveals its complete bounds.
class _SubtitleRowReveal extends StatefulWidget {
  const _SubtitleRowReveal({
    required this.focusNode,
    required this.child,
    super.key,
  });
  final FocusNode focusNode;
  final Widget child;

  @override
  State<_SubtitleRowReveal> createState() => _SubtitleRowRevealState();
}

class _SubtitleRowRevealState extends State<_SubtitleRowReveal> {
  double? _lastHeight;
  void _measure({bool reveal = false}) {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final box = context.findRenderObject();
      if (box is! RenderBox || !box.hasSize) return;
      final changed = _lastHeight != box.size.height;
      _lastHeight = box.size.height;
      if (widget.focusNode.hasFocus && (changed || reveal)) {
        final clearance = LineupTheme.of(context).largeFocusIndicators
            ? LineupFocusFrame.contentClearance
            : 0.0;
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted && widget.focusNode.hasFocus && box.attached) {
            box.showOnScreen(
              rect: Rect.fromLTWH(
                0,
                0,
                box.size.width,
                box.size.height + LineupScrollEdgeFade.clearanceOf(context),
              ).inflate(clearance),
              duration: Duration.zero,
            );
          }
        });
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    _measure();
    return Focus(
      canRequestFocus: false,
      skipTraversal: true,
      onFocusChange: (focused) {
        _measure(reveal: focused);
      },
      child: widget.child,
    );
  }
}

class _SubtitleSettingRow extends StatelessWidget {
  const _SubtitleSettingRow({
    required this.label,
    required this.control,
    required this.feedback,
    required this.enabled,
    required this.toggle,
    required this.focusNode,
    this.action = false,
    this.helper,
    super.key,
  });
  final String label;
  final String? helper;
  final Widget control;
  final Widget feedback;
  final bool enabled;
  final bool toggle;
  final bool action;
  final FocusNode focusNode;

  @override
  Widget build(BuildContext context) {
    return _SubtitleRowReveal(
      focusNode: focusNode,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (action)
            Padding(
              padding: EdgeInsets.fromLTRB(
                DeviceProfile.of(context).isTv
                    ? SettingsViewState._rowInset
                    : 0,
                24,
                0,
                8,
              ),
              child: Align(alignment: Alignment.centerLeft, child: control),
            )
          else if (DeviceProfile.of(context).isHandheld)
            _HandheldSetting.choice(
              compact: true,
              label: label,
              enabled: enabled,
              description: helper,
              control: control,
            )
          else
            LineupToggleSurface(
              child: LayoutBuilder(
                builder: (context, constraints) {
                  final roles = LineupTheme.of(context);
                  final inset = DeviceProfile.of(context).isTv
                      ? SettingsViewState._rowInset
                      : 0.0;
                  final controlWidth = toggle
                      ? 56.0
                      : math.min(280.0, constraints.maxWidth * .55);
                  return Container(
                    constraints: const BoxConstraints(minHeight: 72),
                    padding: EdgeInsets.fromLTRB(
                      inset > 0 ? SettingsViewState._toggleContentInset : 0,
                      12,
                      inset,
                      12,
                    ),
                    decoration: BoxDecoration(
                      border: Border(
                        bottom: BorderSide(color: roles.subtleBorder),
                      ),
                    ),
                    child: Row(
                      children: [
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              ExcludeSemantics(
                                child: Text(
                                  label,
                                  style: LineupTypography.control.copyWith(
                                    height: 1.2,
                                    color: enabled
                                        ? roles.primaryText
                                        : roles.mutedText,
                                  ),
                                ),
                              ),
                              if (helper != null) ...[
                                const SizedBox(height: 4),
                                Text(
                                  helper!,
                                  style: LineupTypography.body.copyWith(
                                    fontSize: 16,
                                    height: 1.4,
                                    color: roles.secondaryText,
                                  ),
                                ),
                              ],
                            ],
                          ),
                        ),
                        const SizedBox(width: 24),
                        SizedBox(width: controlWidth, child: control),
                      ],
                    ),
                  );
                },
              ),
            ),
          feedback,
        ],
      ),
    );
  }
}

class _SubtitleFontName extends StatefulWidget {
  const _SubtitleFontName({required this.font});
  final SubtitleFont font;
  @override
  State<_SubtitleFontName> createState() => _SubtitleFontNameState();
}

class _SubtitleFontNameState extends State<_SubtitleFontName> {
  @override
  void initState() {
    super.initState();
    if (!SubtitleFonts.shared.isReady(widget.font)) {
      unawaited(
        SubtitleFonts.shared.load(widget.font).then((_) {
          if (mounted) setState(() {});
        }),
      );
    }
  }

  @override
  Widget build(BuildContext context) => Text(
    widget.font.label,
    style: TextStyle(
      fontFamily: SubtitleFonts.shared.isReady(widget.font)
          ? widget.font.fontFamily
          : 'Inter',
    ),
  );
}

class _SubtitlePreview extends StatelessWidget {
  const _SubtitlePreview({
    required this.height,
    required this.frameHeight,
    required this.appearance,
  });
  final double height;
  final double frameHeight;
  final SubtitleAppearance appearance;
  static final _cues = ValueNotifier(
    SubtitleCues([
      SubtitleCue(
        align: 2,
        lines: const [
          [SubtitleSegment(text: 'Look out!')],
          [SubtitleSegment(text: '[Door creaks]')],
        ],
      ),
    ]),
  );
  @override
  Widget build(BuildContext context) => Container(
    key: const ValueKey('subtitle-preview'),
    height: height,
    decoration: BoxDecoration(
      border: Border.all(color: LineupTheme.of(context).subtleBorder),
      borderRadius: BorderRadius.circular(8),
    ),
    child: LayoutBuilder(
      builder: (context, constraints) => ClipRRect(
        borderRadius: BorderRadius.circular(8),
        child: OverflowBox(
          alignment: Alignment.bottomCenter,
          minHeight: frameHeight,
          maxHeight: frameHeight,
          minWidth: constraints.maxWidth,
          maxWidth: constraints.maxWidth,
          child: DecoratedBox(
            decoration: const BoxDecoration(
              gradient: LinearGradient(
                colors: [
                  Color(0xfff1eadb),
                  Color(0xffc9bfa8),
                  Color(0xff4a4136),
                  Color(0xff0c0b09),
                ],
                stops: [0, .38, .62, 1],
              ),
            ),
            child: DecoratedBox(
              decoration: const BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.topCenter,
                  end: Alignment.bottomCenter,
                  colors: [Colors.transparent, Color(0x33000000)],
                ),
              ),
              child: SubtitleLayer(
                cues: _cues,
                appearance: _FixedSubtitleAppearance(appearance),
              ),
            ),
          ),
        ),
      ),
    ),
  );
}

/// A build-scoped value, without a mutable notifier or playback publication.
class _FixedSubtitleAppearance implements ValueListenable<SubtitleAppearance> {
  const _FixedSubtitleAppearance(this.value);
  @override
  final SubtitleAppearance value;
  @override
  void addListener(VoidCallback listener) {}
  @override
  void removeListener(VoidCallback listener) {}
}
