import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:lineup_desktop/platform/device_profile.dart';

import '../ui/app_theme.dart';
import '../ui/app_ui.dart';
import '../ui/handheld_management.dart';
import '../ui/handheld_text.dart';
import 'licenses_repository.dart';

const _copySucceeded = 'Document copied';
const _copyFailed = 'Could not copy the document. Try again.';
final _licenseNameBreakAfter = RegExp(r'[.:\-_/]');

class LicensesView extends StatefulWidget {
  const LicensesView({
    required this.onBack,
    this.repository,
    this.onOpenMenu,
    this.menuFocusNode,
    super.key,
  });
  final VoidCallback onBack;
  final LicensesRepository? repository;
  final LineupMenuCallback? onOpenMenu;
  final FocusNode? menuFocusNode;
  @override
  State<LicensesView> createState() => LicensesViewState();
}

class _SourceState {
  _SourceState(this.source);
  final LicenseSource source;
  List<LicenseItem>? items;
  bool failed = false;
  int revision = 0;
}

class _ReadingPage {
  _ReadingPage(this.item);
  final LicenseItem? item;
  final scroll = ScrollController();
  final back = FocusNode(debugLabel: 'Licenses back');
  final copy = FocusNode(debugLabel: 'Copy license document');
  final content = FocusNode(debugLabel: 'License document');
  final selection = FocusNode(debugLabel: 'License text selection');
  final rows = <String, FocusNode>{};
  Future<({String? text, bool failed})>? text;
  String? returnId;
  String? copyFeedback;
  void dispose() {
    scroll.dispose();
    back.dispose();
    copy.dispose();
    content.dispose();
    selection.dispose();
    for (final node in rows.values) {
      node.dispose();
    }
  }
}

class LicensesViewState extends State<LicensesView> {
  final _pages = [_ReadingPage(null)];
  late final _sources = (widget.repository ?? LicensesRepository()).sources
      .map(_SourceState.new)
      .toList();
  _ReadingPage get _page => _pages.last;

  @override
  void initState() {
    super.initState();
    for (final source in _sources) {
      unawaited(_load(source));
    }
    _focusBack();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final isTv = DeviceProfile.of(context).isTv;
    for (final page in _pages) {
      page.selection.skipTraversal = isTv;
    }
  }

  void _focusBack() => WidgetsBinding.instance.addPostFrameCallback((_) {
    if (mounted) _page.back.requestFocus();
  });

  Future<void> _load(_SourceState source) async {
    final revision = ++source.revision;
    source.failed = false;
    source.items = null;
    try {
      final items = await source.source.load();
      if (!mounted || source.revision != revision) return;
      setState(() => source.items = items);
    } catch (_) {
      if (!mounted || source.revision != revision) return;
      setState(() => source.failed = true);
    }
  }

  void back() {
    if (_pages.length == 1) {
      widget.onBack();
      return;
    }
    final removed = _pages.removeLast();
    setState(() {});
    WidgetsBinding.instance.addPostFrameCallback((_) {
      removed.dispose();
      if (!mounted) return;
      final node = _page.rows[_page.returnId];
      (node ?? _page.back).requestFocus();
    });
  }

  void _open(LicenseItem item) {
    _page.returnId = item.id;
    setState(() {
      final page = _ReadingPage(item);
      if (item.read != null) page.text = _read(item);
      _pages.add(page);
    });
    _focusBack();
  }

  @override
  void dispose() {
    for (final page in _pages) {
      page.dispose();
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final roles = LineupTheme.of(context);
    final stacked = handheldStacked(context);
    final page = _page;
    final item = page.item;
    page.selection.skipTraversal = DeviceProfile.of(context).isTv;
    final parent = _pages.length == 1
        ? 'Support'
        : _pages[_pages.length - 2].item?.title ?? 'Licenses';
    return ColoredBox(
      color: roles.deepBackground,
      child: Column(
        children: [
          if (stacked)
            HandheldPageWidth(
              child: HandheldPageBar(
                title: item?.title ?? 'Licenses',
                titleBreakAfter: _licenseNameBreakAfter,
                onBack: back,
                backTooltip: 'Back to $parent',
                backFocusNode: page.back,
              ),
            )
          else
            LineupTopBar(
              onOpenMenu: widget.onOpenMenu,
              menuFocusNode: widget.menuFocusNode,
            ),
          Expanded(
            child: Padding(
              padding: EdgeInsets.symmetric(
                horizontal: stacked ? handheldGutter : 48,
                vertical: stacked ? 0 : 24,
              ),
              child: Align(
                alignment: Alignment.topCenter,
                child: ConstrainedBox(
                  constraints: BoxConstraints(
                    maxWidth: stacked ? handheldMaxContent : 960,
                  ),
                  child: FocusTraversalGroup(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        // The header scrolls with the document in very short or scaled windows.
                        Expanded(
                          child: _readingSurface(page, (context) {
                            final roles = LineupTheme.of(context);
                            return Scrollbar(
                              controller: page.scroll,
                              thumbVisibility: true,
                              child: Focus(
                                focusNode: page.content,
                                skipTraversal: DeviceProfile.of(context).isTv,
                                canRequestFocus:
                                    !DeviceProfile.of(context).isTv ||
                                    item?.read != null,
                                onKeyEvent: (_, event) =>
                                    _scrollKey(page, event),
                                child: SelectionArea(
                                  focusNode: page.selection,
                                  child: LineupBackLink.clipSides(
                                    context,
                                    child: CustomScrollView(
                                      clipBehavior: LineupBackLink.scrollClip(
                                        context,
                                      ),
                                      key: PageStorageKey(
                                        'licenses-${item?.id ?? 'index'}',
                                      ),
                                      controller: page.scroll,
                                      slivers: [
                                        if (stacked)
                                          const SliverToBoxAdapter(
                                            child: SizedBox(height: 24),
                                          ),
                                        SliverToBoxAdapter(
                                          child: Column(
                                            crossAxisAlignment:
                                                CrossAxisAlignment.start,
                                            children: [
                                              if (!stacked) ...[
                                                LineupBackLink(
                                                  focusNode: page.back,
                                                  onPressed: back,
                                                  child: _readingActionLabel(
                                                    '‹ Back to $parent',
                                                  ),
                                                ),
                                                Semantics(
                                                  header: true,
                                                  child: Text(
                                                    item?.title ?? 'Licenses',
                                                    style: LineupTypography
                                                        .pageTitle
                                                        .copyWith(
                                                          color:
                                                              roles.primaryText,
                                                        ),
                                                  ),
                                                ),
                                                const SizedBox(height: 6),
                                              ],
                                              Text(
                                                item == null
                                                    ? 'Third-party software used by this build.'
                                                    : item.subtitle.isNotEmpty
                                                    ? item.subtitle
                                                    : 'License and notice documents bundled with this build.',
                                                style: TextStyle(
                                                  color: roles.secondaryText,
                                                ),
                                              ),
                                              const SizedBox(height: 24),
                                            ],
                                          ),
                                        ),
                                        if (item == null)
                                          ..._index()
                                        else if (item.children != null)
                                          _rows(item.children!)
                                        else
                                          SliverToBoxAdapter(
                                            child: _document(page),
                                          ),
                                        if (stacked)
                                          const SliverToBoxAdapter(
                                            child: SizedBox(height: 24),
                                          ),
                                      ],
                                    ),
                                  ),
                                ),
                              ),
                            );
                          }),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  // These TV labels share the document's ink, including its focused palette.
  Widget _readingActionLabel(String label) => Builder(
    builder: (context) {
      final roles = LineupTheme.of(context);
      return Text(
        label,
        style: roles.focusTreatment == LineupFocusTreatment.fill
            ? TextStyle(color: roles.primaryText)
                  .merge(LineupTypography.tvLabelStyle(context))
            : LineupTypography.tvLabelStyle(context),
      );
    },
  );

  Widget _readingSurface(_ReadingPage page, WidgetBuilder builder) =>
      AnimatedBuilder(
        animation: page.content,
        builder: (context, _) {
          final roles = LineupTheme.of(context);
          final tvDocument =
              DeviceProfile.of(context).isTv && page.item?.read != null;
          final focused = LineupFocusScope.visible(
            context,
            tvDocument && page.content.hasPrimaryFocus,
          );
          return Semantics(
            container: tvDocument,
            label: tvDocument ? 'License document' : null,
            focusable: tvDocument,
            focused: tvDocument ? page.content.hasPrimaryFocus : null,
            child: LineupFocusFrame(
              focused: focused,
              child: ColoredBox(
                key: const Key('licenses-reading-surface'),
                color: focused ? roles.focusedSurface : roles.deepBackground,
                child: Padding(
                  padding: tvDocument && roles.largeFocusIndicators
                      ? const EdgeInsets.all(LineupFocusFrame.contentClearance)
                      : EdgeInsets.zero,
                  child: LineupFocusInk(
                    focused: focused,
                    child: Builder(builder: builder),
                  ),
                ),
              ),
            ),
          );
        },
      );

  KeyEventResult _scrollKey(_ReadingPage page, KeyEvent event) {
    if (event is! KeyDownEvent && event is! KeyRepeatEvent) {
      return KeyEventResult.ignored;
    }
    if (!page.scroll.hasClients) return KeyEventResult.ignored;
    final key = event.logicalKey;
    if (HardwareKeyboard.instance.isControlPressed ||
        HardwareKeyboard.instance.isMetaPressed ||
        HardwareKeyboard.instance.isShiftPressed) {
      return KeyEventResult.ignored;
    }
    final position = page.scroll.position;
    if (DeviceProfile.of(context).isTv) {
      // Back and Copy are actions; only the explicit reading owner consumes
      // document arrows. Loading/failure pages retain ordinary Retry traversal.
      final readable = page.item?.read != null && page.copy.context != null;
      if (readable) {
        if (key == LogicalKeyboardKey.arrowDown && page.back.hasFocus) {
          return _focusAction(page.copy, towardsEnd: true);
        }
        if (key == LogicalKeyboardKey.arrowDown && page.copy.hasFocus) {
          page.content.requestFocus();
          return KeyEventResult.handled;
        }
        if (key == LogicalKeyboardKey.arrowUp && page.copy.hasFocus) {
          return _focusAction(page.back);
        }
        if (page.content.hasPrimaryFocus &&
            (key == LogicalKeyboardKey.arrowLeft ||
                (key == LogicalKeyboardKey.arrowUp &&
                    position.pixels <= position.minScrollExtent))) {
          return _focusAction(page.copy);
        }
      }
      if (!page.content.hasPrimaryFocus &&
          (key == LogicalKeyboardKey.arrowDown ||
              key == LogicalKeyboardKey.arrowUp)) {
        if (FocusManager.instance.primaryFocus case final focus?) {
          LineupFocusScope.moveFocus(
            context,
            focus,
            key == LogicalKeyboardKey.arrowDown
                ? TraversalDirection.down
                : TraversalDirection.up,
          );
        }
        return KeyEventResult.handled;
      }
    }
    final amount = switch (key) {
      LogicalKeyboardKey.arrowDown => 48.0,
      LogicalKeyboardKey.arrowUp => -48.0,
      LogicalKeyboardKey.pageDown => position.viewportDimension * .85,
      LogicalKeyboardKey.pageUp => -position.viewportDimension * .85,
      _ => null,
    };
    final target = key == LogicalKeyboardKey.home
        ? 0.0
        : key == LogicalKeyboardKey.end
        ? position.maxScrollExtent
        : amount == null
        ? null
        : position.pixels + amount;
    if (target == null) {
      return KeyEventResult.ignored;
    }
    page.scroll.jumpTo(target.clamp(0.0, position.maxScrollExtent));
    return KeyEventResult.handled;
  }

  KeyEventResult _focusAction(FocusNode node, {bool towardsEnd = false}) {
    node.requestFocus();
    final context = node.context;
    if (context != null) {
      unawaited(
        Scrollable.ensureVisible(
          context,
          alignmentPolicy: towardsEnd
              ? ScrollPositionAlignmentPolicy.keepVisibleAtEnd
              : ScrollPositionAlignmentPolicy.keepVisibleAtStart,
        ),
      );
    }
    return KeyEventResult.handled;
  }

  List<Widget> _index() => [
    for (final source in _sources) ...[
      SliverToBoxAdapter(
        child: Padding(
          padding: const EdgeInsets.only(top: 16, bottom: 8),
          child: Semantics(
            header: true,
            child: Text(
              source.source.title,
              style: Theme.of(context).textTheme.titleLarge,
            ),
          ),
        ),
      ),
      if (source.failed)
        SliverToBoxAdapter(
          child: _failure(
            'These licenses could not be loaded.',
            () => setState(() {
              unawaited(_load(source));
            }),
          ),
        )
      else if (source.items == null)
        SliverToBoxAdapter(
          child: Semantics(
            liveRegion: true,
            child: Padding(
              padding: EdgeInsets.all(16),
              child: Text('Loading licenses…'),
            ),
          ),
        )
      else
        _rows(source.items!),
    ],
  ];

  Widget _rows(List<LicenseItem> items) => SliverList.builder(
    itemCount: items.length,
    itemBuilder: (context, index) {
      final item = items[index];
      final focus = _page.rows.putIfAbsent(
        item.id,
        () => FocusNode(debugLabel: item.title),
      );
      return Padding(
        padding: const EdgeInsets.only(bottom: 8),
        child: LineupNavigationRow(
          key: ValueKey('license-row-${item.id}'),
          selected: false,
          focusNode: focus,
          onPressed: () => _open(item),
          child: Row(
            children: [
              Expanded(
                child: DeviceProfile.of(context).isHandheld
                    ? HandheldWordText(
                        item.title,
                        breakAfter: _licenseNameBreakAfter,
                        unfitWord: HandheldUnfitWord.lastResortBreak,
                        semanticsLabel: item.title,
                      )
                    : Text(
                        item.title,
                        style: LineupTypography.tvLabelStyle(context),
                      ),
              ),
              const Icon(Icons.chevron_right),
            ],
          ),
        ),
      );
    },
  );

  Future<({String? text, bool failed})> _read(LicenseItem item) async {
    try {
      return (text: await item.read!(), failed: false);
    } catch (_) {
      return (text: null, failed: true);
    }
  }

  Widget _document(
    _ReadingPage page,
  ) => FutureBuilder<({String? text, bool failed})>(
    future: page.text,
    builder: (context, snapshot) {
      if (snapshot.connectionState != ConnectionState.done) {
        return Semantics(
          liveRegion: true,
          child: const Text('Loading license document…'),
        );
      }
      if (snapshot.data?.failed == true) {
        return _failure('This license document could not be loaded.', () {
          setState(() {
            page.text = _read(page.item!);
          });
        });
      }
      if (!snapshot.hasData) {
        return Semantics(
          liveRegion: true,
          child: Text('Loading license document…'),
        );
      }
      // Separate paragraphs stay readable to assistive technology and selectable
      // together. Raw source text is never interpreted as markup or links.
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Wrap(
            spacing: 12,
            runSpacing: 8,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              TextButton(
                focusNode: page.copy,
                style: DeviceProfile.of(context).isTv
                    ? LineupTheme.buttonStyle(
                        LineupTheme.of(context),
                        LineupButtonTier.text,
                        focusVisible: LineupFocusScope.visible(context),
                      )
                    : null,
                onPressed: () => _copy(page, snapshot.requireData.text!),
                child: _readingActionLabel('Copy document'),
              ),
              SelectionContainer.disabled(
                child: DefaultTextStyle.merge(
                  style: TextStyle(
                    color: LineupTheme.of(context).secondaryText,
                  ),
                  child: Stack(
                    alignment: Alignment.centerLeft,
                    children: [
                      // Reserve the longest response before copying, including
                      // its wrapped height when it moves below the action.
                      const Visibility(
                        visible: false,
                        maintainSize: true,
                        maintainAnimation: true,
                        maintainState: true,
                        child: Text(_copyFailed),
                      ),
                      Semantics(
                        key: const Key('licenses-copy-feedback'),
                        liveRegion: true,
                        child: Text(page.copyFeedback ?? ''),
                      ),
                    ],
                  ),
                ),
              ),
            ],
          ),
          for (final paragraph in snapshot.requireData.text!.split('\n\n'))
            Padding(
              padding: const EdgeInsets.only(bottom: 16),
              child: Text(
                paragraph,
                softWrap: true,
                style: Theme.of(context).textTheme.bodyLarge?.copyWith(
                  height: 1.5,
                  color: LineupTheme.of(context).primaryText,
                ),
              ),
            ),
        ],
      );
    },
  );

  Future<void> _copy(_ReadingPage page, String text) async {
    String feedback;
    try {
      await Clipboard.setData(ClipboardData(text: text));
      feedback = _copySucceeded;
    } catch (_) {
      feedback = _copyFailed;
    }
    if (mounted && _page == page) setState(() => page.copyFeedback = feedback);
  }

  Widget _failure(String message, VoidCallback retry) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      LineupNotice(message: message),
      const SizedBox(height: 12),
      OutlinedButton(onPressed: retry, child: const Text('Retry')),
      const SizedBox(height: 16),
    ],
  );
}
