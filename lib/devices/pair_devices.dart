import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';

import 'device_link.dart';
import 'device_pairings.dart';

/// How long a person has to compare the codes.
const pairingTimeout = Duration(minutes: 1);

/// Asks the person whether the other screen shows the same [code].
typedef ConfirmCode = Future<bool> Function(String code, String otherName);

/// Pairs over [link], which was opened or accepted without a pairing, and saves
/// the result in [pairings].
///
/// This is numeric comparison, as Bluetooth pairing does it. Encryption alone
/// doesn't say who is on the other side, so both screens show six digits made
/// from this conversation. Someone in the middle has two conversations, and
/// so two codes. The TV first commits to its random number without showing it,
/// which leaves them one guess in a million rather than time to search for a
/// match. The person has to agree on both, because each can only vouch for its
/// own screen. [address] is where the computer found the TV.
Future<DevicePairing> pairDevices(
  DeviceLink link, {
  required bool isTv,
  required String name,
  required DevicePairings pairings,
  required ConfirmCode confirm,
  String? address,
  Duration timeout = pairingTimeout,
}) async {
  Future<Map<String, Object?>> receive([
    Duration timeout = DeviceLink.handshakeTimeout,
  ]) => link.receive(timeout);
  try {
    final self = await pairings.self();
    final ours = randomBytes(32);
    final introduction = {'device': self, 'name': name};
    final List<int> theirs;
    final Map<String, Object?> other;
    if (isTv) {
      await link.send({
        ...introduction,
        'commitment': base64Encode(_commitment(ours, link.hash)),
      });
      other = await receive();
      theirs = _bytes(other['number'], 32);
      await link.send({'number': base64Encode(ours)});
    } else {
      other = await receive();
      final commitment = _bytes(other['commitment'], 32);
      await link.send({...introduction, 'number': base64Encode(ours)});
      theirs = _bytes((await receive())['number'], 32);
      if (base64Encode(_commitment(theirs, link.hash)) !=
          base64Encode(commitment)) {
        throw const LinkException(LinkProblem.lost);
      }
    }
    final otherName = _name(other['name']);
    final code = _code(
      link.hash,
      tv: isTv ? ours : theirs,
      computer: isTv ? theirs : ours,
    );

    void requireYes(bool yes) {
      if (!yes) throw const LinkException(LinkProblem.declined);
    }

    // Whichever side says no, or leaves, ends it for both.
    await Future.wait([
      confirm(code, otherName).then((yes) async {
        await link.send({'matches': yes});
        requireYes(yes);
      }),
      // Longer than the wait below, so running out of time reads as a no.
      receive(timeout * 2)
          .then((answer) => requireYes(answer['matches'] == true)),
    ], eagerError: true).timeout(
      timeout,
      onTimeout: () => throw const LinkException(LinkProblem.declined),
    );

    // The TV saves last, so a break in between leaves nothing that opens it.
    final DevicePairing pairing;
    if (isTv) {
      pairing = DevicePairing(
        id: randomBytes(pairingIdLength),
        key: randomBytes(32),
        device: _name(other['device']),
        name: otherName,
      );
      await link.send({
        'id': base64Encode(pairing.id),
        'key': base64Encode(pairing.key),
      });
      requireYes((await receive())['saved'] == true);
      await pairings.save(pairing);
    } else {
      final given = await receive();
      pairing = DevicePairing(
        id: _bytes(given['id'], pairingIdLength),
        key: _bytes(given['key'], 32),
        device: _name(other['device']),
        name: otherName,
        address: address,
      );
      await pairings.save(pairing);
      await link.send({'saved': true});
    }
    return pairing;
  } on LinkException {
    rethrow;
  } on FormatException {
    throw const LinkException(LinkProblem.lost);
  } finally {
    link.close();
  }
}

List<int> _commitment(List<int> number, List<int> conversation) =>
    Hmac(sha256, number).convert(conversation).bytes;

String _code(
  List<int> conversation, {
  required List<int> tv,
  required List<int> computer,
}) {
  final digest = sha256.convert([
    ...ascii.encode('lineup pairing code'),
    ...conversation,
    ...tv,
    ...computer,
  ]).bytes;
  final number = ByteData.sublistView(Uint8List.fromList(digest)).getUint32(0);
  return '${number % 1000000}'.padLeft(6, '0');
}

List<int> _bytes(Object? value, int length) {
  final bytes = base64Decode(value is String ? value : '');
  return bytes.length == length ? bytes : throw const FormatException();
}

String _name(Object? value) {
  final name = value is String ? shortText(value) : '';
  return name.isEmpty ? throw const FormatException() : name;
}

/// Text from another device, cut to what a screen can show.
String shortText(String value) => String.fromCharCodes(
  value.replaceAll(RegExp(r'\p{C}', unicode: true), '').trim().runes.take(60),
);
