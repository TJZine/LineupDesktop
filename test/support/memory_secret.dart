import 'package:lineup_desktop/devices/device_pairings.dart';

class MemorySecret implements SecretText {
  String? value;

  @override
  Future<String?> read() async => value;

  @override
  Future<void> write(String next) async => value = next;
}
