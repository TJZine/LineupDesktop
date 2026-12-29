import 'dart:async';
import 'dart:io';

import '../channels/channel.dart';
import '../persistence/app_store.dart';
import '../persistence/lineup_backup.dart';
import 'device_link.dart';
import 'device_pairings.dart';
import 'pair_devices.dart';

/// What a TV says when asked how it is.
enum TvState {
  ready,

  /// Nobody is signed in there, or its lineup isn't loaded.
  notReady,

  /// It uses another Plex profile or server.
  otherLineup,
}

class TvStatus {
  const TvStatus(this.pairing, this.state, {this.watching});

  /// The TV, at the address where it answered.
  final DevicePairing pairing;
  final TvState state;

  /// The channel on it right now.
  final String? watching;
}

enum ContinueStep {
  /// Someone has to answer on the TV, because it is already playing.
  askingTv,

  /// The TV is reading the Plex libraries, which can take a while.
  readingLibraries,
}

/// How it ended. The names travel between devices, so only add to them.
enum ContinueOutcome {
  playing,

  /// Playing, but the TV reads other programs from the library.
  playingOtherProgram,
  declined,
  busy,
  notReady,
  otherLineup,

  /// The computer's own question was answered with no.
  keptItsLineup,

  /// Nothing changed on the TV.
  couldNotReplace,

  /// The TV has the new lineup but could not read its libraries.
  couldNotLoad,
  couldNotPlay,
}

/// The computer's side of "Continue on...". Plain Dart, so any app that has a
/// lineup can send with it.
class LineupSender {
  LineupSender(this.pairings, {this.port = lineupPort});

  /// No news from the TV for this long means it has gone.
  static const quietLimit = Duration(seconds: 20);

  final DevicePairings pairings;
  final int port;
  DeviceLink? _current;

  /// Pairs with the TV at [address], or, without one, with the first TV on the
  /// home network that has its Add a computer page open.
  Future<DevicePairing> pair({
    required String name,
    required ConfirmCode confirm,
    String? address,
  }) async {
    var problem = LinkProblem.unreachable;
    for (final candidate in address == null ? await scan() : [address]) {
      try {
        final link = _current = await _open(candidate);
        final pairing = await pairDevices(
          link,
          isTv: false,
          name: name,
          pairings: pairings,
          confirm: confirm,
        );
        await pairings.save(pairing.at(candidate));
        return pairing.at(candidate);
      } on LinkException catch (error) {
        if (address != null ||
            error.problem == LinkProblem.declined ||
            error.problem == LinkProblem.lost) {
          rethrow;
        }
        // The most telling answer: a TV that is there but not pairing.
        if (error.problem != LinkProblem.unreachable) problem = error.problem;
      }
    }
    throw LinkException(problem);
  }

  /// Looks for a paired TV where it last was, then at every address in
  /// [scanned]. Pass one [scan] to several calls to look around only once.
  Future<TvStatus> look(
    DevicePairing pairing,
    LineupScope scope, {
    Future<List<String>> Function()? scanned,
  }) async {
    LinkException? refusal;
    Future<TvStatus?> tryAt(String address) async {
      try {
        final link = await _open(address, pairing);
        try {
          await link.send({
            'type': 'status',
            'profileKey': scope.profileKey,
            'serverId': scope.serverId,
          });
          final answer = await link.receive(DeviceLink.handshakeTimeout);
          final found = pairing.at(address);
          if (address != pairing.address) await pairings.save(found);
          return TvStatus(
            found,
            TvState.values.asNameMap()[answer['state']] ?? TvState.notReady,
            watching: switch (answer['watching']) {
              final String channel => shortText(channel),
              _ => null,
            },
          );
        } finally {
          link.close();
        }
      } on LinkException catch (error) {
        // Elsewhere, not knowing this computer just means it's another TV.
        final silent = address == pairing.address
            ? const {LinkProblem.unreachable}
            : const {LinkProblem.unreachable, LinkProblem.notPaired};
        if (!silent.contains(error.problem)) refusal = error;
        return null;
      }
    }

    if (pairing.address case final last?) {
      if (await tryAt(last) case final status?) return status;
    }
    for (final address in await (scanned ?? scan)()) {
      if (address == pairing.address) continue;
      if (await tryAt(address) case final status?) return status;
    }
    throw refusal ?? const LinkException(LinkProblem.unreachable);
  }

  /// Opens [channel] on a TV that [look] found, sending the lineup in [backup] only if the TV's
  /// channel differs. This computer should keep playing until the outcome says
  /// that the TV is.
  ///
  /// [programId] and [programStart] say what is on here at [at], so the TV can
  /// tell whether its library list is out of date.
  Future<ContinueOutcome> continueOn(
    DevicePairing pairing, {
    required LineupBackup backup,
    required Channel channel,
    required String programId,
    required DateTime programStart,
    required DateTime at,
    required Future<bool> Function() replaceItsChanges,
    void Function(ContinueStep step)? onStep,
  }) async {
    final link = _current = await _open(pairing.address ?? '', pairing);
    try {
      await link.send({
        'type': 'continue',
        'profileKey': backup.scope.profileKey,
        'serverId': backup.scope.serverId,
        'channelId': channel.id,
        'channel': '${channel.number}, ${channel.name}',
        'schedule': scheduleFingerprint(channel),
        'programId': programId,
        'programStart': programStart.toUtc().toIso8601String(),
        'at': at.toUtc().toIso8601String(),
      });
      while (true) {
        final message = await link.receive(quietLimit);
        switch (message['step']) {
          case 'working':
            break;
          case 'asking':
            onStep?.call(ContinueStep.askingTv);
          case 'reading':
            onStep?.call(ContinueStep.readingLibraries);
          case 'lineup':
            if (message['ownChanges'] == true && !await replaceItsChanges()) {
              return ContinueOutcome.keptItsLineup;
            }
            await link.sendBytes(encodeLineupBackup(backup));
          case 'done':
            return ContinueOutcome.values.asNameMap()[message['outcome']] ??
                ContinueOutcome.couldNotPlay;
          default:
            throw const LinkException(LinkProblem.lost);
        }
      }
    } finally {
      link.close();
    }
  }

  /// Ends the pairing or hand-off that is going on.
  void cancel() => _current?.close();

  Future<DeviceLink> _open(String address, [DevicePairing? pairing]) {
    final (host, port) = _split(address);
    return DeviceLink.open(host, port: port, pairing: pairing);
  }

  (String, int) _split(String address) {
    final colon = address.lastIndexOf(':');
    final typed = colon < 0 ? null : int.tryParse(address.substring(colon + 1));
    return typed == null
        ? (address.trim(), port)
        : (address.substring(0, colon).trim(), typed);
  }

  /// Addresses on this device's home networks where a Lineup may be open.
  ///
  /// Trying each one needs no special permission, unlike announcing on the
  /// network, which Apple only allows on request. It assumes the usual home
  /// network of 254 addresses, because Dart doesn't report the real size.
  Future<List<String>> scan() async {
    final hosts = <String>{};
    for (final interface in await NetworkInterface.list(
      type: InternetAddressType.IPv4,
    )) {
      for (final own in interface.addresses.where(_isPrivate)) {
        final prefix = own.address.substring(0, own.address.lastIndexOf('.'));
        for (var last = 1; last < 255; last++) {
          if ('$prefix.$last' != own.address) hosts.add('$prefix.$last');
        }
      }
    }
    final found = <String>[];
    final waiting = hosts.iterator;
    Future<void> next() async {
      while (waiting.moveNext()) {
        final host = waiting.current;
        try {
          (await Socket.connect(
            host,
            port,
            timeout: const Duration(milliseconds: 700),
          )).destroy();
          found.add(host);
        } on SocketException {
          // Nothing there, which is the usual answer.
        }
      }
    }

    await Future.wait(List.generate(64, (_) => next()));
    return found;
  }

  static bool _isPrivate(InternetAddress address) {
    final [first, second, ...] = address.rawAddress;
    return first == 10 ||
        (first == 172 && second >= 16 && second < 32) ||
        (first == 192 && second == 168);
  }
}
