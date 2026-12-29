import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:lineup_desktop/devices/device_link.dart';
import 'package:lineup_desktop/devices/device_pairings.dart';
import 'package:lineup_desktop/devices/pair_devices.dart';

import '../support/memory_secret.dart';
import '../support/wire.dart';

DevicePairing _pairing({int id = 7, int key = 9}) => DevicePairing(
  id: List.filled(pairingIdLength, id),
  key: List.filled(32, key),
  device: 'device-$id',
  name: 'Other',
);

Matcher _fails(LinkProblem problem) => throwsA(
  isA<LinkException>().having((error) => error.problem, 'problem', problem),
);

void main() {
  late ServerSocket server;
  late Wire wire;
  late StreamIterator<Future<DeviceLink>> accepted;
  FutureOr<DevicePairing?> Function(List<int>? id) admit = (_) => null;

  setUp(() async {
    final links = StreamController<Future<DeviceLink>>();
    accepted = StreamIterator(links.stream);
    addTearDown(() => unawaited(links.close()));
    server = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
    server.listen((socket) {
      final link = DeviceLink.accept(socket, admit: (id) => admit(id))
        ..ignore();
      links.add(link);
    });
    wire = await Wire.to(server.port);
  });
  tearDown(() async {
    await wire.close();
    await server.close();
  });

  Future<DeviceLink> nextLink() async {
    await accepted.moveNext();
    return accepted.current;
  }

  Future<DeviceLink> open([DevicePairing? pairing]) {
    final [host, port] = wire.address.split(':');
    return DeviceLink.open(host, port: int.parse(port), pairing: pairing);
  }

  Future<(DeviceLink, DeviceLink)> connect([DevicePairing? pairing]) async {
    admit = (_) => pairing;
    final near = open(pairing);
    final far = nextLink();
    return (await near, await far);
  }

  const second = Duration(seconds: 1);

  group('a link', () {
    test('carries messages of any size both ways, in order', () async {
      final (near, far) = await connect(_pairing());
      final big = Uint8List.fromList([
        for (var index = 0; index < 200000; index++) index * 31 & 0xff,
      ]);
      unawaited(near.send({'n': 1}));
      unawaited(near.sendBytes(big));
      unawaited(near.send({'n': 2}));
      expect(await far.receive(second), {'n': 1});
      expect(await far.receiveBytes(big.length, second), big);
      expect(await far.receive(second), {'n': 2});
      await far.sendBytes(const []);
      expect(await near.receiveBytes(0, second), isEmpty);
    });

    test('shows nothing readable to someone listening', () async {
      final (near, far) = await connect(_pairing());
      const secret = 'a channel name that must stay private';
      await near.send({'channel': secret});
      expect(await far.receive(second), {'channel': secret});
      expect(latin1.decode(wire.toTv.toBytes()), isNot(contains(secret)));
      expect(
        latin1.decode(wire.toTv.toBytes()),
        isNot(contains(latin1.decode(_pairing().key))),
      );
    });

    test('never repeats itself, even for the same message and key', () async {
      final seen = <String>{};
      for (var time = 0; time < 2; time++) {
        final (near, far) = await connect(_pairing());
        await near.send({'n': 1});
        await far.receive(second);
        // The header is the same each time. Everything after it isn't.
        seen.add(base64Encode(wire.toTv.toBytes().sublist(21)));
        near.close();
      }
      expect(seen, hasLength(2));
    });

    test('refuses a computer it does not know, and says so', () async {
      admit = (_) => throw const LinkException(LinkProblem.notPaired);
      await expectLater(open(_pairing()), _fails(LinkProblem.notPaired));
    });

    test('a stranger who saw the pairing ID cannot get in', () async {
      admit = (_) => _pairing();
      final attempt = open(_pairing(key: 10))..ignore();
      await expectLater(nextLink(), _fails(LinkProblem.lost));
      await expectLater(attempt, throwsA(isA<LinkException>()));
      expect(wire.toComputer.length, 0);
    });

    test('a stranger posing as the TV cannot get in either', () async {
      admit = (_) => _pairing(key: 10);
      await expectLater(open(_pairing()), throwsA(isA<LinkException>()));
    });

    test('playing back a recorded conversation gets nothing done', () async {
      final (near, far) = await connect(_pairing());
      await near.send({'do': 'something'});
      await far.receive(second);
      final recording = wire.toTv.toBytes();
      near.close();

      final replay = await Socket.connect('127.0.0.1', server.port);
      addTearDown(replay.destroy);
      replay.add(recording);
      final link = await nextLink();
      await expectLater(link.receive(second), _fails(LinkProblem.lost));
    });

    test('changing any part of it ends it', () async {
      // The version, the ID, the first handshake message, and a frame.
      for (final position in [4, 9, 30, 60, 80, 95]) {
        wire.spoil = position;
        admit = (_) => _pairing();
        final near = open(_pairing());
        final far = await nextLink()
            .then<DeviceLink?>((link) => link)
            .catchError((_) => null);
        try {
          final link = await near;
          await link.send({'do': 'something'});
        } on LinkException {
          // Changed early enough for the computer to notice.
        }
        if (far != null) {
          await expectLater(
            far.receive(second),
            _fails(LinkProblem.lost),
            reason: 'byte $position',
          );
        }
      }
    });

    test(
      'a message over the limit is refused, one at the limit is not',
      () async {
        for (final (size, fits) in [(100000, true), (100001, false)]) {
          final (near, far) = await connect(_pairing());
          final received = far.receiveBytes(100000, second);
          final sent = near.sendBytes(Uint8List(size));
          if (fits) {
            expect(await received, hasLength(size));
            await sent;
          } else {
            sent.ignore();
            await expectLater(received, _fails(LinkProblem.lost));
          }
          near.close();
        }
      },
    );

    test('an oversized handshake is refused before it is read', () async {
      final raw = await Socket.connect('127.0.0.1', server.port);
      addTearDown(raw.destroy);
      raw.add([...ascii.encode('LNUP'), 1, ...List.filled(16, 0), 0xff, 0xff]);
      await expectLater(nextLink(), _fails(LinkProblem.lost));
    });

    test('something that is not Lineup is refused', () async {
      final raw = await Socket.connect('127.0.0.1', server.port);
      addTearDown(raw.destroy);
      raw.add(ascii.encode('GET / HTTP/1.1\r\nHost: example\r\n\r\n'));
      await expectLater(nextLink(), _fails(LinkProblem.lost));
    });

    test('silence and a dropped connection both end the wait', () async {
      final (near, far) = await connect(_pairing());
      await expectLater(
        near.receive(const Duration(milliseconds: 50)),
        _fails(LinkProblem.lost),
      );
      await expectLater(far.receive(second), _fails(LinkProblem.lost));
    });

    test('nothing listening is unreachable', () async {
      final port = server.port;
      await server.close();
      await expectLater(
        DeviceLink.open('127.0.0.1', port: port),
        _fails(LinkProblem.unreachable),
      );
    });

    test('so is something else that hangs up', () async {
      final other = await ServerSocket.bind('127.0.0.1', 0);
      other.listen((socket) => socket.destroy());
      await expectLater(
        DeviceLink.open('127.0.0.1', port: other.port),
        _fails(LinkProblem.unreachable),
      );
      await other.close();
    });
  });

  group('pairing', () {
    late DevicePairings tv;
    late DevicePairings computer;
    setUp(() {
      tv = DevicePairings(MemorySecret());
      computer = DevicePairings(MemorySecret());
    });

    Future<DevicePairing> pair(
      DeviceLink link, {
      required bool isTv,
      required ConfirmCode confirm,
      DevicePairings? pairings,
      Duration timeout = second,
    }) => pairDevices(
      link,
      isTv: isTv,
      name: isTv ? 'Living room' : 'Laptop',
      pairings: pairings ?? (isTv ? tv : computer),
      confirm: confirm,
      timeout: timeout,
    );

    test('both sides see one code, then hold one key', () async {
      final (near, far) = await connect();
      final codes = <String, String>{};
      Future<bool> note(String code, String other) async {
        codes[other] = code;
        return true;
      }

      await Future.wait([
        pair(near, isTv: false, confirm: note),
        pair(far, isTv: true, confirm: note),
      ]);
      expect(codes.keys, {'Living room', 'Laptop'});
      expect(codes.values.toSet().single, matches(RegExp(r'^\d{6}$')));
      final [onTv] = await tv.all();
      final [onComputer] = await computer.all();
      expect(onTv.name, 'Laptop');
      expect(onComputer.name, 'Living room');
      expect(onTv.id, onComputer.id);
      expect(onTv.key, onComputer.key);
      expect(onTv.key.toSet().length, greaterThan(8));

      final (again, answer) = await connect(onComputer);
      await again.send({'hello': true});
      expect(await answer.receive(second), {'hello': true});
    });

    test('pairing the same two again replaces the old key', () async {
      final keys = <String>{};
      for (var time = 0; time < 2; time++) {
        final (near, far) = await connect();
        await Future.wait([
          pair(near, isTv: false, confirm: (_, _) async => true),
          pair(far, isTv: true, confirm: (_, _) async => true),
        ]);
        keys.add(base64Encode((await tv.all()).single.key));
        expect(await computer.all(), hasLength(1));
      }
      expect(keys, hasLength(2));
    });

    for (final (name, tvAnswer, computerAnswer) in [
      ('the TV says no', false, true),
      ('the computer says no', true, false),
      ('nobody answers on the TV', null, true),
      ('nobody answers on the computer', true, null),
    ]) {
      test('$name: neither remembers the other', () async {
        final (near, far) = await connect();
        Future<bool> answer(bool? value) =>
            value == null ? Completer<bool>().future : Future.value(value);
        const timeout = Duration(milliseconds: 200);
        final results = [
          pair(
            near,
            isTv: false,
            timeout: timeout,
            confirm: (_, _) => answer(computerAnswer),
          ),
          pair(
            far,
            isTv: true,
            timeout: timeout,
            confirm: (_, _) => answer(tvAnswer),
          ),
        ];
        await Future.wait([
          for (final result in results)
            expectLater(result, throwsA(isA<LinkException>())),
        ]);
        expect(await tv.all(), isEmpty);
        expect(await computer.all(), isEmpty);
      });
    }

    test(
      'someone in the middle gives the two screens different codes',
      () async {
        // The best they can do: pair with each side separately.
        final codes = <String, String>{};
        Future<bool> note(String side, String code) async {
          codes[side] = code;
          return false;
        }

        final (attackerToTv, tvLink) = await connect();
        final (computerLink, attackerToComputer) = await connect();
        await Future.wait([
          for (final (link, isTv, side) in [
            (attackerToTv, false, 'attacker 1'),
            (tvLink, true, 'tv'),
            (computerLink, false, 'computer'),
            (attackerToComputer, true, 'attacker 2'),
          ])
            pair(
              link,
              isTv: isTv,
              pairings: DevicePairings(MemorySecret()),
              confirm: (code, _) => note(side, code),
            ).then<void>((_) {}, onError: (_) {}),
        ]);
        expect(codes['attacker 1'], codes['tv']);
        expect(codes['attacker 2'], codes['computer']);
        expect(codes['tv'], isNot(codes['computer']));
      },
    );

    test(
      'a TV that changes its number after seeing the computer’s is caught',
      () async {
        final (near, far) = await connect();
        final pairing = pair(
          near,
          isTv: false,
          confirm: (_, _) => fail('must not get as far as a code'),
        );
        final refused = expectLater(pairing, _fails(LinkProblem.lost));
        await far.send({
          'device': 'x',
          'name': 'Living room',
          'commitment': base64Encode(List.filled(32, 1)),
        });
        await far.receive(second);
        await far.send({'number': base64Encode(List.filled(32, 2))});
        await refused;
      },
    );

    test('names from the other device are cut down', () async {
      expect(shortText('  a\u202e\nb${'c' * 100} '), 'ab${'c' * 58}');
    });
  });
}
