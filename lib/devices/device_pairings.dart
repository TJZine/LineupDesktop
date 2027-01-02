import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';

const pairingIdLength = 16;

List<int> randomBytes(int count) {
  final random = Random.secure();
  return List.generate(count, (_) => random.nextInt(256));
}

/// What a computer and a TV remember about each other after a person matched
/// their codes.
class DevicePairing {
  const DevicePairing({
    required this.id,
    required this.key,
    required this.device,
    required this.name,
    this.address,
  });

  /// Names the pairing on the network, where anyone can see it.
  final List<int> id;

  /// Known only to the two devices.
  final List<int> key;

  /// The other installation of Lineup. Pairing it again replaces this.
  final String device;
  final String name;

  /// Where a TV was last found, on the computer's side.
  final String? address;

  DevicePairing at(String address) => DevicePairing(
    id: id,
    key: key,
    device: device,
    name: name,
    address: address,
  );

  Map<String, Object?> toJson() => {
    'id': base64Encode(id),
    'key': base64Encode(key),
    'device': device,
    'name': name,
    'address': ?address,
  };

  factory DevicePairing.fromJson(Object? value) {
    final json = value as Map;
    return DevicePairing(
      id: base64Decode(json['id'] as String),
      key: base64Decode(json['key'] as String),
      device: json['device'] as String,
      name: json['name'] as String,
      address: json['address'] as String?,
    );
  }
}

/// One piece of text in the system's secure storage.
abstract interface class SecretText {
  Future<String?> read();
  Future<void> write(String value);
}

/// Shares the storage that signing out of Plex clears, so that also forgets
/// every paired device.
class KeychainPairings implements SecretText {
  const KeychainPairings([this.storage = const FlutterSecureStorage()]);

  final FlutterSecureStorage storage;
  static const _key = 'devices.pairings';
  static const _android = AndroidOptions(resetOnError: false);
  static const _macos = MacOsOptions(usesDataProtectionKeychain: false);

  @override
  Future<String?> read() =>
      storage.read(key: _key, aOptions: _android, mOptions: _macos);

  @override
  Future<void> write(String value) => storage.write(
    key: _key,
    value: value,
    aOptions: _android,
    mOptions: _macos,
  );
}

/// This installation's paired devices. Reads storage each time, because signing
/// out clears it from outside.
class DevicePairings {
  DevicePairings(this._storage);

  final SecretText _storage;
  Future<void> _changes = Future.value();

  Future<List<DevicePairing>> all() async => (await _read()).pairings;

  /// A random name for this installation, made when first needed.
  Future<String> self() async {
    late String self;
    await _change((saved) {
      self = saved.self;
      return saved;
    });
    return self;
  }

  /// The fingerprint of the last lineup this TV took from a computer.
  Future<String?> receivedLineup() async => (await _read()).received;

  Future<void> save(DevicePairing pairing) => _change(
    (saved) => (
      self: saved.self,
      received: saved.received,
      pairings: [
        for (final other in saved.pairings)
          if (other.device != pairing.device) other,
        pairing,
      ],
    ),
  );

  Future<void> forget(DevicePairing pairing) => _change(
    (saved) => (
      self: saved.self,
      received: saved.received,
      pairings: [
        for (final other in saved.pairings)
          if (other.device != pairing.device) other,
      ],
    ),
  );

  Future<void> saveReceivedLineup(String fingerprint) => _change(
    (saved) =>
        (self: saved.self, received: fingerprint, pairings: saved.pairings),
  );

  /// A storage failure reaches the caller, so it is never mistaken for having
  /// no paired devices and then written over.
  Future<_Saved> _read() async {
    final text = await _storage.read();
    try {
      final json = jsonDecode(text!) as Map;
      return (
        self: json['self'] as String,
        received: json['received'] as String?,
        pairings: [
          for (final pairing in json['pairings'] as List)
            DevicePairing.fromJson(pairing),
        ],
      );
    } catch (_) {
      // Nothing saved yet, or damaged: the person pairs again.
      return (
        self: base64Encode(randomBytes(pairingIdLength)),
        received: null,
        pairings: const <DevicePairing>[],
      );
    }
  }

  Future<void> _change(_Saved Function(_Saved saved) change) {
    final next = _changes.then((_) async {
      final saved = change(await _read());
      await _storage.write(
        jsonEncode({
          'self': saved.self,
          'received': ?saved.received,
          'pairings': saved.pairings,
        }),
      );
    });
    _changes = next.then<void>((_) {}, onError: (_) {});
    return next;
  }
}

typedef _Saved = ({
  String self,
  String? received,
  List<DevicePairing> pairings,
});
