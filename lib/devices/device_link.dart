import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'device_pairings.dart';
import 'noise.dart';

/// The port a TV listens on while Lineup is open. Unassigned by IANA, and below
/// the range that systems hand out for outgoing connections.
const lineupPort = 28461;

/// This device's own addresses on home networks.
Future<List<String>> homeAddresses() async => [
  for (final interface in await NetworkInterface.list(
    type: InternetAddressType.IPv4,
  ))
    for (final address in interface.addresses)
      if (address.rawAddress case [final first, final second, ...]
          when first == 10 ||
              (first == 172 && second >= 16 && second < 32) ||
              (first == 192 && second == 168))
        address.address,
];

/// A TV refuses with the position of one of these, so only add at the end.
enum LinkProblem {
  /// Nothing answered there, or it wasn't Lineup.
  unreachable,

  /// The TV doesn't know this computer, or has forgotten it.
  notPaired,

  /// The TV's Add a computer page isn't open.
  notPairing,

  /// The TV is already dealing with another computer.
  busy,

  /// The other device runs a Lineup that speaks another version.
  otherVersion,

  /// The connection ended, went quiet or was interfered with.
  lost,

  /// Someone said no, or said nothing in time.
  declined,
}

class LinkException implements Exception {
  const LinkException(this.problem);

  final LinkProblem problem;

  @override
  String toString() => 'LinkException(${problem.name})';
}

/// One encrypted conversation between two Lineups.
///
/// The computer opens with a short plain header that says which key it will
/// use, and the first Noise message. The TV answers with one plain byte, which
/// is either a refusal or followed by the second Noise message. Everything
/// after that is encrypted. The header is part of the handshake, so changing
/// it breaks the connection. The answer isn't: a forged refusal can only stop
/// a connection, which someone on the network can do anyway.
class DeviceLink {
  DeviceLink._(this._socket) : _input = StreamIterator(_socket) {
    _socket.setOption(SocketOption.tcpNoDelay, true);
    // Failures reach the caller from the read or write they interrupt.
    _socket.done.ignore();
  }

  static const _magic = [0x4c, 0x4e, 0x55, 0x50];
  static const _version = 1;
  static const _accepted = 0xff;
  static const _headerLength = 4 + 1 + pairingIdLength;
  static const _handshakeLimit = 64;
  static const handshakeTimeout = Duration(seconds: 5);

  /// Enough for any message except a lineup.
  static const _textLimit = 64 * 1024;

  final Socket _socket;
  final StreamIterator<Uint8List> _input;
  Uint8List _unread = Uint8List(0);
  late final NoiseCipher _send;
  late final NoiseCipher _receive;
  Future<void> _writes = Future.value();

  /// The key both sides proved they hold, or null while pairing.
  late final DevicePairing? pairing;

  /// Identifies this conversation. The same on both sides unless someone sits
  /// between them.
  late final List<int> hash;

  /// Connects to a TV. Without [pairing] this only starts a pairing.
  static Future<DeviceLink> open(
    String host, {
    int port = lineupPort,
    DevicePairing? pairing,
    Duration connectTimeout = const Duration(seconds: 2),
  }) async {
    final DeviceLink link;
    try {
      link = DeviceLink._(
        await Socket.connect(host, port, timeout: connectTimeout),
      );
    } on SocketException {
      throw const LinkException(LinkProblem.unreachable);
    }
    link.pairing = pairing;
    return link._guard(LinkProblem.unreachable, handshakeTimeout, () async {
      final header = [
        ..._magic,
        _version,
        ...pairing?.id ?? List.filled(pairingIdLength, 0),
      ];
      final handshake = await NoiseHandshake.start(
        initiator: true,
        prologue: header,
        psk: pairing?.key,
      );
      link._socket.add([...header, ..._frame(await handshake.write())]);
      final [answer] = await link._take(1);
      if (answer != _accepted) {
        throw LinkException(
          LinkProblem.values.elementAtOrNull(answer) ?? LinkProblem.unreachable,
        );
      }
      await handshake.read(await link._takeFrame(_handshakeLimit));
      await link._establish(handshake);
      return link;
    });
  }

  /// Answers a computer. [admit] gets the pairing ID it named, or null when it
  /// wants to pair, and returns the matching pairing. It throws a
  /// [LinkException] to refuse. Nothing may be acted on before the first
  /// [receive]: only that proves the computer holds the key right now.
  static Future<DeviceLink> accept(
    Socket socket, {
    required FutureOr<DevicePairing?> Function(List<int>? id) admit,
  }) {
    final link = DeviceLink._(socket);
    return link._guard(LinkProblem.lost, handshakeTimeout, () async {
      final header = await link._take(_headerLength);
      for (final (index, byte) in _magic.indexed) {
        if (header[index] != byte) throw const LinkException(LinkProblem.lost);
      }
      // Read before answering: closing with bytes unread can lose the answer.
      final first = await link._takeFrame(_handshakeLimit);
      try {
        if (header[4] != _version) {
          throw const LinkException(LinkProblem.otherVersion);
        }
        final id = header.sublist(5);
        link.pairing = await admit(id.every((byte) => byte == 0) ? null : id);
      } on LinkException catch (refusal) {
        socket.add([refusal.problem.index]);
        await socket.flush();
        rethrow;
      }
      final handshake = await NoiseHandshake.start(
        initiator: false,
        prologue: header,
        psk: link.pairing?.key,
      );
      await handshake.read(first);
      socket.add([_accepted, ..._frame(await handshake.write())]);
      await link._establish(handshake);
      return link;
    });
  }

  Future<void> _establish(NoiseHandshake handshake) async {
    hash = handshake.hash;
    final ciphers = await handshake.split();
    _send = ciphers.send;
    _receive = ciphers.receive;
  }

  Future<void> send(Map<String, Object?> message) =>
      sendBytes(utf8.encode(jsonEncode(message)));

  /// Sends [bytes] as one message, in as many frames as it takes. The first
  /// byte in each says whether another follows.
  Future<void> sendBytes(List<int> bytes) {
    const chunk = NoiseCipher.maxText - 1;
    final next = _writes.then(
      (_) => _guard(LinkProblem.lost, null, () async {
        for (var start = 0; ; start += chunk) {
          final last = start + chunk >= bytes.length;
          final end = last ? bytes.length : start + chunk;
          _socket.add(
            _frame(
              await _send.encrypt([
                if (last) 0 else 1,
                ...bytes.getRange(start, end),
              ]),
            ),
          );
          await _socket.flush();
          if (last) return;
        }
      }),
    );
    // Each message has the next number, so they must leave in order.
    _writes = next.then<void>((_) {}, onError: (_) {});
    return next;
  }

  Future<Map<String, Object?>> receive(Duration timeout) async {
    final bytes = await receiveBytes(_textLimit, timeout);
    try {
      return Map<String, Object?>.from(jsonDecode(utf8.decode(bytes)) as Map);
    } catch (_) {
      close();
      throw const LinkException(LinkProblem.lost);
    }
  }

  /// [timeout] covers the whole message.
  Future<Uint8List> receiveBytes(int limit, Duration timeout) =>
      _guard(LinkProblem.lost, timeout, () async {
        final message = BytesBuilder(copy: false);
        while (true) {
          final text = await _receive.decrypt(await _takeFrame(0xffff));
          if (text.isEmpty || message.length + text.length - 1 > limit) {
            throw const LinkException(LinkProblem.lost);
          }
          message.add(Uint8List.sublistView(text, 1));
          if (text.first == 0) return message.takeBytes();
        }
      });

  /// Ends the conversation. Anything already sent is still delivered.
  void close() {
    unawaited(
      _writes
          .then((_) => _socket.flush())
          .timeout(const Duration(seconds: 2))
          .then<void>((_) {}, onError: (_) {})
          .whenComplete(_socket.destroy),
    );
  }

  static List<int> _frame(List<int> bytes) => [
    bytes.length >> 8,
    bytes.length & 0xff,
    ...bytes,
  ];

  Future<Uint8List> _takeFrame(int limit) async {
    final [high, low] = await _take(2);
    final length = high << 8 | low;
    if (length > limit) throw const LinkException(LinkProblem.lost);
    return _take(length);
  }

  Future<Uint8List> _take(int count) async {
    while (_unread.length < count) {
      if (!await _input.moveNext()) {
        throw const LinkException(LinkProblem.lost);
      }
      _unread = Uint8List.fromList([..._unread, ..._input.current]);
    }
    final taken = Uint8List.sublistView(_unread, 0, count);
    _unread = Uint8List.sublistView(_unread, count);
    return taken;
  }

  /// Any failure ends the link: its numbering can't be picked up again.
  Future<T> _guard<T>(
    LinkProblem otherwise,
    Duration? timeout,
    Future<T> Function() body,
  ) async {
    try {
      final result = body();
      return await (timeout == null ? result : result.timeout(timeout));
    } catch (error) {
      _socket.destroy();
      if (error is LinkException && error.problem != LinkProblem.lost) rethrow;
      throw LinkException(otherwise);
    }
  }
}
