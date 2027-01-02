import 'dart:convert';
import 'dart:typed_data';

import 'package:crypto/crypto.dart' as hashes;
import 'package:cryptography/cryptography.dart';

/// The NN and NNpsk0 handshakes of the Noise Protocol Framework, revision 34,
/// with X25519, ChaCha20-Poly1305 and SHA-256. https://noiseprotocol.org
///
/// Names follow the specification so the two can be read side by side. The
/// primitives come from package:cryptography, and the tests run the published
/// vectors.
class NoiseHandshake {
  NoiseHandshake._(this._initiator, this._psk, this._ephemeral, String name)
    : _h = Uint8List.fromList(
        name.length <= 32
            ? (ascii.encode(name).toList()
                ..addAll(List.filled(32 - name.length, 0)))
            : _hash(ascii.encode(name)),
      ) {
    _ck = _h;
  }

  /// Without [psk] this is NN: private, but not proof of who is on the other
  /// side. With it, only a device that holds the same key can finish.
  static Future<NoiseHandshake> start({
    required bool initiator,
    required List<int> prologue,
    List<int>? psk,
    SimpleKeyPair? ephemeral,
  }) async {
    final handshake = NoiseHandshake._(
      initiator,
      psk,
      ephemeral ?? await X25519().newKeyPair(),
      'Noise_NN${psk == null ? '' : 'psk0'}_25519_ChaChaPoly_SHA256',
    );
    handshake._mixHash(prologue);
    return handshake;
  }

  final bool _initiator;
  final List<int>? _psk;
  final SimpleKeyPair _ephemeral;
  List<int> _h;
  late List<int> _ck;
  NoiseCipher? _cipher;

  /// Both sides hold the same value only if nobody sits between them.
  List<int> get hash => _h;

  /// `-> psk, e` for the initiator, `<- e, ee` for the responder.
  Future<Uint8List> write([List<int> payload = const []]) async {
    if (_initiator) await _mixPsk();
    final public = (await _ephemeral.extractPublicKey()).bytes;
    await _mixEphemeral(public);
    if (!_initiator) await _mixSharedSecret();
    return Uint8List.fromList([...public, ...await _encryptAndHash(payload)]);
  }

  Future<Uint8List> read(Uint8List message) async {
    if (message.length < 32) throw const NoiseException();
    if (!_initiator) await _mixPsk();
    final public = message.sublist(0, 32);
    _remote = SimplePublicKey(public, type: KeyPairType.x25519);
    await _mixEphemeral(public);
    if (_initiator) await _mixSharedSecret();
    return _decryptAndHash(message.sublist(32));
  }

  /// The ciphers for what this side sends and receives after both messages.
  Future<({NoiseCipher send, NoiseCipher receive})> split() async {
    final [first, second] = await _hkdf(const [], 2);
    final fromInitiator = NoiseCipher._(first);
    final fromResponder = NoiseCipher._(second);
    return _initiator
        ? (send: fromInitiator, receive: fromResponder)
        : (send: fromResponder, receive: fromInitiator);
  }

  late SimplePublicKey _remote;

  Future<void> _mixPsk() async {
    final psk = _psk;
    if (psk == null) return;
    final [ck, tempH, tempK] = await _hkdf(psk, 3);
    _ck = ck;
    _mixHash(tempH);
    _cipher = NoiseCipher._(tempK);
  }

  Future<void> _mixEphemeral(List<int> public) async {
    _mixHash(public);
    if (_psk != null) await _mixKey(public);
  }

  Future<void> _mixSharedSecret() async => _mixKey(
    await (await X25519().sharedSecretKey(
      keyPair: _ephemeral,
      remotePublicKey: _remote,
    )).extractBytes(),
  );

  Future<void> _mixKey(List<int> input) async {
    final [ck, tempK] = await _hkdf(input, 2);
    _ck = ck;
    _cipher = NoiseCipher._(tempK);
  }

  void _mixHash(List<int> data) => _h = _hash([..._h, ...data]);

  Future<Uint8List> _encryptAndHash(List<int> plaintext) async {
    final text = Uint8List.fromList(plaintext);
    final sealed = await _cipher?.encrypt(text, _h) ?? text;
    _mixHash(sealed);
    return sealed;
  }

  Future<Uint8List> _decryptAndHash(Uint8List sealed) async {
    final plaintext = await _cipher?.decrypt(sealed, _h) ?? sealed;
    _mixHash(sealed);
    return plaintext;
  }

  /// Noise's HKDF is RFC 5869 with the chaining key as salt and no info.
  Future<List<List<int>>> _hkdf(List<int> input, int outputs) async {
    final bytes = await (await Hkdf(
      hmac: Hmac.sha256(),
      outputLength: 32 * outputs,
    ).deriveKey(secretKey: SecretKey(input), nonce: _ck)).extractBytes();
    return [
      for (var index = 0; index < outputs; index++)
        bytes.sublist(32 * index, 32 * (index + 1)),
    ];
  }

  static List<int> _hash(List<int> data) => hashes.sha256.convert(data).bytes;
}

/// One direction of an established session. Each message has the next number,
/// so a repeated, dropped or reordered one fails to decrypt.
class NoiseCipher {
  NoiseCipher._(List<int> key) : _key = SecretKey(key);

  /// The longest text in one Noise message, which may be 65,535 bytes in all.
  static const maxText = 65535 - _macLength;
  static const _macLength = 16;
  static final _algorithm = Chacha20.poly1305Aead();

  final SecretKey _key;
  int _n = 0;

  Uint8List _nextNonce() =>
      (ByteData(12)..setUint64(4, _n++, Endian.little)).buffer.asUint8List();

  Future<Uint8List> encrypt(
    List<int> plaintext, [
    List<int> aad = const [],
  ]) async {
    final box = await _algorithm.encrypt(
      plaintext,
      secretKey: _key,
      nonce: _nextNonce(),
      aad: aad,
    );
    return Uint8List.fromList([...box.cipherText, ...box.mac.bytes]);
  }

  Future<Uint8List> decrypt(
    Uint8List message, [
    List<int> aad = const [],
  ]) async {
    final length = message.length - _macLength;
    if (length < 0) throw const NoiseException();
    try {
      final text = await _algorithm.decrypt(
        SecretBox(
          Uint8List.sublistView(message, 0, length),
          nonce: _nextNonce(),
          mac: Mac(Uint8List.sublistView(message, length)),
        ),
        secretKey: _key,
        aad: aad,
      );
      return Uint8List.fromList(text);
    } on SecretBoxAuthenticationError {
      throw const NoiseException();
    }
  }
}

/// The other side doesn't hold the same key, or something was changed.
class NoiseException implements Exception {
  const NoiseException();

  @override
  String toString() => 'NoiseException';
}
