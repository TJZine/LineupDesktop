import 'dart:async';
import 'dart:io';

import 'package:material_ui/material_ui.dart';

import '../devices/device_link.dart';
import '../devices/device_pairings.dart';
import '../devices/lineup_sender.dart';
import '../persistence/app_store.dart';
import '../ui/app_ui.dart';
import 'continue_on_tv.dart' show PairingCodeDialog;

/// Sends the channel to a TV. Returns once the TV is playing or it failed.
typedef ContinueOnTv = Future<ContinueOutcome> Function(
  DevicePairing tv, {
  required Future<bool> Function() replaceItsChanges,
  required void Function(ContinueStep step) onStep,
});

/// The computer's half of "Continue on...": pick a TV, or add one. Pops with
/// true once the channel plays there.
class ContinueOnDialog extends StatefulWidget {
  const ContinueOnDialog({
    required this.channel,
    required this.scope,
    required this.sender,
    required this.send,
    super.key,
  });

  final String channel;
  final LineupScope scope;
  final LineupSender sender;
  final ContinueOnTv send;

  @override
  State<ContinueOnDialog> createState() => _ContinueOnDialogState();
}

class _ContinueOnDialogState extends State<ContinueOnDialog> {
  final _address = TextEditingController();
  List<DevicePairing>? _tvs;

  /// What each TV said, by its installation. Absent while still looking.
  final _found = <String, Object>{};
  int _look = 0;
  bool _adding = false;

  /// What is going on, in words. Null when there is something to choose.
  String? _working;
  String? _problem;

  @override
  void initState() {
    super.initState();
    unawaited(_lookForTvs());
  }

  @override
  void dispose() {
    _look++;
    widget.sender.cancel();
    _address.dispose();
    super.dispose();
  }

  Future<void> _lookForTvs() async {
    final look = ++_look;
    List<DevicePairing> tvs;
    try {
      tvs = await widget.sender.pairings.all();
    } catch (_) {
      tvs = const [];
      _problem = 'This computer’s list of TVs couldn’t be read.';
    }
    if (!mounted || look != _look) return;
    setState(() {
      _tvs = tvs;
      _found.clear();
      _adding = tvs.isEmpty;
    });
    Future<List<String>>? scanned;
    await Future.wait([
      for (final tv in tvs)
        () async {
          Object found;
          try {
            found = await widget.sender.look(
              tv,
              widget.scope,
              scanned: () => scanned ??= widget.sender.scan(),
            );
          } on LinkException catch (error) {
            found = error;
          }
          if (mounted && look == _look) {
            setState(() => _found[tv.device] = found);
          }
        }(),
    ]);
  }

  Future<void> _add() async {
    setState(() {
      _problem = null;
      _working = 'Looking for the TV…';
    });
    final typed = _address.text.trim();
    try {
      await widget.sender.pair(
        name: _computerName(),
        address: typed.isEmpty ? null : typed,
        confirm: (code, tv) async {
          if (!mounted) return false;
          final route = DialogRoute<bool>(
            context: context,
            builder: (_) => PairingCodeDialog(code: code, other: tv),
          );
          _codeRoute = route;
          final yes = await Navigator.of(context).push(route) ?? false;
          _codeRoute = null;
          if (mounted) setState(() => _working = 'Now answer on the TV…');
          return yes;
        },
      );
      if (!mounted) return;
      _address.clear();
      setState(() => _working = null);
      await _lookForTvs();
    } catch (error) {
      if (!mounted) return;
      if (_codeRoute case final route? when route.isActive) {
        Navigator.of(context).removeRoute(route);
      }
      setState(() {
        _working = null;
        _problem = switch (error) {
          LinkException(:final problem) => switch (problem) {
            LinkProblem.unreachable =>
              typed.isEmpty
                  ? 'No TV was found. Check that both are on the same Wi-Fi, or '
                        'type the address that the TV shows.'
                  : 'Nothing answered at that address. Check it against the TV.',
            LinkProblem.notPairing || LinkProblem.notPaired =>
              'A TV was found, but its Add a computer page isn’t open.',
            LinkProblem.busy => 'The TV is adding another computer right now.',
            LinkProblem.otherVersion => _otherVersion,
            LinkProblem.lost => 'The connection to the TV was lost. Try again.',
            LinkProblem.declined =>
              'The TV wasn’t added, because the number wasn’t confirmed on both '
                  'screens.',
          },
          _ => 'This computer couldn’t save the TV. Try again.',
        };
      });
    }
  }

  Route<bool>? _codeRoute;

  Future<void> _continue(DevicePairing tv) async {
    setState(() {
      _problem = null;
      _working = 'Connecting to ${tv.name}…';
    });
    String? problem;
    try {
      final outcome = await widget.send(
        tv,
        replaceItsChanges: () => _askToReplace(tv.name),
        onStep: (step) {
          if (!mounted) return;
          setState(
            () => _working = switch (step) {
              ContinueStep.askingTv => 'Answer on ${tv.name}…',
              ContinueStep.readingLibraries =>
                '${tv.name} is reading your Plex libraries. This can take a '
                    'minute or two.',
            },
          );
        },
      );
      if (!mounted) return;
      if (outcome == ContinueOutcome.playing) {
        Navigator.pop(context, true);
        return;
      }
      problem = switch (outcome) {
        ContinueOutcome.playing => null,
        ContinueOutcome.playingOtherProgram =>
          '${tv.name} is on ${widget.channel}, but its schedule differs because '
              'the two read different programs from Plex. Rescan your libraries '
              'on this computer.',
        ContinueOutcome.declined => '${tv.name} kept playing.',
        ContinueOutcome.busy =>
          '${tv.name} is busy with another computer. Try again in a moment.',
        ContinueOutcome.notReady => 'Finish setting up Lineup on ${tv.name}.',
        ContinueOutcome.otherLineup => _otherLineup,
        ContinueOutcome.keptItsLineup => null,
        ContinueOutcome.couldNotReplace =>
          '${tv.name} couldn’t take your lineup, so nothing was changed '
              'there. Try again, or update Lineup on both.',
        ContinueOutcome.couldNotLoad =>
          '${tv.name} has your lineup but couldn’t read the Plex libraries. '
              'Check Lineup on the TV.',
        ContinueOutcome.couldNotPlay =>
          '${tv.name} couldn’t play ${widget.channel}.',
      };
    } on LinkException catch (error) {
      problem = _linkProblem(error, tv.name);
    }
    if (!mounted) return;
    setState(() {
      _working = null;
      _problem = problem;
    });
    unawaited(_lookForTvs());
  }

  static const _otherLineup =
      'It uses another Plex profile or server. Choose the same one on both.';
  static const _otherVersion =
      'The TV has another version of Lineup. Update both and try again.';

  String _linkProblem(LinkException error, String tv) =>
      switch (error.problem) {
        LinkProblem.unreachable ||
        LinkProblem.notPairing => 'Lineup isn’t open there.',
        LinkProblem.notPaired =>
          'It doesn’t know this computer any more. Add it again.',
        LinkProblem.otherVersion => _otherVersion,
        LinkProblem.busy => 'It’s busy with another computer.',
        LinkProblem.lost || LinkProblem.declined =>
          'The connection to $tv was lost. You’re still watching here.',
      };

  Future<bool> _askToReplace(String tv) async {
    if (!mounted) return false;
    return await showDialog<bool>(
          context: context,
          builder: (context) => AlertDialog(
            key: const Key('continue-replace'),
            title: Text('Replace the lineup on $tv?'),
            content: const Text(
              'It has channels or changes that aren’t in your lineup here. The '
              'TV saves a copy first, and you can undo this there.',
            ),
            actions: [
              TextButton(
                autofocus: true,
                onPressed: () => Navigator.pop(context, false),
                child: const Text('Keep it'),
              ),
              FilledButton(
                onPressed: () => Navigator.pop(context, true),
                child: const Text('Replace'),
              ),
            ],
          ),
        ) ??
        false;
  }

  Future<void> _forget(DevicePairing tv) async {
    await widget.sender.pairings.forget(tv);
    await _lookForTvs();
  }

  Widget _tvRow(DevicePairing tv) {
    final found = _found[tv.device];
    final (String status, DevicePairing? ready) = switch (found) {
      TvStatus(state: TvState.ready, :final watching, :final pairing) => (
        watching == null ? 'Ready' : 'Playing $watching',
        pairing,
      ),
      TvStatus(state: TvState.notReady) => (
        'Finish setting up Lineup there.',
        null,
      ),
      TvStatus(state: TvState.otherLineup) => (_otherLineup, null),
      final LinkException error => (_linkProblem(error, tv.name), null),
      _ => ('Looking…', null),
    };
    return Row(
      children: [
        Expanded(
          child: LineupNavigationRow(
            key: ValueKey('continue-tv-${tv.device}'),
            selected: false,
            autofocus: ready != null && _tvs!.first.device == tv.device,
            onPressed: ready == null ? null : () => unawaited(_continue(ready)),
            child: Row(
              children: [
                const Icon(Icons.tv, size: 24),
                const SizedBox(width: 16),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(tv.name),
                      Text(
                        status,
                        style: Theme.of(context).textTheme.bodyMedium,
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
        TextButton(
          onPressed: () => unawaited(_forget(tv)),
          child: const Text('Forget'),
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final tvs = _tvs;
    final working = _working;
    return AlertDialog(
      key: const Key('continue-on'),
      scrollable: true,
      title: Text(_adding ? 'Add a TV' : 'Continue ${widget.channel} on'),
      content: SizedBox(
        width: 520,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (_problem case final problem?) ...[
              LineupNotice(message: problem),
              const SizedBox(height: 16),
            ],
            if (tvs == null || working != null) ...[
              Semantics(
                liveRegion: true,
                child: Text(working ?? 'Looking for your TVs…'),
              ),
              const SizedBox(height: 16),
              const LinearProgressIndicator(),
            ] else if (_adding) ...[
              const Text(
                'On the TV, open Lineup, then Settings, Account and Add a '
                'computer. Leave that page open.',
              ),
              const SizedBox(height: 20),
              TextField(
                key: const Key('continue-address'),
                controller: _address,
                decoration: const InputDecoration(
                  labelText: 'TV address (only if it isn’t found)',
                ),
                onSubmitted: (_) => unawaited(_add()),
              ),
            ] else
              for (final tv in tvs) _tvRow(tv),
          ],
        ),
      ),
      actions: [
        if (tvs != null && working == null)
          if (_adding) ...[
            if (tvs.isNotEmpty)
              TextButton(
                onPressed: () => setState(() {
                  _adding = false;
                  _problem = null;
                }),
                child: const Text('Back'),
              ),
          ] else ...[
            TextButton(
              onPressed: () => setState(() {
                _adding = true;
                _problem = null;
              }),
              child: const Text('Add a TV'),
            ),
            TextButton(
              onPressed: () {
                setState(() => _problem = null);
                unawaited(_lookForTvs());
              },
              child: const Text('Look again'),
            ),
          ],
        TextButton(
          onPressed: () => Navigator.pop(context, false),
          child: Text(working == null ? 'Close' : 'Cancel'),
        ),
        if (_adding && working == null)
          FilledButton(
            autofocus: true,
            onPressed: () => unawaited(_add()),
            child: const Text('Find the TV'),
          ),
      ],
    );
  }

  /// What the TV calls this computer.
  static String _computerName() {
    final host = Platform.localHostname.replaceFirst(RegExp(r'\.local$'), '');
    return host.isEmpty ? 'Computer' : host;
  }
}
