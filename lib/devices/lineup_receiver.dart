import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';

import '../app/lineup_controller.dart';
import '../channels/channel.dart';
import '../channels/scheduler.dart';
import '../persistence/lineup_backup.dart';
import '../playback/native_player.dart' show PlayerState;
import '../playback/player_coordinator.dart';
import 'device_link.dart';
import 'device_pairings.dart';
import 'lineup_sender.dart' show ContinueOutcome, TvState;
import 'pair_devices.dart';

/// A question from a computer that the TV shows until it is answered.
class ReceiverPrompt {
  ReceiverPrompt._({required this.computer, this.code, this.channel});

  final String computer;

  /// The code to compare, while pairing.
  final String? code;

  /// The channel to switch to, when the TV is already in use.
  final String? channel;
  final _answer = Completer<bool>();

  void answer(bool yes) {
    if (!_answer.isCompleted) _answer.complete(yes);
  }
}

/// The TV's side of "Continue on...".
///
/// It listens only while Lineup is open and there is someone to listen for: a
/// paired computer, or the Add a computer page.
class LineupReceiver extends ChangeNotifier {
  LineupReceiver({
    required this.lineup,
    required this.player,
    required this.pairings,
    required this.name,
    required this.watch,
    this.isEditing,
    this.port = lineupPort,
    this.answerLimit = const Duration(seconds: 30),
  });

  /// Enough for one household, and a cap on what a stranger can tie up.
  static const _maxLinks = 4;
  static const _pictureLimit = Duration(seconds: 30);
  static const _lineupLimit = Duration(minutes: 2);
  static const _newsInterval = Duration(seconds: 5);

  final LineupController lineup;
  final PlayerCoordinator player;
  final DevicePairings pairings;

  /// What this TV is called on a computer.
  final Future<String> Function() name;

  /// Tunes a channel and brings the Player to the front.
  final Future<void> Function(String channelId) watch;

  /// Whether someone is changing channels here, who should be asked first.
  final bool Function()? isEditing;
  final int port;
  final Duration answerLimit;

  ServerSocket? _server;
  Future<void> _serverChanges = Future.value();
  var _links = 0;
  bool _open = false;
  bool _pairingOpen = false;
  bool _pairing = false;
  bool _continuing = false;
  bool _disposed = false;

  ReceiverPrompt? _prompt;
  ReceiverPrompt? get prompt => _prompt;

  String? _replacedBy;

  /// The computer whose lineup just replaced this TV's, until dismissed.
  String? get replacedBy => _replacedBy;

  bool _unavailable = false;

  /// Something else on this device holds the port.
  bool get unavailable => _unavailable;

  @visibleForTesting
  int? get boundPort => _server?.port;

  /// Lineup came to the front, or left it.
  Future<void> setOpen(bool value) {
    _open = value;
    if (!value) _prompt?.answer(false);
    return _updateServer();
  }

  /// The Add a computer page opened or closed. Only that page allows pairing.
  Future<void> setPairingOpen(bool value) {
    _pairingOpen = value;
    if (!value && _prompt?.code != null) _prompt!.answer(false);
    return _updateServer();
  }

  Future<void> forget(DevicePairing pairing) async {
    await pairings.forget(pairing);
    await _updateServer();
  }

  void dismissReplaced() {
    _replacedBy = null;
    _changed();
  }

  /// Goes back to the lineup that was replaced last. Returns false when there
  /// is none, it couldn't be put back, or its libraries can't be read.
  Future<bool> undo() async {
    dismissReplaced();
    try {
      final current = lineup.lineupBackup();
      final previous = await lineup.previousLineup();
      if (current == null || previous == null) return false;
      return await player.replaceLineup(
        previous,
        expected: lineupFingerprint(current.lineup),
      );
    } catch (_) {
      return false;
    }
  }

  Future<void> _updateServer() => _serverChanges = _serverChanges.then((
    _,
  ) async {
    try {
      final wanted =
          !_disposed &&
          _open &&
          (_pairingOpen || (await pairings.all()).isNotEmpty);
      if (wanted == (_server != null)) return;
      if (!wanted) {
        await _server?.close();
        _server = null;
        return;
      }
      _server = await ServerSocket.bind(InternetAddress.anyIPv4, port)
        ..listen((socket) => unawaited(_serve(socket)), onError: (_) {});
      _unavailable = false;
    } catch (_) {
      // Either storage or the port failed. Add a computer says so, and tries
      // again whenever it is opened.
      _unavailable = true;
    }
    _changed();
  });

  Future<void> _serve(Socket socket) async {
    if (_links >= _maxLinks) return socket.destroy();
    _links++;
    var pairing = false;
    DeviceLink? link;
    try {
      link = await DeviceLink.accept(
        socket,
        admit: (id) async {
          if (id == null) {
            if (!_pairingOpen) {
              throw const LinkException(LinkProblem.notPairing);
            }
            if (_pairing) throw const LinkException(LinkProblem.busy);
            pairing = _pairing = true;
            return null;
          }
          for (final known in await pairings.all()) {
            if (listEquals(known.id, id)) return known;
          }
          throw const LinkException(LinkProblem.notPaired);
        },
      );
      final computer = link.pairing;
      if (computer == null) {
        await _pair(link);
      } else {
        await _answer(link, computer);
      }
    } catch (_) {
      // The computer hears about it, or has already gone.
    } finally {
      link?.close();
      if (pairing) _pairing = false;
      _links--;
    }
  }

  Future<void> _pair(DeviceLink link) async {
    ReceiverPrompt? asked;
    try {
      await pairDevices(
        link,
        isTv: true,
        name: await name(),
        pairings: pairings,
        confirm: (code, computer) {
          asked = _show(ReceiverPrompt._(computer: computer, code: code));
          return asked!._answer.future;
        },
      );
    } finally {
      _dismiss(asked);
    }
  }

  Future<void> _answer(DeviceLink link, DevicePairing computer) async {
    final request = await link.receive(DeviceLink.handshakeTimeout);
    switch (request['type']) {
      case 'status':
        final state = _stateFor(request);
        await link.send({
          'state': state.name,
          'watching': ?state == TvState.ready
              ? lineup.channels
                    .where((channel) => channel.id == player.watchingChannelId)
                    .firstOrNull
                    ?.name
              : null,
        });
      case 'continue':
        var outcome = ContinueOutcome.busy;
        if (!_continuing) {
          _continuing = true;
          try {
            outcome = await _continue(link, computer, request);
          } finally {
            _continuing = false;
          }
        }
        await link.send({'step': 'done', 'outcome': outcome.name});
    }
  }

  TvState _stateFor(Map<String, Object?> request) {
    final scope = lineup.lineupBackup()?.scope;
    if (scope == null || player.authorizationTransitionPending) {
      return TvState.notReady;
    }
    if (request['profileKey'] != scope.profileKey ||
        request['serverId'] != scope.serverId) {
      return TvState.otherLineup;
    }
    return lineup.stage == SetupStage.ready && !lineup.busy
        ? TvState.ready
        : TvState.notReady;
  }

  Future<ContinueOutcome> _continue(
    DeviceLink link,
    DevicePairing computer,
    Map<String, Object?> request,
  ) async {
    final wanted = _ContinueRequest.parse(request);
    if (wanted == null) return ContinueOutcome.couldNotPlay;
    var replaced = false;
    // A computer that hears nothing gives up, so tell it that work goes on.
    final gone = Completer<bool>();
    final news = Timer.periodic(_newsInterval, (_) {
      unawaited(
        link.send({'step': 'working'}).catchError((_) {
          if (!gone.isCompleted) gone.complete(false);
        }),
      );
    });
    try {
      Channel? match() => lineup.channels
          .where(
            (channel) =>
                channel.id == wanted.channelId &&
                scheduleFingerprint(channel) == wanted.schedule,
          )
          .firstOrNull;

      ContinueOutcome? unready() => switch (_stateFor(request)) {
        TvState.ready => null,
        TvState.notReady => ContinueOutcome.notReady,
        TvState.otherLineup => ContinueOutcome.otherLineup,
      };

      if (unready() case final outcome?) return outcome;
      if (match() != null && player.watchingChannelId == wanted.channelId) {
        return ContinueOutcome.playing;
      }
      if (player.hasPlaybackIntent || (isEditing?.call() ?? false)) {
        await link.send({'step': 'asking'});
        final asked = _show(
          ReceiverPrompt._(computer: computer.name, channel: wanted.channel),
        );
        final yes = await Future.any([
          asked._answer.future.timeout(answerLimit, onTimeout: () => false),
          gone.future,
        ]);
        _dismiss(asked);
        if (!yes) return ContinueOutcome.declined;
        if (unready() case final outcome?) return outcome;
      }
      var fresh = false;
      if (match() == null) {
        final outcome = await _receiveLineup(link, computer);
        replaced = outcome != ContinueOutcome.couldNotReplace;
        if (outcome != null) return outcome;
        fresh = true;
      }
      var channel = match();
      if (channel == null) return ContinueOutcome.couldNotLoad;
      var same = await wanted.isOn(lineup, channel);
      if (!same && !fresh) {
        // The usual reason is a library list from before something was added.
        await link.send({'step': 'reading'});
        if (!await player.reloadLineup()) return ContinueOutcome.couldNotLoad;
        channel = match();
        if (channel == null) return ContinueOutcome.couldNotLoad;
        same = await wanted.isOn(lineup, channel);
      }
      // The computer has gone and is still playing, or this TV was left.
      if (gone.isCompleted || !_open) return ContinueOutcome.declined;
      unawaited(watch(channel.id));
      if (!await _playing(channel.id)) return ContinueOutcome.couldNotPlay;
      return same
          ? ContinueOutcome.playing
          : ContinueOutcome.playingOtherProgram;
    } finally {
      news.cancel();
      // Last, so the message sits over the picture and not under it.
      if (replaced) {
        _replacedBy = computer.name;
        _changed();
      }
    }
  }

  /// Returns why it didn't work, or null when the new lineup is ready.
  Future<ContinueOutcome?> _receiveLineup(
    DeviceLink link,
    DevicePairing computer,
  ) async {
    final before = lineupFingerprint(lineup.lineupBackup()!.lineup);
    await link.send({
      'step': 'lineup',
      'ownChanges':
          lineup.channels.isNotEmpty &&
          before != await pairings.receivedLineup(),
    });
    final bytes = await link.receiveBytes(maxLineupBackupBytes, _lineupLimit);
    await link.send({'step': 'reading'});
    final bool loaded;
    try {
      loaded = await player.replaceLineup(
        decodeLineupBackup(bytes),
        expected: before,
      );
    } catch (_) {
      // Not readable, not for this profile, changed meanwhile, or no copy could
      // be kept. In every case the TV still has its own lineup.
      return ContinueOutcome.couldNotReplace;
    }
    if (lineup.lineupBackup() case final now?) {
      try {
        await pairings.saveReceivedLineup(lineupFingerprint(now.lineup));
      } catch (_) {
        // The computer will ask before replacing it, though nothing changed.
      }
    }
    return loaded ? null : ContinueOutcome.couldNotLoad;
  }

  Future<bool> _playing(String channelId) async {
    final result = Completer<bool>();
    void check() {
      if (result.isCompleted) return;
      if (player.watchingChannelId == channelId &&
          player.status.state == PlayerState.playing) {
        result.complete(true);
      } else if (player.error != null || _disposed) {
        result.complete(false);
      }
    }

    player.addListener(check);
    try {
      check();
      return await result.future.timeout(_pictureLimit, onTimeout: () => false);
    } finally {
      player.removeListener(check);
    }
  }

  ReceiverPrompt _show(ReceiverPrompt prompt) {
    _prompt?.answer(false);
    _prompt = prompt;
    _changed();
    return prompt;
  }

  void _dismiss(ReceiverPrompt? prompt) {
    if (prompt == null || !identical(_prompt, prompt)) return;
    _prompt = null;
    _changed();
  }

  void _changed() {
    if (!_disposed) notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    _prompt?.answer(false);
    unawaited(_updateServer());
    super.dispose();
  }
}

class _ContinueRequest {
  const _ContinueRequest({
    required this.channelId,
    required this.channel,
    required this.schedule,
    required this.programId,
    required this.programStart,
    required this.at,
  });

  static _ContinueRequest? parse(Map<String, Object?> json) => switch (json) {
    {
      'channelId': final String channelId,
      'channel': final String channel,
      'schedule': final String schedule,
      'programId': final String programId,
      'programStart': final String programStart,
      'at': final String at,
    } =>
      switch ((DateTime.tryParse(programStart), DateTime.tryParse(at))) {
        (final start?, final at?) => _ContinueRequest(
          channelId: channelId,
          channel: shortText(channel),
          schedule: schedule,
          programId: programId,
          programStart: start,
          at: at,
        ),
        _ => null,
      },
    _ => null,
  };

  final String channelId;
  final String channel;
  final String schedule;
  final String programId;
  final DateTime programStart;
  final DateTime at;

  /// Whether this TV has the same program on [channel] at the same moment.
  Future<bool> isOn(LineupController lineup, Channel channel) async {
    try {
      final schedule = await lineup.loadScheduleFor(channel);
      final program = programAt(at, channel.anchor, schedule);
      return program.item.id == programId &&
          program.start.isAtSameMomentAs(programStart);
    } on ScheduleBuildException {
      return false;
    }
  }
}
