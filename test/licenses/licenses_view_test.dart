import '../support/device_profile_test_support.dart';

import 'dart:async';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart'
    show TargetPlatform, debugDefaultTargetPlatformOverride;
import 'package:material_ui/material_ui.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lineup_desktop/licenses/licenses_repository.dart';
import 'package:lineup_desktop/licenses/licenses_view.dart';
import 'package:lineup_desktop/ui/app_theme.dart';
import 'package:lineup_desktop/ui/focus_ink.dart';
import 'package:lineup_desktop/settings/lineup_settings.dart';
import 'package:lineup_desktop/ui/lineup_canvas.dart';

import '../support/golden_test_support.dart';

class FixtureLicenses extends LicensesRepository {
  FixtureLicenses(this.groups);
  final List<LicenseSource> groups;
  @override
  List<LicenseSource> get sources => groups;
}

void main() {
  final binding = TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(loadPinnedTestFonts);
  Future<void> show(
    WidgetTester tester,
    List<LicenseSource> sources, {
    Size size = const Size(1280, 720),
    double scale = 1,
    VoidCallback? back,
    LineupThemeName theme = LineupThemeName.emberSteel,
    bool isTv = false,
    DeviceProfile? profile,
  }) async {
    final device = profile ?? profileFor(isTv);
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(
      MaterialApp(
        theme: LineupTheme.forName(
          theme,
          largeFocusIndicators: true,
          formFactor: device.formFactor,
        ),
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context).copyWith(
            textScaler: TextScaler.linear(scale),
            disableAnimations: true,
          ),
          child: DeviceProfileScope(
            profile: device,
            child: LineupCanvas(child: child!),
          ),
        ),
        home: Scaffold(
          body: RepaintBoundary(
            key: const Key('license-render'),
            child: LicensesView(
              repository: FixtureLicenses(sources),
              onBack: back ?? () {},
            ),
          ),
        ),
      ),
    );
    await tester.pump();
    await tester.pump();
  }

  Future<void> open(WidgetTester tester, String label) async {
    await tester.ensureVisible(find.text(label));
    await tester.pumpAndSettle();
    await tester.tap(find.text(label));
    await tester.pump();
    await tester.pump();
  }

  testWidgets('handheld license names wrap at separators and speak intact', (
    tester,
  ) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    const handheld = DeviceProfile(
      host: TargetPlatform.android,
      formFactor: FormFactor.handheld,
    );
    // Observed in the Android package index and bundled runtime notices.
    const fragment = 'androidx.fragment:fragment';
    const okhttp =
        'com.squareup.okhttp3:okhttp:4.12.0 · '
        'okhttp3__internal__publicsuffix__NOTICE.txt';
    const fitted = 'androidx/multiplatformregistration-notice';
    const overwide =
        'multiplatformregistrationmultiplatformregistrationmultiplatformregistration';
    final names = [fragment, okhttp, fitted, overwide];
    final semantics = tester.ensureSemantics();
    try {
      await show(
        tester,
        [
          LicenseSource(
            'Android packages',
            () async => [
              for (final (index, name) in names.indexed)
                LicenseItem.document(
                  'android/$index',
                  name,
                  () async => 'Notice',
                ),
            ],
          ),
        ],
        size: const Size(360, 800),
        scale: 2,
        profile: handheld,
      );
      final scroll = find.byType(Scrollable).first;
      for (final (index, name) in names.indexed) {
        final row = find.byKey(ValueKey('license-row-android/$index'));
        await tester.scrollUntilVisible(row, 150, scrollable: scroll);
        final parts = find.descendant(
          of: row,
          matching: find.byWidgetPredicate(
            (widget) =>
                widget is RichText &&
                widget.text.toPlainText().contains(name.substring(0, 1)),
          ),
        );
        expect(parts, findsOneWidget);
        final paragraph = tester.renderObject<RenderParagraph>(parts);
        final boxes = _originalCharacterBoxes(paragraph, name);
        final lines = boxes.map((entry) => entry.box.top).toSet();
        expect(
          lines.length,
          name == overwide ? greaterThan(1) : greaterThanOrEqualTo(1),
        );
        final nodes = find.semantics
            .byAction(ui.SemanticsAction.tap)
            .evaluate();
        expect(
          nodes.where(
            (node) =>
                !node.isInvisible &&
                !node.isMergedIntoParent &&
                node.getSemanticsData().label == name,
          ),
          hasLength(1),
        );
        if (name != overwide) {
          for (var index = 0; index < boxes.length - 1; index++) {
            final current = boxes[index];
            final next = boxes[index + 1];
            if (next.index == current.index + 1 &&
                current.box.top != next.box.top) {
              expect(
                RegExp(r'[\s.:\-_/]').hasMatch(name[current.index]),
                isTrue,
                reason: name,
              );
            }
          }
        }
        if (name == okhttp) {
          expect(lines, hasLength(greaterThan(1)));
        }
        expect(find.bySemanticsLabel(name), findsOneWidget);
      }
      expect(tester.takeException(), isNull);
    } finally {
      semantics.dispose();
      await tester.pumpWidget(const SizedBox.shrink());
      debugDefaultTargetPlatformOverride = null;
    }
  });

  testWidgets('handheld license title wraps package names at separators', (
    tester,
  ) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    const handheld = DeviceProfile(
      host: TargetPlatform.android,
      formFactor: FormFactor.handheld,
    );
    const names = [
      'androidx.fragment:fragment',
      'androidx.lifecycle:lifecycle-common-java8',
      'com.squareup.okhttp3:okhttp',
    ];
    final semantics = tester.ensureSemantics();
    try {
      await show(
        tester,
        [
          LicenseSource(
            'Android packages',
            () async => [
              for (final (index, name) in names.indexed)
                LicenseItem.list('android/title/$index', name, [
                  LicenseItem.document(
                    'notice/$index',
                    'Notice',
                    () async => 'License text',
                  ),
                ]),
            ],
          ),
        ],
        size: const Size(360, 800),
        scale: 2,
        profile: handheld,
      );
      for (final (index, name) in names.indexed) {
        final row = find.byKey(ValueKey('license-row-android/title/$index'));
        await tester.ensureVisible(row);
        await tester.tap(row);
        await tester.pumpAndSettle();
        final title = find.byKey(const ValueKey('handheld-page-bar-title'));
        final richText = find.descendant(
          of: title,
          matching: find.byType(RichText),
        );
        expect(richText, findsOneWidget);
        final paragraph = tester.renderObject<RenderParagraph>(richText);
        final boxes = _originalCharacterBoxes(paragraph, name);
        expect(find.bySemanticsLabel(name), findsOneWidget);
        for (var index = 0; index < boxes.length - 1; index++) {
          final current = boxes[index];
          final next = boxes[index + 1];
          if (next.index == current.index + 1 &&
              current.box.top != next.box.top) {
            expect(
              RegExp(r'[\s.:\-_/]').hasMatch(name[current.index]),
              isTrue,
              reason: name,
            );
          }
        }
        await tester.tap(find.byTooltip('Back to Licenses'));
        await tester.pumpAndSettle();
      }
      expect(tester.takeException(), isNull);
    } finally {
      semantics.dispose();
      await tester.pumpWidget(const SizedBox.shrink());
      debugDefaultTargetPlatformOverride = null;
    }
  });

  testWidgets('handheld reading pages restore focus to the page-bar Back', (
    tester,
  ) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    const handheld = DeviceProfile(
      host: TargetPlatform.android,
      formFactor: FormFactor.handheld,
    );
    try {
      await show(
        tester,
        [
          LicenseSource(
            'Packages',
            () async => [
              LicenseItem.list('component', 'Component', [
                LicenseItem.document(
                  'notice',
                  'Notice',
                  () async => 'License text',
                ),
              ]),
            ],
          ),
        ],
        size: const Size(360, 800),
        profile: handheld,
      );
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await tester.pumpAndSettle();
      await tester.sendKeyEvent(LogicalKeyboardKey.select);
      await tester.pumpAndSettle();
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await tester.pumpAndSettle();
      await tester.sendKeyEvent(LogicalKeyboardKey.select);
      await tester.pumpAndSettle();
      expect(FocusManager.instance.primaryFocus?.debugLabel, 'Licenses back');
      expect(find.byTooltip('Back to Component'), findsOneWidget);
    } finally {
      await tester.pumpWidget(const SizedBox.shrink());
      debugDefaultTargetPlatformOverride = null;
    }
  });

  testWidgets('bundled subtitle fonts expose their offline OFL documents', (
    tester,
  ) async {
    final source = LicensesRepository().sources.singleWhere(
      (s) => s.title == 'Fonts and engine notices',
    );
    final items = await source.load();
    final names = [
      'JetBrains Mono',
      'Source Serif 4',
      'Courier Prime',
      'Comic Neue',
      'Dancing Script',
      'Alegreya Sans SC',
    ];
    // Read the actual bundled assets outside fake async, then let the UI's
    // reads complete inside its own zone without depending on host file IO.
    final documents = <String, String>{};
    await tester.runAsync(() async {
      for (final item in items) {
        documents[item.id] = await item.read!();
      }
    });
    final offline = LicensesRepository(
      assets: _PreloadedLicenseAssets(documents),
    ).sources.singleWhere((s) => s.title == source.title);
    await show(tester, [offline]);
    for (final name in names) {
      await open(tester, name);
      await tester.pumpAndSettle();
      expect(
        find.textContaining('SIL OPEN FONT LICENSE', findRichText: true),
        findsWidgets,
        reason: name,
      );
      await open(tester, '‹ Back to Licenses');
    }
    expect(tester.takeException(), isNull);
  });

  final example = [
    LicenseSource(
      'Native runtime',
      () async => [
        LicenseItem.list('freetype', 'FreeType', [
          LicenseItem.document(
            'ftl',
            'FTL.TXT',
            () async => 'Copyright © test\n\n    Indented text.\n',
            subtitle: 'FreeType · licenses/freetype/FTL.TXT',
          ),
        ]),
      ],
    ),
  ];

  testWidgets(
    'Android D-pad reaches Copy, reading and Back without trapping controls',
    (tester) async {
      debugDefaultTargetPlatformOverride = TargetPlatform.android;
      final highlightStrategy = FocusManager.instance.highlightStrategy;
      FocusManager.instance.highlightStrategy =
          FocusHighlightStrategy.alwaysTouch;
      try {
        String? clipboard;
        binding.defaultBinaryMessenger.setMockMethodCallHandler(
          SystemChannels.platform,
          (call) async {
            if (call.method == 'Clipboard.setData') {
              clipboard = (call.arguments as Map)['text'] as String;
            }
            return null;
          },
        );
        addTearDown(
          () => binding.defaultBinaryMessenger.setMockMethodCallHandler(
            SystemChannels.platform,
            null,
          ),
        );
        final text = List.filled(80, 'License paragraph.').join('\n\n');
        Color? actionInk(String label) => tester
            .widget<RichText>(
              find
                  .descendant(
                    of: find.widgetWithText(TextButton, label),
                    matching: find.byType(RichText),
                  )
                  .first,
            )
            .text
            .style
            ?.color;
        await show(tester, [
          LicenseSource(
            'Runtime',
            () async => [
              LicenseItem.list('component', 'Component', [
                LicenseItem.document('notice', 'Notice', () async => text),
              ]),
            ],
          ),
        ], isTv: true);
        final roles = LineupTheme.of(tester.element(find.byType(LicensesView)));
        await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
        await tester.pumpAndSettle();
        expect(FocusManager.instance.primaryFocus?.debugLabel, 'Component');
        await tester.sendKeyEvent(LogicalKeyboardKey.select);
        await tester.pumpAndSettle();
        await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
        await tester.pumpAndSettle();
        expect(FocusManager.instance.primaryFocus?.debugLabel, 'Notice');
        await tester.sendKeyEvent(LogicalKeyboardKey.select);
        await tester.pumpAndSettle();
        final scroll = tester
            .widget<CustomScrollView>(find.byType(CustomScrollView))
            .controller!;
        expect(scroll.offset, 0);
        expect(actionInk('‹ Back to Component'), roles.onFocus);
        expect(actionInk('Copy document'), roles.primaryText);
        await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
        await tester.pumpAndSettle();
        expect(scroll.offset, 0);
        expect(
          FocusManager.instance.primaryFocus?.debugLabel,
          'Copy license document',
        );
        expect(actionInk('‹ Back to Component'), roles.primaryText);
        expect(actionInk('Copy document'), roles.onFocus);
        await tester.sendKeyEvent(LogicalKeyboardKey.select);
        await tester.pumpAndSettle();
        expect(clipboard, text);
        expect(find.text('Document copied'), findsOneWidget);
        await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
        await tester.pumpAndSettle();
        expect(
          FocusManager.instance.primaryFocus?.debugLabel,
          'License document',
        );
        final surface = tester.widget<ColoredBox>(
          find.byKey(const Key('licenses-reading-surface')),
        );
        expect(
          surface.color,
          LineupTheme.of(tester.element(find.byType(LicensesView)))
              .focusedSurface,
        );
        final paragraph = tester.widget<Text>(
          find.text('License paragraph.').first,
        );
        expect(paragraph.style!.color, const Color(0xFF090806));
        expect(actionInk('‹ Back to Component'), roles.onFocus);
        expect(actionInk('Copy document'), roles.onFocus);
        final background = tester.renderObject<RenderBox>(
          find.byKey(const Key('licenses-reading-surface')),
        );
        final inset = LineupFocusFrame.contentClearance;
        expect(
          tester.getRect(find.byType(CustomScrollView)),
          Rect.fromPoints(
            background.localToGlobal(Offset(inset, inset)),
            background.localToGlobal(
              Offset(
                background.size.width - inset,
                background.size.height - inset,
              ),
            ),
          ),
        );
        await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
        await tester.pumpAndSettle();
        expect(scroll.offset, 48);
        await tester.sendKeyEvent(LogicalKeyboardKey.arrowLeft);
        await tester.pumpAndSettle();
        expect(
          FocusManager.instance.primaryFocus?.debugLabel,
          'Copy license document',
        );
        await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
        await tester.pumpAndSettle();
        expect(
          FocusManager.instance.primaryFocus?.debugLabel,
          'License document',
        );
        // Reach both bounds using the same remote keys, retaining reader focus.
        for (var i = 0; i < 100; i++) {
          await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
        }
        await tester.pumpAndSettle();
        expect(scroll.offset, scroll.position.maxScrollExtent);
        expect(
          FocusManager.instance.primaryFocus?.debugLabel,
          'License document',
        );
        for (var i = 0; i < 100 && scroll.offset > 0; i++) {
          await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
        }
        await tester.pumpAndSettle();
        expect(scroll.offset, 0);
        await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
        await tester.pumpAndSettle();
        expect(
          FocusManager.instance.primaryFocus?.debugLabel,
          'Copy license document',
        );
        await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
        await tester.pumpAndSettle();
        expect(FocusManager.instance.primaryFocus?.debugLabel, 'Licenses back');
        expect(actionInk('Copy document'), roles.primaryText);
        await tester.sendKeyEvent(LogicalKeyboardKey.select);
        await tester.pumpAndSettle();
        expect(FocusManager.instance.primaryFocus?.debugLabel, 'Notice');
      } finally {
        await tester.pumpWidget(const SizedBox.shrink());
        FocusManager.instance.highlightStrategy = highlightStrategy;
        debugDefaultTargetPlatformOverride = null;
      }
    },
  );

  testWidgets('Android loading and failed documents retain Back and Retry', (
    tester,
  ) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    final pending = Completer<String>();
    var attempts = 0;
    try {
      await show(tester, [
        LicenseSource(
          'Runtime',
          () async => [
            LicenseItem.document(
              'notice',
              'Notice',
              () => attempts++ == 0
                  ? pending.future
                  : Future.value('Recovered notice'),
            ),
          ],
        ),
      ], isTv: true);
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await tester.sendKeyEvent(LogicalKeyboardKey.select);
      await tester.pump();
      expect(find.text('Loading license document…'), findsOneWidget);
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await tester.pump();
      expect(FocusManager.instance.primaryFocus?.debugLabel, 'Licenses back');
      pending.completeError(StateError('synthetic private path'));
      await tester.pumpAndSettle();
      expect(
        find.text('This license document could not be loaded.'),
        findsOneWidget,
      );
      expect(find.textContaining('synthetic private path'), findsNothing);
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await tester.pumpAndSettle();
      expect(
        (FocusManager.instance.primaryFocus?.context
                    ?.findAncestorWidgetOfExactType<OutlinedButton>()
                    ?.child
                as Text?)
            ?.data,
        'Retry',
      );
      await tester.sendKeyEvent(LogicalKeyboardKey.select);
      await tester.pumpAndSettle();
      expect(find.text('Recovered notice'), findsOneWidget);
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
      await tester.pumpAndSettle();
      expect(FocusManager.instance.primaryFocus?.debugLabel, 'Licenses back');
    } finally {
      await tester.pumpWidget(const SizedBox.shrink());
      debugDefaultTargetPlatformOverride = null;
    }
  });

  testWidgets('desktop reader keys still scroll from the Back action', (
    tester,
  ) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.linux;
    try {
      await show(tester, [
        LicenseSource(
          'Runtime',
          () async => [
            LicenseItem.document(
              'notice',
              'Notice',
              () async => List.filled(80, 'Desktop paragraph.').join('\n\n'),
            ),
          ],
        ),
      ]);
      await open(tester, 'Notice');
      final scroll = tester
          .widget<CustomScrollView>(find.byType(CustomScrollView))
          .controller!;
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await tester.pumpAndSettle();
      expect(scroll.offset, 48);
      expect(FocusManager.instance.primaryFocus?.debugLabel, 'Licenses back');
      await tester.sendKeyEvent(LogicalKeyboardKey.end);
      await tester.pumpAndSettle();
      expect(scroll.offset, scroll.position.maxScrollExtent);
      await tester.sendKeyEvent(LogicalKeyboardKey.home);
      await tester.pumpAndSettle();
      expect(scroll.offset, 0);
    } finally {
      await tester.pumpWidget(const SizedBox.shrink());
      debugDefaultTargetPlatformOverride = null;
    }
  });

  testWidgets('component/file/back retain focus and exact full-document copy', (
    tester,
  ) async {
    var left = 0;
    String? clipboard;
    binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      (call) async {
        if (call.method == 'Clipboard.setData') {
          clipboard = (call.arguments as Map)['text'] as String;
        }
        return null;
      },
    );
    addTearDown(
      () => binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        null,
      ),
    );
    await show(tester, example, back: () => left++);
    expect(FocusManager.instance.primaryFocus?.debugLabel, 'Licenses back');
    await open(tester, 'FreeType');
    await open(tester, 'FTL.TXT');
    expect(find.text('Copyright © test'), findsOneWidget);
    expect(find.text('    Indented text.\n'), findsOneWidget);
    await open(tester, 'Copy document');
    expect(clipboard, 'Copyright © test\n\n    Indented text.\n');
    expect(find.text('Document copied'), findsOneWidget);
    await open(tester, '‹ Back to FreeType');
    expect(FocusManager.instance.primaryFocus?.debugLabel, 'FTL.TXT');
    await open(tester, '‹ Back to Licenses');
    expect(FocusManager.instance.primaryFocus?.debugLabel, 'FreeType');
    await open(tester, '‹ Back to Support');
    expect(left, 1);
  });

  for (final configuration in [
    (
      name: 'desktop wide',
      size: const Size(1920, 1080),
      scale: 1.0,
      tv: false,
      wrapped: false,
    ),
    (
      name: 'desktop narrow enlarged',
      size: const Size(640, 600),
      scale: 2.0,
      tv: false,
      wrapped: true,
    ),
    (
      name: 'TV enlarged',
      size: const Size(1920, 1080),
      scale: 1.3,
      tv: true,
      wrapped: false,
    ),
  ]) {
    testWidgets(
      'copy feedback reserves the document origin ${configuration.name}',
      (tester) async {
        var failCopy = false;
        binding.defaultBinaryMessenger.setMockMethodCallHandler(
          SystemChannels.platform,
          (call) async {
            if (call.method == 'Clipboard.setData' && failCopy) {
              throw PlatformException(code: 'clipboard-unavailable');
            }
            return null;
          },
        );
        addTearDown(
          () => binding.defaultBinaryMessenger.setMockMethodCallHandler(
            SystemChannels.platform,
            null,
          ),
        );
        const firstParagraph = 'First license paragraph.';
        await show(
          tester,
          [
            LicenseSource(
              'Runtime',
              () async => [
                LicenseItem.document(
                  'notice',
                  'Notice',
                  () async => '$firstParagraph\n\nSecond license paragraph.',
                ),
              ],
            ),
          ],
          size: configuration.size,
          scale: configuration.scale,
          isTv: configuration.tv,
        );
        await open(tester, 'Notice');
        final copy = find.widgetWithText(TextButton, 'Copy document');
        await tester.ensureVisible(copy);
        await tester.pumpAndSettle();
        final paragraphOrigin = tester.getTopLeft(find.text(firstParagraph));
        final copyBounds = tester.getRect(copy);
        final paragraph = find.descendant(
          of: find.text(firstParagraph),
          matching: find.byType(RichText),
        );
        expect(
          tester.widget<RichText>(paragraph).selectionRegistrar,
          isNotNull,
        );
        final feedbackStack = find
            .ancestor(
              of: find.byKey(const Key('licenses-copy-feedback')),
              matching: find.byType(Stack),
            )
            .first;
        for (final text in tester.widgetList<RichText>(
          find.descendant(of: feedbackStack, matching: find.byType(RichText)),
        )) {
          expect(text.selectionRegistrar, isNull);
        }

        expect(
          tester.semantics.simulatedAccessibilityTraversal().where(
            (node) =>
                node.label.contains('Could not copy the document. Try again.'),
          ),
          isEmpty,
        );

        for (final failed in [false, true]) {
          failCopy = failed;
          await tester.tap(copy);
          await tester.pumpAndSettle();
          final feedbackLabel = failed
              ? 'Could not copy the document. Try again.'
              : 'Document copied';
          final feedback = find.descendant(
            of: find.byKey(const Key('licenses-copy-feedback')),
            matching: find.text(feedbackLabel),
          );
          expect(feedback, findsOneWidget);
          expect(
            tester
                .widget<RichText>(
                  find.descendant(
                    of: feedback,
                    matching: find.byType(RichText),
                  ),
                )
                .selectionRegistrar,
            isNull,
          );
          expect(tester.getTopLeft(find.text(firstParagraph)), paragraphOrigin);
          final feedbackBounds = tester.getRect(feedback);
          if (configuration.wrapped) {
            expect(feedbackBounds.top, greaterThanOrEqualTo(copyBounds.bottom));
          } else {
            expect(feedbackBounds.left, greaterThan(copyBounds.right));
            expect(feedbackBounds.center.dy, closeTo(copyBounds.center.dy, .1));
          }
          final feedbackNodes = tester.semantics
              .simulatedAccessibilityTraversal()
              .where((node) => node.label == feedbackLabel);
          expect(feedbackNodes, hasLength(1));
          expect(
            feedbackNodes.single
                .getSemanticsData()
                .flagsCollection
                .isLiveRegion,
            isTrue,
          );
          final ink = tester
              .renderObject<RenderParagraph>(
                find.descendant(of: feedback, matching: find.byType(RichText)),
              )
              .text
              .style!
              .color;
          expect(ink, LineupTheme.of(tester.element(feedback)).secondaryText);
          expect(tester.takeException(), isNull);
        }
        await tester.pumpWidget(const SizedBox.shrink());
      },
      semanticsEnabled: true,
    );
  }

  testWidgets(
    'group partial failure, loading, retry and dispose ignore stale work',
    (tester) async {
      var attempts = 0;
      final pending = Completer<List<LicenseItem>>();
      await show(tester, [
        ...example,
        LicenseSource('Unavailable', () async {
          if (attempts++ == 0) throw StateError('private path must not appear');
          return [
            LicenseItem.document('retry', 'Recovered', () async => 'All text'),
          ];
        }),
        LicenseSource('Slow', () => pending.future),
      ]);
      expect(find.text('FreeType'), findsOneWidget);
      expect(find.text('These licenses could not be loaded.'), findsOneWidget);
      expect(find.text('Loading licenses…'), findsOneWidget);
      final renderDirectory = Platform.environment['LINEUP_LICENSE_RENDER_DIR'];
      if (renderDirectory != null) {
        await tester.runAsync(() async {
          final image = await tester
              .renderObject<RenderRepaintBoundary>(
                find.byKey(const Key('license-render')),
              )
              .toImage(pixelRatio: .8);
          final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
          await Directory(renderDirectory).create(recursive: true);
          await File('$renderDirectory/partial-failure-1280x720.png')
              .writeAsBytes(bytes!.buffer.asUint8List());
          image.dispose();
        });
      }
      expect(find.textContaining('private path'), findsNothing);
      await open(tester, 'Retry');
      expect(find.text('Recovered'), findsOneWidget);
      await tester.pumpWidget(const SizedBox());
      pending.complete([]);
      await tester.pump();
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('document failure and retry preserve Back and sanitize errors', (
    tester,
  ) async {
    var attempts = 0;
    await show(tester, [
      LicenseSource(
        'Documents',
        () async => [
          LicenseItem.document('bad', 'Notice', () async {
            if (attempts++ == 0) throw StateError('secret diagnostics');
            return 'Recovered document';
          }),
        ],
      ),
    ]);
    await open(tester, 'Notice');
    expect(
      find.text('This license document could not be loaded.'),
      findsOneWidget,
    );
    expect(find.textContaining('secret diagnostics'), findsNothing);
    await open(tester, 'Retry');
    expect(find.text('Recovered document'), findsOneWidget);
  });

  testWidgets('Down on TV brings back a Retry that is cut at the top', (
    tester,
  ) async {
    LicenseSource failing(String title) =>
        LicenseSource(title, () async => throw StateError('failed'));
    await show(tester, [
      failing('First'),
      failing('Second'),
      LicenseSource(
        'Components',
        () async => [
          for (var i = 0; i < 20; i++)
            LicenseItem.document('$i', 'Component $i', () async => 'Text'),
        ],
      ),
    ], isTv: true);
    Focus.of(tester.element(find.text('Retry').first)).requestFocus();
    await tester.pumpAndSettle();
    final second = find.text('Retry').last;
    final button = find.ancestor(
      of: second,
      matching: find.byType(OutlinedButton),
    );
    final view = tester.getRect(find.byType(CustomScrollView));
    final scroll = tester
        .state<ScrollableState>(find.byType(Scrollable).first)
        .position;
    scroll.jumpTo(
      scroll.pixels +
          (tester.getRect(button).center.dy - view.top) /
              LineupCanvas.scaleOf(tester.element(second)),
    );
    await tester.pumpAndSettle();
    expect(tester.getRect(button).top, lessThan(view.top));
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await tester.pumpAndSettle();
    expect(Focus.of(tester.element(second)).hasPrimaryFocus, isTrue);
    expect(tester.getRect(button).top, greaterThanOrEqualTo(view.top));
  });

  testWidgets('index scroll position and row focus survive document return', (
    tester,
  ) async {
    await show(tester, [
      LicenseSource(
        'Many components',
        () async => [
          for (var i = 0; i < 40; i++)
            LicenseItem.document(
              'item-$i',
              'Component $i',
              () async => 'Full text',
            ),
        ],
      ),
    ]);
    await tester.scrollUntilVisible(find.text('Component 20'), 300);
    final scroll = tester
        .state<ScrollableState>(find.byType(Scrollable).first)
        .position
        .pixels;
    await open(tester, 'Component 20');
    await open(tester, '‹ Back to Licenses');
    expect(
      tester
          .state<ScrollableState>(find.byType(Scrollable).first)
          .position
          .pixels,
      closeTo(scroll, 1),
    );
    expect(FocusManager.instance.primaryFocus?.debugLabel, 'Component 20');
  });

  testWidgets(
    'native Android index labels render with notice identity retained',
    (tester) async {
      const channel = MethodChannel('lineup/platform');
      binding.defaultBinaryMessenger.setMockMethodCallHandler(
        channel,
        (call) async => [
          {'id': 'build', 'path': 'BUILD-INFO.txt', 'bytes': 10},
          {
            'id': 'summary',
            'path': 'licenses/NOTICES-SUMMARY.txt',
            'bytes': 10,
          },
          {
            'id': 'activity',
            'path': 'licenses/androidx.activity__activity/Apache.txt',
            'bytes': 10,
          },
          {
            'id': 'media3',
            'path': 'licenses/androidx.media3__media3-exoplayer/Apache.txt',
            'bytes': 10,
          },
          {
            'id': 'okhttp',
            'path': 'licenses/com.squareup.okhttp3__okhttp/Apache.txt',
            'bytes': 10,
          },
        ],
      );
      addTearDown(() {
        debugDefaultTargetPlatformOverride = null;
        binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, null);
      });
      for (final android in [true, false]) {
        debugDefaultTargetPlatformOverride = android
            ? TargetPlatform.android
            : TargetPlatform.macOS;
        final groups = await LicensesRepository().sources.first.load();
        for (final size in [const Size(1280, 720), const Size(1920, 1080)]) {
          await show(
            tester,
            [LicenseSource('Native runtime', () async => groups)],
            size: size,
            isTv: android,
          );
          await tester.pumpAndSettle();
          for (final group in groups) {
            expect(find.text(group.title), findsOneWidget);
          }
          expect(tester.takeException(), isNull);
          final directory = Platform.environment['LINEUP_LICENSE_RENDER_DIR'];
          if (directory != null) {
            await tester.runAsync(() async {
              final image = await tester
                  .renderObject<RenderRepaintBoundary>(
                    find.byKey(const Key('license-render')),
                  )
                  .toImage(
                    pixelRatio: LineupCanvas.scaleFor(
                      size,
                      formFactor: profileFor(android).formFactor,
                    ),
                  );
              final bytes = await image.toByteData(
                format: ui.ImageByteFormat.png,
              );
              await Directory(directory).create(recursive: true);
              await File(
                '$directory/index-${android ? 'tv' : 'desktop'}-${size.width.toInt()}x${size.height.toInt()}.png',
              ).writeAsBytes(bytes!.buffer.asUint8List());
              image.dispose();
            });
          }
          await tester.pumpWidget(const SizedBox());
        }
      }
      debugDefaultTargetPlatformOverride = null;
    },
  );

  testWidgets('long real notice renders across sizes, text scales and themes', (
    tester,
  ) async {
    final file = File(
      'build/macos-runtime/dist/arm64/licenses/glslang/NOTICES.txt',
    );
    final text = file.existsSync()
        ? file.readAsStringSync()
        : List.filled(
            200,
            'Copyright fixture\n\nFull license terms and https://example.invalid/${'a' * 120}\n',
          ).join();
    final directory = Platform.environment['LINEUP_LICENSE_RENDER_DIR'];
    for (final entry in [
      (const Size(1280, 720), 1.0, '1280x720', LineupThemeName.emberSteel),
      (const Size(1920, 1080), 1.0, '1920x1080', LineupThemeName.emberSteel),
      (const Size(800, 600), 1.0, '800x600', LineupThemeName.slatePine),
      (const Size(1280, 720), 2.0, 'text-scale-2', LineupThemeName.emberSteel),
      (
        const Size(640, 360),
        2.0,
        'short-large-text',
        LineupThemeName.emberSteel,
      ),
    ]) {
      await show(
        tester,
        [
          LicenseSource(
            'Native runtime',
            () async => [
              LicenseItem.document(
                'glslang',
                'glslang NOTICES.txt',
                () async => text,
              ),
            ],
          ),
        ],
        size: entry.$1,
        scale: entry.$2,
        theme: entry.$4,
      );
      await open(tester, 'glslang NOTICES.txt');
      expect(tester.takeException(), isNull);
      await tester.scrollUntilVisible(find.text('Copy document'), 150);
      await tester.ensureVisible(find.text('Copy document'));
      await tester.pump();
      final semantics = tester.ensureSemantics();
      expect(find.bySemanticsLabel('Copy document'), findsOneWidget);
      semantics.dispose();
      await tester.sendKeyEvent(LogicalKeyboardKey.home);
      await tester.pump();
      if (directory != null) {
        await tester.runAsync(() async {
          final image = await tester
              .renderObject<RenderRepaintBoundary>(
                find.byKey(const Key('license-render')),
              )
              .toImage(pixelRatio: LineupCanvas.scaleFor(entry.$1));
          final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
          await Directory(directory).create(recursive: true);
          await File('$directory/reader-${entry.$3}.png')
              .writeAsBytes(bytes!.buffer.asUint8List());
          image.dispose();
        });
      }
      await tester.pumpWidget(const SizedBox());
    }
  });
}

List<({int index, TextBox box})> _originalCharacterBoxes(
  RenderParagraph paragraph,
  String original,
) {
  final rendered = paragraph.text.toPlainText(includeSemanticsLabels: false);
  final result = <({int index, TextBox box})>[];
  var renderedOffset = 0;
  for (
    var originalOffset = 0;
    originalOffset < original.length;
    originalOffset++
  ) {
    while (renderedOffset < rendered.length &&
        rendered[renderedOffset] != original[originalOffset]) {
      renderedOffset++;
    }
    if (renderedOffset >= rendered.length) break;
    final boxes = paragraph.getBoxesForSelection(
      TextSelection(
        baseOffset: renderedOffset,
        extentOffset: renderedOffset + 1,
      ),
    );
    if (boxes.isEmpty) break;
    result.add((index: originalOffset, box: boxes.first));
    renderedOffset++;
  }
  return result;
}

class _PreloadedLicenseAssets extends CachingAssetBundle {
  _PreloadedLicenseAssets(this.documents);
  final Map<String, String> documents;
  @override
  Future<String> loadString(String key, {bool cache = true}) async =>
      documents[key]!;
  @override
  Future<ByteData> load(String key) =>
      throw UnsupportedError('Text assets only');
}
