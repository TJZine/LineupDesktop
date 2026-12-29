import 'dart:convert';
import 'dart:typed_data';

import 'package:cryptography/cryptography.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lineup_desktop/devices/noise.dart';

Uint8List _bytes(String hex) => Uint8List.fromList([
  for (var index = 0; index < hex.length; index += 2)
    int.parse(hex.substring(index, index + 2), radix: 16),
]);

String _hex(List<int> bytes) =>
    bytes.map((byte) => byte.toRadixString(16).padLeft(2, '0')).join();

void main() {
  // Published vectors from the cacophony project, as carried by snow:
  // github.com/mcginty/snow, tests/vectors/cacophony.txt
  const texts = [
    'Ludwig von Mises',
    'Murray Rothbard',
    'F. A. Hayek',
    'Carl Menger',
    'Jean-Baptiste Say',
    'Eugen Böhm von Bawerk',
  ];
  const vectors = {
    false: (
      hash: '9223fec1b892ec9d0dc2fb3bbeb261f170d1ea679f9c44ccf34aa131b4f5d97e',
      messages: [
        'ca35def5ae56cec33dc2036731ab14896bc4c75dbb07a61f879f8e3afa4c79444c756477696720766f6e204d69736573',
        '95ebc60d2b1fa672c1f46a8aa265ef51bfe38e7ccb39ec5be34069f144808843a0ff96bdf86b579ef7dbf94e812a7470b903c20a85a87e3a1fe863264ae547',
        'eb1a3e3d80c1792b1bb9cb0e1382f8d8322bfb1ca7c4c8517bb686',
        'c781b198d2a974eb1da2c7d518c000cf6396de87ca540963c03713',
        'c77048eb6919fdfe8fe45842bfc5b8d1ff50d1e20c717453ccdfe6176d805b996d',
        '61834d7069dcfb7a1adf8d5ac910f83fa04c73a67789895c6f5f995c5db2ce88e49b124178',
      ],
    ),
    true: (
      hash: 'f4d03dc34495c95729ea6de9e1b59004b59733102488b3e24bc441e0be208eaf',
      messages: [
        'ca35def5ae56cec33dc2036731ab14896bc4c75dbb07a61f879f8e3afa4c794479b962b8aff8485742ac32f905ba45369e2465fb59e138a93d67a0d1266b6a54',
        '95ebc60d2b1fa672c1f46a8aa265ef51bfe38e7ccb39ec5be34069f144808843d6062704d5a9c422a8e834423f8c1feada7e8d0d910a1a2cd030fb584221e3',
        'e632c3763d7669067383433197a3baddf146e9e70ad4b4e9e59e0f',
        '64c6bee32ea91c8474bb4c21d7a700109ad45af77b29764ba5eb1e',
        'e2fa0bed0603b62d3ccac2ecabbf3fe33f3e86514909b323361626266cb2471cc8',
        '0c01dc9cec1fe4ddd692e8dd32188aa351088dc91183639a53b57aa4692b5ebdef8b8ca111',
      ],
    ),
  };

  for (final MapEntry(key: keyed, value: vector) in vectors.entries) {
    test('${keyed ? 'NNpsk0' : 'NN'} matches the published vector', () async {
      Future<NoiseHandshake> side(bool initiator, String ephemeral) async =>
          NoiseHandshake.start(
            initiator: initiator,
            prologue: latin1.encode('John Galt'),
            psk: keyed
                ? latin1.encode('This is my Austrian perspective!')
                : null,
            ephemeral: await X25519().newKeyPairFromSeed(_bytes(ephemeral)),
          );
      final initiator = await side(
        true,
        '893e28b9dc6ca8d611ab664754b8ceb7bac5117349a4439a6b0569da977c464a',
      );
      final responder = await side(
        false,
        'bbdb4cdbd309f1a1f2e1456967fe288cadd6f712d65dc7b7793d5e63da6b375b',
      );
      final first = await initiator.write(latin1.encode(texts[0]));
      expect(_hex(first), vector.messages[0]);
      expect(latin1.decode(await responder.read(first)), texts[0]);
      final second = await responder.write(latin1.encode(texts[1]));
      expect(_hex(second), vector.messages[1]);
      expect(latin1.decode(await initiator.read(second)), texts[1]);
      expect(_hex(initiator.hash), vector.hash);
      expect(_hex(responder.hash), vector.hash);

      final near = await initiator.split();
      final far = await responder.split();
      for (var index = 2; index < texts.length; index++) {
        final (from, to) = index.isEven
            ? (near.send, far.receive)
            : (far.send, near.receive);
        final message = await from.encrypt(latin1.encode(texts[index]));
        expect(_hex(message), vector.messages[index]);
        expect(latin1.decode(await to.decrypt(message)), texts[index]);
      }
    });
  }

  test('another key cannot finish the handshake', () async {
    final initiator = await NoiseHandshake.start(
      initiator: true,
      prologue: const [],
      psk: List.filled(32, 1),
    );
    final responder = await NoiseHandshake.start(
      initiator: false,
      prologue: const [],
      psk: List.filled(32, 2),
    );
    await expectLater(
      responder.read(await initiator.write()),
      throwsA(isA<NoiseException>()),
    );
  });
}
