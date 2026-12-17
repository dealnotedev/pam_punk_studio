import 'dart:io';

import 'configuration.dart';

/// Use one concrete socket per address on the same port. This keeps the local
/// interface explicit even where dart:io exposes only the wildcard address.
Future<Set<InternetAddress>> muxAddresses(
  InternetAddress address,
  Iterable<InternetAddress>? listenAddresses,
) async {
  bool matches(InternetAddress ip) =>
      isIceAddress(ip) &&
      (address == InternetAddress.anyIPv6 ||
          (address == InternetAddress.anyIPv4 && ip.type == address.type) ||
          ip == address);

  final wildcard =
      address == InternetAddress.anyIPv4 || address == InternetAddress.anyIPv6;
  final selected =
      listenAddresses?.toSet() ??
      (wildcard
          ? (await NetworkInterface.list(includeLoopback: true))
                .expand((network) => network.addresses)
                .where(matches)
                .toSet()
          : {address});
  if (selected.isEmpty || !selected.every(matches)) {
    throw ArgumentError('Expected usable local ICE mux addresses');
  }
  return selected;
}
