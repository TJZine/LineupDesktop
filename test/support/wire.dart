import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

/// A stretch of network between two devices that keeps what passes, and can
/// change or cut it.
class Wire {
  Wire._(this._server, this._target);

  static Future<Wire> to(int port) async {
    final wire = Wire._(
      await ServerSocket.bind(InternetAddress.loopbackIPv4, 0),
      port,
    );
    wire._server.listen(wire._join);
    return wire;
  }

  final ServerSocket _server;
  final int _target;
  final _sockets = <Socket>[];

  /// What the computer sent, and what the TV sent, in the last conversation.
  var toTv = BytesBuilder();
  var toComputer = BytesBuilder();

  /// Cuts the connection once the computer has sent this many bytes.
  int? cutAfter;

  /// Flips one bit in the byte with this number that the computer sends.
  int? spoil;

  String get address => '127.0.0.1:${_server.port}';

  Future<void> _join(Socket computer) async {
    toTv = BytesBuilder();
    toComputer = BytesBuilder();
    final tv = await Socket.connect(InternetAddress.loopbackIPv4, _target);
    _sockets.addAll([computer, tv]);
    for (final socket in [computer, tv]) {
      socket.done.ignore();
    }
    void end() {
      computer.destroy();
      tv.destroy();
    }

    tv.listen(
      (bytes) {
        toComputer.add(bytes);
        computer.add(bytes);
      },
      onDone: end,
      onError: (_) => end(),
    );
    computer.listen(
      (bytes) {
        final passed = Uint8List.fromList(bytes);
        final before = toTv.length;
        if (spoil case final position?
            when position >= before && position < before + passed.length) {
          passed[position - before] ^= 1;
        }
        final cut = cutAfter;
        final room = cut == null ? passed.length : cut - before;
        final sent = passed.sublist(0, room.clamp(0, passed.length));
        toTv.add(sent);
        tv.add(sent);
        if (cut != null && toTv.length >= cut) {
          unawaited(tv.flush().whenComplete(end));
        }
      },
      onDone: end,
      onError: (_) => end(),
    );
  }

  Future<void> close() async {
    for (final socket in _sockets) {
      socket.destroy();
    }
    await _server.close();
  }
}
