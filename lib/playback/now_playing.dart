import 'dart:async';

import 'package:flutter/services.dart';

import '../ui/program_text.dart';
import 'player_coordinator.dart';

/// Keeps the iOS lock screen, Control Center and headphone buttons on the
/// channel that is playing.
class NowPlaying {
  NowPlaying(this._player) {
    _channel.setMethodCallHandler(_press);
    _player.addListener(_show);
  }

  static const _channel = MethodChannel('lineup/now_playing');
  final PlayerCoordinator _player;
  ({String title, String channel, bool playing})? _shown;

  void _show() {
    final channel = _player.currentChannel;
    final program = _player.currentProgram;
    final next =
        channel == null || program == null || !_player.hasPlaybackIntent
        ? null
        : (
            title: programTitle(program.scheduled.item),
            channel: '${channel.number} ${channel.name}',
            playing: !_player.handheldPaused,
          );
    if (next == _shown) return;
    _shown = next;
    unawaited(
      _channel.invokeMethod<void>(
        'show',
        next == null
            ? null
            : {
                'title': next.title,
                'channel': next.channel,
                'playing': next.playing,
              },
      ),
    );
  }

  Future<void> _press(MethodCall call) => switch (call.method) {
    'play' => _player.play(),
    'pause' => _player.pause(),
    'toggle' => _player.togglePlayback(),
    'nextChannel' => _player.nextChannel(),
    'previousChannel' => _player.previousChannel(),
    _ => Future.value(),
  };

  void dispose() {
    _player.removeListener(_show);
    _channel.setMethodCallHandler(null);
    if (_shown != null) unawaited(_channel.invokeMethod<void>('show'));
  }
}
