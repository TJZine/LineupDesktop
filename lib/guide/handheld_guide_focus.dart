part of 'guide_view.dart';

/// A cell owns focus only while its Flutter control exists. Navigation reads
/// the mounted controls, never the desktop selection or a saved grid cursor.
class _GuideCellFocus extends FocusNode {
  _GuideCellFocus(this.owner);

  final _HandheldGuideActionState owner;
  _HandheldGuideAction get action => owner.widget;
}

extension _PortraitGuideKeys on _GuideViewState {
  FocusNode get _grid => widget.focusNode ?? _guideFocus;

  KeyEventResult _portraitKey(KeyEvent event, bool modified) {
    final key = event.logicalKey;
    final current = FocusManager.instance.primaryFocus;
    final cell = current is _GuideCellFocus ? current : null;
    final geometry = _timeViewport.currentState?._geometry;
    final rows = _scroll;
    if (geometry == null || rows == null || !rows.hasClients) {
      return KeyEventResult.ignored;
    }
    if (key == LogicalKeyboardKey.home ||
        key == LogicalKeyboardKey.mediaPlay ||
        (key == LogicalKeyboardKey.keyP &&
            !modified &&
            !HardwareKeyboard.instance.isShiftPressed)) {
      _returnToNow();
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.pageDown ||
        key == LogicalKeyboardKey.pageUp) {
      final step = key == LogicalKeyboardKey.pageDown ? 1 : -1;
      rows.jumpTo(rows.offset + step * rows.position.viewportDimension);
      return KeyEventResult.handled;
    }
    if (cell == null && !_grid.hasPrimaryFocus) return KeyEventResult.ignored;
    final channels = widget.controller.channels;
    final height = _effectiveRowHeight!;
    final first = (rows.offset / height).floor();
    final index = cell == null
        ? first
        : widget.controller.visibleChannelIndex(cell.action.channel!.id) ?? -1;
    if (cell != null && (_allVisibleFailed || !_visibleCell(cell, geometry))) {
      (_allVisibleFailed ? _retryFocus : _grid).requestFocus();
      return KeyEventResult.handled;
    }

    if (key == LogicalKeyboardKey.enter ||
        key == LogicalKeyboardKey.numpadEnter ||
        key == LogicalKeyboardKey.select ||
        key == LogicalKeyboardKey.space) {
      if (event is KeyDownEvent) cell?.action.onTap();
      return KeyEventResult.handled;
    }
    final dx = key == LogicalKeyboardKey.arrowRight
        ? 1
        : key == LogicalKeyboardKey.arrowLeft
        ? -1
        : 0;
    final dy = key == LogicalKeyboardKey.arrowDown
        ? 1
        : key == LogicalKeyboardKey.arrowUp
        ? -1
        : 0;
    if (dx == 0 && dy == 0) return KeyEventResult.ignored;
    if (channels.isEmpty || _allVisibleFailed) {
      if (_allVisibleFailed) _retryFocus.requestFocus();
      if (_canClearSearchFromResults) _clearResultsSearchFocus.requestFocus();
      return KeyEventResult.handled;
    }
    final row = cell == null ? first : index + dy;
    if (row < 0 || row >= channels.length) return KeyEventResult.handled;
    final channel = channels[row];
    final source = cell?.action.program;
    if (cell == null || (source == null && dx > 0)) {
      _focusRow(channel.id, geometry, 0);
    } else if (dy != 0) {
      final top = row * height;
      final bottom = top + height;
      final viewport = rows.position.viewportDimension;
      if (top < rows.offset || bottom > rows.offset + viewport) {
        final offset = top < rows.offset
            ? top
            // Never past the row itself where less than one fits.
            : math.min(top, ((bottom - viewport) / height).ceil() * height);
        rows.jumpTo(offset);
      }
      // Use the midpoint of the visible part, including folded live time.
      final x = source == null
          ? null
          : (math.max(0.0, geometry.x(source.scheduled.start)) +
                    math.min(
                      geometry.width,
                      geometry.x(source.scheduled.end),
                    )) /
                2;
      _focusRow(channel.id, geometry, x);
    } else if (source != null) {
      _adjacentProgram(geometry, source, dx);
    }
    return KeyEventResult.handled;
  }

  bool _visibleCell(_GuideCellFocus node, _HandheldTimelineGeometry geometry) {
    final action = node.action;
    final index =
        widget.controller.visibleChannelIndex(action.channel!.id) ?? -1;
    final height = _effectiveRowHeight!;
    final rows = _scroll!.position;
    if (index < 0) return false;
    // During a text resize the row height is new but pixels still refer to
    // the previous layout. Recheck after restoring the logical row offset.
    if (!_rowHeightAdjustmentScheduled &&
        ((index + 1) * height - 4 <= rows.pixels ||
            index * height + 4 >= rows.pixels + rows.viewportDimension)) {
      return false;
    }
    final slot = action.program?.scheduled;
    return slot == null ||
        (widget.controller.row(action.channel!.id).state ==
                GuideLoadState.ready &&
            slot.end.isAfter(geometry.first) &&
            slot.start.isBefore(geometry.through));
  }

  void _checkPortraitFocus() {
    final cell = FocusManager.instance.primaryFocus;
    final geometry = _timeViewport.currentState?._geometry;
    if (cell is! _GuideCellFocus ||
        !_grid.hasFocus ||
        geometry == null ||
        _scroll?.hasClients != true ||
        ModalRoute.isCurrentOf(context) == false) {
      return;
    }
    // The viewport still owns its old children here. Move focus before
    // detachment can restore a previously visited tile from focus history.
    if (_allVisibleFailed) {
      _retryFocus.requestFocus();
    } else if (!_visibleCell(cell, geometry)) {
      _grid.requestFocus();
    }
  }

  void _focusRow(
    String channelId,
    _HandheldTimelineGeometry geometry,
    double? x,
  ) {
    _GuideCellFocus? best;
    _GuideCellFocus? tile;
    var distance = double.infinity;
    for (final node in _grid.descendants.whereType<_GuideCellFocus>()) {
      if (node.action.channel!.id != channelId) continue;
      final slot = node.action.program?.scheduled;
      if (slot == null) {
        tile = node;
      } else if (x != null) {
        final left = geometry.x(slot.start);
        final right = geometry.x(slot.end);
        if (right <= 0 || left >= geometry.width) continue;
        final gap = math.max(0.0, math.max(left - x, x - right));
        if (gap < distance) {
          best = node;
          distance = gap;
        }
      }
    }
    (best ?? tile ?? _grid).requestFocus();
  }

  void _adjacentProgram(
    _HandheldTimelineGeometry geometry,
    GuideProgram program,
    int step,
  ) {
    final horizontal = _handheldHorizontal.position;
    final now = geometry.now;
    final start = program.scheduled.start;
    if (step < 0 && !start.isAfter(now)) {
      _focusRow(program.channelId, geometry, null);
      return;
    }
    final instant = step < 0
        ? start.subtract(const Duration(microseconds: 1))
        : program.scheduled.end;
    if (!instant.isBefore(now.add(GuideController.portraitHorizon))) return;
    final programs = widget.controller.portraitPrograms(
      program.channelId,
      instant.add(const Duration(microseconds: 1)),
      from: instant,
      now: now,
    );
    final index = _firstProgramAfter(programs, instant);
    if (index == programs.length) return;
    final next = programs[index];
    final left = geometry.x(next.scheduled.start);
    final right = geometry.x(next.scheduled.end);
    final shift = step < 0
        ? math.min(0.0, math.max(left, right - geometry.width))
        : math.max(0.0, math.min(left, right - geometry.width));
    if (shift != 0) {
      horizontal.jumpTo(
        (horizontal.pixels + shift).clamp(
          horizontal.minScrollExtent,
          horizontal.maxScrollExtent,
        ),
      );
    }
    // The adjacent airing can be outside the set built this frame.
    final generation = widget.controller.scheduleGeneration;
    void focus() {
      // The old control can have unmounted earlier in this frame. Focus
      // then has no primary node until Flutter applies the pending request.
      if (!mounted ||
          generation != widget.controller.scheduleGeneration ||
          ModalRoute.isCurrentOf(context) == false ||
          (!_grid.hasFocus && FocusManager.instance.primaryFocus != null)) {
        return;
      }
      for (final node in _grid.descendants.whereType<_GuideCellFocus>()) {
        if (node.action.program?.id == next.id) {
          node.requestFocus();
          return;
        }
      }
    }

    if (shift == 0) {
      focus();
    } else {
      WidgetsBinding.instance.addPostFrameCallback((_) => focus());
    }
  }
}
