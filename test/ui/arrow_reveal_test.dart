import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lineup_desktop/settings/lineup_settings.dart';
import 'package:lineup_desktop/ui/app_theme.dart';
import 'package:lineup_desktop/ui/lineup_controls.dart';
import 'package:lineup_desktop/ui/lineup_focus.dart';
import 'package:lineup_desktop/ui/lineup_scroll_edge_fade.dart';
import 'package:lineup_desktop/ui/lineup_text_field_activation.dart';
import 'package:material_ui/material_ui.dart';

import '../support/device_profile_test_support.dart';

const _up = LogicalKeyboardKey.arrowUp;
const _down = LogicalKeyboardKey.arrowDown;
const _left = LogicalKeyboardKey.arrowLeft;
const _right = LogicalKeyboardKey.arrowRight;

/// An arrow key on TV leaves the control it reached whole in view. The views
/// here are 300 high.
void main() {
  /// Two columns, where the arrows find a neighbor that is partly or wholly
  /// out of view.
  Widget columns(ScrollController scroll) => SizedBox(
    height: 300,
    child: SingleChildScrollView(
      controller: scroll,
      child: SizedBox(
        height: 1000,
        child: Stack(
          children: [
            _at(0, 200, 'left', height: 200),
            _at(300, 200, 'right', height: 40),
            _at(300, 900, 'end', height: 40),
          ],
        ),
      ),
    ),
  );

  testWidgets('Right brings back a control above the view, Left one below', (
    tester,
  ) async {
    final scroll = ScrollController();
    addTearDown(scroll.dispose);
    await _pump(tester, columns(scroll));
    _focus('left');
    scroll.jumpTo(230);
    await tester.pumpAndSettle();
    await _press(tester, _right);
    expect(_focused, 'right');
    expect(scroll.offset, 200);
    // Whole in view already: nothing moves.
    scroll.jumpTo(100);
    await tester.pumpAndSettle();
    await _press(tester, _left);
    expect(_focused, 'left');
    expect(scroll.offset, 100);
    _focus('right');
    scroll.jumpTo(50);
    await tester.pumpAndSettle();
    await _press(tester, _left);
    expect(_focused, 'left');
    expect(scroll.offset, 100);
  });

  testWidgets('desktop keeps the ordinary traversal', (tester) async {
    final scroll = ScrollController();
    addTearDown(scroll.dispose);
    await _pump(tester, columns(scroll), profile: desktopProfile);
    _focus('left');
    scroll.jumpTo(230);
    await tester.pumpAndSettle();
    await _press(tester, _right);
    expect(_focused, 'right');
    expect(scroll.offset, 230);
    expect(
      find.descendant(
        of: find.byType(LineupFocusScope),
        matching: find.byWidgetPredicate(
          (widget) =>
              widget is Actions &&
              widget.actions.containsKey(DirectionalFocusIntent) &&
              widget.child is Navigator,
        ),
      ),
      findsNothing,
    );
  });

  testWidgets('a press that moves nothing scrolls nothing', (tester) async {
    final scroll = ScrollController();
    addTearDown(scroll.dispose);
    await _pump(tester, columns(scroll));
    _focus('right');
    scroll.jumpTo(230);
    await tester.pumpAndSettle();
    await _press(tester, _right);
    expect(_focused, 'right');
    expect(scroll.offset, 230);
    // Nor does a focus that no arrow moved.
    _focus('left');
    await tester.pumpAndSettle();
    expect(scroll.offset, 230);
  });

  testWidgets('a control taller than the view shows from its top', (
    tester,
  ) async {
    final scroll = ScrollController();
    addTearDown(scroll.dispose);
    await _pump(
      tester,
      SizedBox(
        height: 300,
        child: SingleChildScrollView(
          controller: scroll,
          child: SizedBox(
            height: 1200,
            child: Stack(
              children: [
                _at(0, 0, 'top', height: 50),
                _at(0, 100, 'tall', height: 500),
              ],
            ),
          ),
        ),
      ),
    );
    _focus('top');
    await tester.pumpAndSettle();
    await _press(tester, _down);
    expect(_focused, 'tall');
    expect(scroll.offset, 100);
  });

  testWidgets('only the control comes into view in nested scroll views', (
    tester,
  ) async {
    final outer = ScrollController(), inner = ScrollController();
    addTearDown(outer.dispose);
    addTearDown(inner.dispose);
    await _pump(
      tester,
      SizedBox(
        height: 300,
        child: SingleChildScrollView(
          controller: outer,
          child: SizedBox(
            height: 1000,
            child: Stack(
              children: [
                _at(0, 210, 'beside', height: 160),
                Positioned(
                  left: 300,
                  top: 150,
                  width: 200,
                  height: 400,
                  child: SingleChildScrollView(
                    key: const Key('panel'),
                    controller: inner,
                    child: SizedBox(
                      height: 900,
                      child: Stack(
                        children: [_at(0, 100, 'inside', height: 40)],
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
    _focus('beside');
    inner.jumpTo(120);
    outer.jumpTo(200);
    await tester.pumpAndSettle();
    await _press(tester, _right);
    expect(_focused, 'inside');
    expect(inner.offset, 100);
    // At the top of the panel, which itself stays taller than the page.
    expect(outer.offset, 150);
    _expectWhole(tester, 'inside', outer, inner);
  });

  for (final large in [false, true]) {
    testWidgets('it clears the edge fade and the focus frame, large $large', (
      tester,
    ) async {
      final scroll = ScrollController();
      addTearDown(scroll.dispose);
      await _pump(
        tester,
        large: large,
        SizedBox(
          height: 300,
          child: LineupScrollEdgeFade.mask(
            height: 40,
            child: SingleChildScrollView(
              controller: scroll,
              child: SizedBox(
                height: 600,
                child: Stack(
                  children: [
                    _at(0, 100, 'first', height: 50),
                    _at(0, 300, 'second', height: 50),
                    _at(0, 550, 'last', height: 50),
                  ],
                ),
              ),
            ),
          ),
        ),
      );
      final frame = large ? LineupFocusFrame.contentClearance : 0;
      _focus('first');
      await tester.pumpAndSettle();
      await _press(tester, _down);
      expect(_focused, 'second');
      expect(scroll.offset, 350 + 40 + frame - 300);
      // The end of the list has no fade.
      await _press(tester, _down);
      expect(_focused, 'last');
      expect(scroll.offset, 300);
      await _press(tester, _up);
      expect(_focused, 'second');
      expect(scroll.offset, 300 - frame);
    });
  }

  for (final motion in [false, true]) {
    testWidgets('a row that reveals itself goes first, motion $motion', (
      tester,
    ) async {
      final scroll = ScrollController();
      addTearDown(scroll.dispose);
      final offsets = <double>[];
      scroll.addListener(() => offsets.add(scroll.offset));
      await _pump(
        tester,
        motion: motion,
        SizedBox(
          height: 300,
          child: ListView(
            controller: scroll,
            children: [
              for (var i = 0; i < 40; i++)
                LineupRowSurface(
                  selected: false,
                  child: Padding(
                    padding: const EdgeInsets.symmetric(vertical: 30),
                    child: _control('row $i', height: 40),
                  ),
                ),
            ],
          ),
        ),
      );
      _focus('row 0');
      await tester.pumpAndSettle();
      for (var i = 1; i < 12; i++) {
        offsets.clear();
        await _press(tester, _down);
        expect(_focused, 'row $i');
        // One way only, to the end of the row and not back.
        expect(scroll.offset, (100.0 * (i + 1) - 300).clamp(0, 4000));
        expect(offsets, orderedEquals([...offsets]..sort()));
      }
      for (var i = 10; i >= 0; i--) {
        offsets.clear();
        await _press(tester, _up);
        expect(_focused, 'row $i');
        expect(scroll.offset, lessThanOrEqualTo(100 * i));
        expect(scroll.offset + 300, greaterThanOrEqualTo(100 * (i + 1)));
        expect(offsets.reversed, orderedEquals([...offsets]..sort()));
      }
    });
  }

  testWidgets('held keys pass a lazy list and stop whole at both ends', (
    tester,
  ) async {
    final scroll = ScrollController();
    addTearDown(scroll.dispose);
    await _pump(
      tester,
      SizedBox(
        height: 330,
        child: ListView.builder(
          controller: scroll,
          itemCount: 100,
          itemBuilder: (_, i) => _control('item $i', height: 50),
        ),
      ),
    );
    _focus('item 0');
    await tester.pumpAndSettle();
    for (final (key, last) in [(_down, 'item 99'), (_up, 'item 0')]) {
      await tester.sendKeyDownEvent(key);
      for (var i = 0; i < 120; i++) {
        await tester.pump(const Duration(milliseconds: 33));
        await tester.sendKeyRepeatEvent(key);
      }
      await tester.sendKeyUpEvent(key);
      await tester.pumpAndSettle();
      expect(_focused, last);
      _expectWhole(tester, last, scroll);
    }
  });

  testWidgets('scrolling under way ends first, and a pointer cancels it', (
    tester,
  ) async {
    final scroll = ScrollController();
    addTearDown(scroll.dispose);
    await _pump(tester, columns(scroll), motion: true);
    for (final pointer in [false, true]) {
      _focus('left');
      scroll.jumpTo(180);
      await tester.pumpAndSettle();
      await tester.sendKeyEvent(_right);
      final done = scroll.animateTo(
        500,
        duration: const Duration(milliseconds: 200),
        curve: Curves.linear,
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));
      expect(_focused, 'right');
      expect(scroll.offset, inExclusiveRange(200, 500));
      if (pointer) {
        // Beside the scroll view, so that its scrolling goes on.
        await tester.tapAt(const Offset(790, 590));
      }
      await tester.pumpAndSettle();
      await done;
      expect(scroll.offset, pointer ? 500 : 200);
    }
  });

  testWidgets('going there and back before layout leaves one reveal', (
    tester,
  ) async {
    final scroll = ScrollController();
    addTearDown(scroll.dispose);
    await _pump(tester, columns(scroll), motion: true);
    _focus('left');
    scroll.jumpTo(180);
    await tester.pumpAndSettle();
    final scrolling = scroll.position.isScrollingNotifier;
    // ignore: invalid_use_of_protected_member
    bool listened() => scrolling.hasListeners;
    final before = listened();
    final done = scroll.animateTo(
      500,
      duration: const Duration(milliseconds: 200),
      curve: Curves.linear,
    );
    await tester.sendKeyEvent(_right);
    await tester.sendKeyEvent(_left);
    await tester.sendKeyEvent(_right);
    expect(_focused, 'right');
    await tester.pumpAndSettle();
    await done;
    expect(scroll.offset, 200);
    expect(before, isFalse);
    expect(listened(), isFalse);
  });

  testWidgets('focus that left and came back drops the waiting reveal', (
    tester,
  ) async {
    final scroll = ScrollController();
    addTearDown(scroll.dispose);
    await _pump(tester, columns(scroll), motion: true);
    _focus('left');
    scroll.jumpTo(180);
    await tester.pumpAndSettle();
    await tester.sendKeyEvent(_right);
    final done = scroll.animateTo(
      500,
      duration: const Duration(milliseconds: 200),
      curve: Curves.linear,
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));
    _focus('end');
    await tester.pump();
    _focus('right');
    await tester.pumpAndSettle();
    await done;
    expect(_focused, 'right');
    expect(scroll.offset, 500);
  });

  testWidgets('a pointer drops the reveal, also when a key follows', (
    tester,
  ) async {
    final scroll = ScrollController();
    addTearDown(scroll.dispose);
    await _pump(tester, columns(scroll));
    _focus('left');
    scroll.jumpTo(230);
    await tester.pumpAndSettle();
    await tester.sendKeyEvent(_right);
    await tester.tapAt(const Offset(790, 590));
    await tester.sendKeyEvent(LogicalKeyboardKey.select);
    await tester.pumpAndSettle();
    expect(_focused, 'right');
    expect(scroll.offset, 230);
  });

  testWidgets('it works in a dialog and leaves menus their own arrows', (
    tester,
  ) async {
    final scroll = ScrollController();
    addTearDown(scroll.dispose);
    late BuildContext page;
    await _pump(
      tester,
      Builder(
        builder: (context) {
          page = context;
          return MenuAnchor(
            menuChildren: [
              for (var i = 0; i < 3; i++)
                MenuItemButton(onPressed: () {}, child: Text('choice $i')),
            ],
            builder: (context, menu, _) =>
                TextButton(onPressed: menu.open, child: const Text('Menu')),
          );
        },
      ),
    );
    await tester.tap(find.text('Menu'));
    await tester.pumpAndSettle();
    for (final choice in ['choice 0', 'choice 1', 'choice 2']) {
      await _press(tester, _down);
      expect(Focus.of(tester.element(find.text(choice))).hasFocus, isTrue);
    }
    await _press(tester, LogicalKeyboardKey.escape);
    final closed = showDialog<void>(
      context: page,
      builder: (_) => Dialog(child: columns(scroll)),
    );
    await tester.pumpAndSettle();
    _focus('left');
    scroll.jumpTo(230);
    await tester.pumpAndSettle();
    await _press(tester, _right);
    expect(_focused, 'right');
    expect(scroll.offset, 200);
    // The route goes away while its scroll view still moves.
    _focus('left');
    await tester.pumpAndSettle();
    await tester.sendKeyEvent(_right);
    scroll
        .animateTo(
          600,
          duration: const Duration(seconds: 2),
          curve: Curves.ease,
        )
        .ignore();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));
    Navigator.pop(page);
    await tester.pumpAndSettle();
    await closed;
    expect(tester.takeException(), isNull);
  });

  testWidgets('an arrow out of a text field that is edited does the same', (
    tester,
  ) async {
    final scroll = ScrollController();
    addTearDown(scroll.dispose);
    await _pump(
      tester,
      SizedBox(
        height: 300,
        child: SingleChildScrollView(
          controller: scroll,
          child: SizedBox(
            height: 900,
            child: Stack(
              children: [
                Positioned(
                  top: 100,
                  width: 200,
                  child: LineupTextFieldActivation(
                    builder: (_, focus, done) =>
                        TextField(focusNode: focus, onEditingComplete: done),
                  ),
                ),
                _at(0, 300, 'tall', height: 400),
              ],
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.byType(TextField));
    await tester.pumpAndSettle();
    expect(
      tester.widget<TextField>(find.byType(TextField)).focusNode!.hasFocus,
      isTrue,
    );
    await _press(tester, _down);
    expect(_focused, 'tall');
    expect(scroll.offset, 300);
  });
}

final _nodes = <String, FocusNode>{};
void _focus(String name) => _nodes[name]!.requestFocus();
String? get _focused => FocusManager.instance.primaryFocus?.debugLabel;

Future<void> _press(WidgetTester tester, LogicalKeyboardKey key) async {
  await tester.sendKeyEvent(key);
  await tester.pumpAndSettle();
}

class _Control extends StatefulWidget {
  const _Control(this.name, this.height);
  final String name;
  final double height;
  @override
  State<_Control> createState() => _ControlState();
}

class _ControlState extends State<_Control> {
  late final _focus = _nodes[widget.name] = FocusNode(debugLabel: widget.name);
  @override
  void dispose() {
    _focus.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Focus(
    focusNode: _focus,
    child: SizedBox(
      key: Key(widget.name),
      height: widget.height,
      width: double.infinity,
    ),
  );
}

Widget _control(String name, {required double height}) =>
    _Control(name, height);

Widget _at(double left, double top, String name, {required double height}) =>
    Positioned(
      left: left,
      top: top,
      width: 200,
      child: _control(name, height: height),
    );

void _expectWhole(
  WidgetTester tester,
  String name,
  ScrollController first, [
  ScrollController? second,
]) {
  final control = tester.getRect(find.byKey(Key(name)));
  for (final scroll in [first, ?second]) {
    final box =
        scroll.position.context.storageContext.findRenderObject()! as RenderBox;
    final view = box.localToGlobal(Offset.zero) & box.size;
    expect(control.top, greaterThanOrEqualTo(view.top - .01));
    expect(control.bottom, lessThanOrEqualTo(view.bottom + .01));
  }
}

Future<void> _pump(
  WidgetTester tester,
  Widget child, {
  DeviceProfile profile = tvProfile,
  bool large = false,
  bool motion = false,
}) async {
  tester.view
    ..physicalSize = const Size(800, 600)
    ..devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    MaterialApp(
      theme: LineupTheme.forName(
        LineupThemeName.emberSteel,
        formFactor: profile.formFactor,
        largeFocusIndicators: large,
      ),
      builder: (context, child) => MediaQuery(
        data: MediaQuery.of(context).copyWith(disableAnimations: !motion),
        child: DeviceProfileScope(
          profile: profile,
          child: LineupFocusScope(child: child!),
        ),
      ),
      home: Scaffold(
        body: Align(alignment: Alignment.topLeft, child: child),
      ),
    ),
  );
  await tester.pumpAndSettle();
}
