import 'dart:async';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../devices/device_link.dart';
import '../devices/device_pairings.dart';
import '../devices/lineup_receiver.dart';
import '../ui/app_theme.dart';
import '../ui/app_ui.dart';

/// What this TV is called on a computer: the name given in its own settings.
Future<String> tvName() async {
  try {
    final name = await const MethodChannel('lineup/platform')
        .invokeMethod<String>('deviceName');
    if (name != null && name.trim().isNotEmpty) return name.trim();
  } on MissingPluginException {
    // Hosts without it, such as tests.
  } on PlatformException {
    // A name is only a label.
  }
  return 'TV';
}

/// Shows what a computer asks of this TV, over whatever is on screen.
class ReceiverPrompts extends StatefulWidget {
  const ReceiverPrompts({
    required this.receiver,
    required this.child,
    super.key,
  });

  final LineupReceiver receiver;
  final Widget child;

  @override
  State<ReceiverPrompts> createState() => _ReceiverPromptsState();
}

class _ReceiverPromptsState extends State<ReceiverPrompts> {
  static const _replacedTime = Duration(seconds: 15);

  Object? _shown;
  Route<bool>? _route;
  Timer? _replacedTimer;

  @override
  void initState() {
    super.initState();
    widget.receiver.addListener(_changed);
  }

  @override
  void dispose() {
    widget.receiver.removeListener(_changed);
    _replacedTimer?.cancel();
    super.dispose();
  }

  void _changed() {
    final prompt = widget.receiver.prompt;
    final wanted = prompt ?? widget.receiver.replacedBy;
    if (identical(wanted, _shown) || !mounted) return;
    _close();
    if (wanted == null) return;
    _shown = wanted;
    if (prompt == null) {
      _replacedTimer = Timer(_replacedTime, widget.receiver.dismissReplaced);
      unawaited(_showReplaced(widget.receiver.replacedBy!));
    } else {
      unawaited(_showPrompt(prompt));
    }
  }

  void _close() {
    _replacedTimer?.cancel();
    final route = _route;
    _shown = null;
    _route = null;
    if (route != null && route.isActive) {
      Navigator.of(context).removeRoute(route);
    }
  }

  Future<bool> _show(WidgetBuilder builder) async {
    final route = _route = DialogRoute<bool>(
      context: context,
      builder: builder,
      themes: InheritedTheme.capture(
        from: context,
        to: Navigator.of(context).context,
      ),
    );
    final answer = await Navigator.of(context).push(route);
    if (identical(_route, route)) _route = _shown = null;
    return answer ?? false;
  }

  Future<void> _showPrompt(ReceiverPrompt prompt) async {
    final code = prompt.code;
    prompt.answer(
      await _show(
        (context) => code == null
            ? AlertDialog(
                key: const Key('continue-switch-prompt'),
                title: Text('Switch to ${prompt.channel}?'),
                content: Text(
                  '${prompt.computer} wants to continue on this TV.',
                ),
                actions: [
                  TextButton(
                    autofocus: true,
                    onPressed: () => Navigator.pop(context, false),
                    child: const Text('Keep watching'),
                  ),
                  FilledButton(
                    onPressed: () => Navigator.pop(context, true),
                    child: const Text('Switch'),
                  ),
                ],
              )
            : PairingCodeDialog(code: code, other: prompt.computer),
      ),
    );
  }

  Future<void> _showReplaced(String computer) async {
    final undo = await _show(
      (context) => AlertDialog(
        key: const Key('continue-replaced'),
        alignment: Alignment.bottomCenter,
        title: Text('Now using the lineup from $computer'),
        content: const Text(
          'The lineup that was on this TV is saved. You can also bring it back '
          'in Settings, under Account.',
        ),
        actions: [
          TextButton(
            autofocus: true,
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Keep it'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Undo'),
          ),
        ],
      ),
    );
    if (!undo) return widget.receiver.dismissReplaced();
    if (!mounted) return;
    await goBackToPreviousLineup(context, widget.receiver);
  }

  @override
  Widget build(BuildContext context) => widget.child;
}

/// The same question on both devices.
class PairingCodeDialog extends StatelessWidget {
  const PairingCodeDialog({required this.code, required this.other, super.key});

  final String code;
  final String other;

  @override
  Widget build(BuildContext context) {
    final spaced = '${code.substring(0, 3)} ${code.substring(3)}';
    return AlertDialog(
      key: const Key('pairing-code'),
      title: Text('Does $other show this number?'),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Semantics(
            label: code.split('').join(' '),
            excludeSemantics: true,
            child: Text(
              spaced,
              style: LineupTypography.pageTitle.copyWith(
                fontSize: 64,
                color: LineupTheme.of(context).primaryText,
              ),
            ),
          ),
          const SizedBox(height: 16),
          const Text(
            'Press Yes only if both screens show the same number right now.',
          ),
        ],
      ),
      actions: [
        TextButton(
          autofocus: true,
          onPressed: () => Navigator.pop(context, false),
          child: const Text('No'),
        ),
        FilledButton(
          onPressed: () => Navigator.pop(context, true),
          child: const Text('Yes, it matches'),
        ),
      ],
    );
  }
}

/// Asks first, because it replaces the whole lineup.
Future<void> confirmPreviousLineup(
  BuildContext context,
  LineupReceiver receiver,
) async {
  final copy = await receiver.lineup.previousLineup();
  if (!context.mounted) return;
  if (copy == null) {
    return _tell(context, 'There’s no earlier lineup on this TV yet');
  }
  final local = MaterialLocalizations.of(context);
  final time = copy.createdAt.toLocal();
  final count = copy.backup!.lineup.channels.length;
  final confirmed = await showDialog<bool>(
    context: context,
    builder: (context) => AlertDialog(
      key: const Key('previous-lineup'),
      title: const Text('Go back to the earlier lineup?'),
      content: Text(
        'It has $count ${count == 1 ? 'channel' : 'channels'} and was replaced '
        '${local.formatMediumDate(time)} at '
        '${local.formatTimeOfDay(TimeOfDay.fromDateTime(time))}. The lineup you '
        'have now is saved, so you can switch back.',
      ),
      actions: [
        TextButton(
          autofocus: true,
          onPressed: () => Navigator.pop(context, false),
          child: const Text('Cancel'),
        ),
        FilledButton(
          onPressed: () => Navigator.pop(context, true),
          child: const Text('Go back'),
        ),
      ],
    ),
  );
  if (confirmed != true || !context.mounted) return;
  await goBackToPreviousLineup(context, receiver);
}

Future<void> goBackToPreviousLineup(
  BuildContext context,
  LineupReceiver receiver,
) async {
  if (await receiver.undo() || !context.mounted) return;
  await _tell(
    context,
    'The earlier lineup couldn’t be brought back',
    'Try again in Settings, under Account.',
  );
}

Future<void> _tell(BuildContext context, String title, [String? detail]) =>
    showDialog<void>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(title),
        content: detail == null ? null : Text(detail),
        actions: [
          FilledButton(
            autofocus: true,
            onPressed: () => Navigator.pop(context),
            child: const Text('Close'),
          ),
        ],
      ),
    );

/// The one place where this TV accepts a new computer, and where it can forget
/// the ones it knows.
class AddComputerDialog extends StatefulWidget {
  const AddComputerDialog({required this.receiver, super.key});

  final LineupReceiver receiver;

  @override
  State<AddComputerDialog> createState() => _AddComputerDialogState();
}

class _AddComputerDialogState extends State<AddComputerDialog> {
  final _close = FocusNode(debugLabel: 'Close Add a computer');
  List<DevicePairing> _computers = const [];
  List<String> _addresses = const [];

  @override
  void initState() {
    super.initState();
    widget.receiver.addListener(_refresh);
    unawaited(widget.receiver.setPairingOpen(true));
    unawaited(_refresh());
  }

  @override
  void dispose() {
    widget.receiver.removeListener(_refresh);
    unawaited(widget.receiver.setPairingOpen(false));
    _close.dispose();
    super.dispose();
  }

  Future<void> _refresh() async {
    var computers = _computers;
    var addresses = _addresses;
    try {
      computers = await widget.receiver.pairings.all();
      addresses = await homeAddresses();
    } catch (_) {
      // The page says that it can't listen when storage or the network fails.
    }
    if (!mounted) return;
    setState(() {
      _computers = computers;
      _addresses = addresses;
    });
  }

  Future<void> _forget(DevicePairing computer) async {
    // The button that has focus is about to go.
    _close.requestFocus();
    await widget.receiver.forget(computer);
    await _refresh();
  }

  @override
  Widget build(BuildContext context) {
    final titles = Theme.of(context).textTheme.titleMedium;
    return AlertDialog(
      key: const Key('add-computer'),
      scrollable: true,
      title: const Text('Add a computer'),
      content: SizedBox(
        width: 720,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (widget.receiver.unavailable)
              const LineupNotice(
                message: 'This TV can’t be found right now. Close Lineup, open it again and come back here.',
              )
            else
              Text(
                'On your computer, play a channel in Lineup, open More and '
                'choose Continue on, then Add a TV. Keep this page open.'
                '${_addresses.isEmpty ? '' : '\n\nIf it can’t find this TV, '
                          'type this address there: ${_addresses.join(' or ')}'}',
              ),
            if (_computers.isNotEmpty) ...[
              const SizedBox(height: 28),
              Text('Computers that can use this TV', style: titles),
              for (final computer in _computers)
                Padding(
                  padding: const EdgeInsets.only(top: 12),
                  child: Row(
                    children: [
                      Expanded(child: Text(computer.name)),
                      OutlinedButton(
                        onPressed: () => unawaited(_forget(computer)),
                        child: const Text('Forget'),
                      ),
                    ],
                  ),
                ),
            ],
          ],
        ),
      ),
      actions: [
        FilledButton(
          focusNode: _close,
          autofocus: true,
          onPressed: () => Navigator.pop(context),
          child: const Text('Done'),
        ),
      ],
    );
  }
}
