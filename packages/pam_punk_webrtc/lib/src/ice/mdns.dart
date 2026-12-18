import 'dart:async';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'configuration.dart';
import 'transport.dart';

const _a = 1;
const _aaaa = 28;
const _in = 1;
const _qu = 0x8000;
const _maxAddresses = 4;
final _host = RegExp(
  r'^[a-z0-9](?:[a-z0-9-]{0,61}[a-z0-9])?\.local$',
  caseSensitive: false,
);

final _v4Group = InternetAddress('224.0.0.251');
final _v6Group = InternetAddress('ff02::fb');

typedef _Path = ({NetworkInterface network, List<InternetAddress> addresses});

/// Group by interface and address family. Multicast must leave through the
/// interface selected for ICE, even when the default route belongs to a VPN.
Future<List<_Path>> _paths(Set<InternetAddress>? allowed) async {
  final paths = <_Path>[];
  for (final network in await NetworkInterface.list()) {
    for (final type in [InternetAddressType.IPv4, InternetAddressType.IPv6]) {
      final addresses = network.addresses
          .where(
            (ip) =>
                ip.type == type &&
                !ip.isLoopback &&
                isIceAddress(ip) &&
                (allowed == null || allowed.contains(ip)),
          )
          .toSet()
          .toList();
      if (addresses.isNotEmpty) {
        paths.add((network: network, addresses: addresses));
      }
      if (paths.length == 32) return paths;
    }
  }
  return paths;
}

InternetAddress _multicastInterface(RawDatagramSocket socket, _Path path) {
  final address = path.addresses.first;
  if (address.type == InternetAddressType.IPv4) {
    socket.setRawOption(
      RawSocketOption(
        RawSocketOption.levelIPv4,
        RawSocketOption.IPv4MulticastInterface,
        address.rawAddress,
      ),
    );
    return _v4Group;
  }
  socket.setRawOption(
    RawSocketOption.fromInt(
      RawSocketOption.levelIPv6,
      RawSocketOption.IPv6MulticastInterface,
      path.network.index,
    ),
  );
  return _v6Group;
}

List<int> _wireName(String name) {
  final label = name.split('.').first.codeUnits;
  return [label.length, ...label, 5, ...'local'.codeUnits, 0];
}

/// One-shot mDNS queries for masked host candidates (RFC 6762 sections 5–6).
/// This socket only receives unicast replies to its ephemeral port. Resolved
/// addresses are hints and still require authenticated ICE checks.
final class IceMdnsResolver {
  IceMdnsResolver({Iterable<InternetAddress>? bindAddresses})
    : _allowed = bindAddresses?.toSet(),
      _loopback = null,
      _port = 5353;

  /// Exercise the same packet and socket paths without sending LAN traffic.
  IceMdnsResolver.loopback(int port, {bool ipv6 = false})
    : _allowed = null,
      _loopback = ipv6
          ? InternetAddress.loopbackIPv6
          : InternetAddress.loopbackIPv4,
      _port = RangeError.checkValueInInterval(port, 1, 65535);

  final Set<InternetAddress>? _allowed;
  final InternetAddress? _loopback;
  final int _port;
  final _random = Random.secure();
  final _pending = <int, _Lookup>{};
  final _sockets = <UdpTransport, InternetAddress>{};
  Future<void>? _opening;
  bool _closed = false;

  /// Missing records, unavailable multicast and cancellation are normal
  /// outcomes. ICE can still learn the route from an incoming binding check.
  Future<List<InternetAddress>> resolve(
    String hostname, {
    Duration timeout = const Duration(seconds: 2),
  }) {
    if (!_host.hasMatch(hostname)) {
      throw ArgumentError.value(hostname, 'hostname');
    }
    if (timeout <= Duration.zero) throw ArgumentError.value(timeout, 'timeout');
    if (_closed) return Future.value(const []);
    final name = hostname.toLowerCase();
    final existing = _pending.values.where((q) => q.name == name).firstOrNull;
    if (existing != null) {
      return existing.result.future.timeout(timeout, onTimeout: () => const []);
    }
    if (_pending.length >= 8) return Future.value(const []);
    var id = _random.nextInt(65536);
    while (_pending.containsKey(id)) {
      id = (id + 1) & 0xffff;
    }
    final query = _pending[id] = _Lookup(name, id);
    const maximum = Duration(seconds: 5);
    query.deadline = Timer(
      timeout < maximum ? timeout : maximum,
      () => _finish(query),
    );
    unawaited(_start(query));
    return query.result.future;
  }

  Future<void> _start(_Lookup query) async {
    await (_opening ??= _open());
    if (query.result.isCompleted) return;
    _send(query, qu: true);
    // Chromium can reject QU or multi-question queries. Like pion/mdns,
    // send separate plain IN questions as well. The ephemeral source port
    // still requests a unicast response under RFC 6762 section 6.7.
    if (!query.result.isCompleted) {
      query.retry = Timer(
        const Duration(seconds: 1),
        () => _send(query, qu: false),
      );
    }
  }

  Future<void> _open() async {
    try {
      if (_loopback != null) {
        await _openPath(_loopback, null);
      } else {
        final paths = await _paths(_allowed);
        await Future.wait([
          for (final path in paths) _openPath(path.addresses.first, path),
        ]);
      }
      if (_sockets.isEmpty) _cancel();
    } on SocketException {
      _cancel();
    } on UnsupportedError {
      _cancel();
    }
  }

  Future<void> _openPath(InternetAddress address, _Path? path) async {
    if (_closed) return;
    RawDatagramSocket? socket;
    try {
      socket = await RawDatagramSocket.bind(address, 0, reuseAddress: false);
      if (_closed) return;
      final destination = path == null
          ? address
          : _multicastInterface(socket, path);
      final transport = UdpTransport.wrap(socket);
      transport.listen(_receive, (_) {
        _sockets.remove(transport);
        unawaited(transport.close());
        if (_sockets.isEmpty) _cancel();
      });
      _sockets[transport] = destination;
      socket = null;
    } on SocketException {
      // Other interfaces may still be available.
    } on UnsupportedError {
      // Unsupported multicast options disable only this path.
    } finally {
      socket?.close();
    }
  }

  void _send(_Lookup query, {required bool qu}) {
    if (_closed || query.result.isCompleted) return;
    final name = _wireName(query.name);
    for (final type in [_a, _aaaa]) {
      final packet = Uint8List(12 + name.length + 4)..setAll(12, name);
      ByteData.sublistView(packet)
        ..setUint16(0, query.id)
        ..setUint16(4, 1)
        ..setUint16(packet.length - 4, type)
        ..setUint16(packet.length - 2, qu ? _qu | _in : _in);
      for (final entry in _sockets.entries) {
        try {
          entry.key.send(packet, entry.value, _port);
        } on SocketException {
          // Ignore a failed route and wait for replies from the others.
        }
      }
    }
  }

  void _receive(Uint8List bytes, InternetAddress source, int port) {
    if (port != _port ||
        source.isLoopback != (_loopback != null) ||
        (!isIceAddress(source) && !source.isLinkLocal) ||
        bytes.length < 12 ||
        bytes.length > 4096) {
      return;
    }
    final data = ByteData.sublistView(bytes);
    final query = _pending[data.getUint16(0)];
    if (query == null) return;
    try {
      final answers = _DnsPacket(bytes, data).read(query.name);
      if (answers.isEmpty) return;
      query.addresses.addAll(
        answers.take(_maxAddresses - query.addresses.length),
      );
      if (query.addresses.length == _maxAddresses ||
          query.addresses.map((ip) => ip.type).toSet().length == 2) {
        _finish(query);
      } else {
        // Allow separate A and AAAA replies without waiting the full timeout.
        query.settle ??= Timer(
          const Duration(milliseconds: 50),
          () => _finish(query),
        );
      }
    } on FormatException {
      // A malformed datagram must neither complete nor cancel the query.
    }
  }

  void _finish(_Lookup query, {bool cancel = false}) {
    _pending.remove(query.id);
    query.retry?.cancel();
    query.deadline.cancel();
    query.settle?.cancel();
    query.result.complete(
      cancel ? const [] : List.unmodifiable(query.addresses),
    );
  }

  void _cancel() {
    if (_closed) return;
    _closed = true;
    for (final query in _pending.values.toList()) {
      _finish(query, cancel: true);
    }
  }

  Future<void> close() async {
    _cancel();
    await _opening;
    await Future.wait([for (final socket in _sockets.keys) socket.close()]);
    _sockets.clear();
  }
}

/// Publishes only the host addresses selected for this ICE generation. No
/// probing, unsolicited announcements, reverse lookups or DNS-SD enumeration.
final class IceMdnsPublisher {
  IceMdnsPublisher._(Iterable<InternetAddress> addresses, String? hostname) {
    if (hostname != null && !_host.hasMatch(hostname)) {
      throw ArgumentError.value(hostname, 'hostname');
    }
    final random = Random.secure();
    for (final address in addresses) {
      if (address.isLoopback || !isIceAddress(address) || _names.length >= 32) {
        throw ArgumentError('Expected up to 32 non-loopback unicast addresses');
      }
      _names[address] = hostname?.toLowerCase() ?? _randomName(random);
    }
    if (_names.isEmpty) throw const SocketException('No mDNS host addresses');
  }

  // Pion uses a random version 4 UUID followed by the mDNS suffix.
  static String _randomName(Random random) {
    final bytes = List.generate(16, (_) => random.nextInt(256));
    bytes[6] = (bytes[6] & 0x0f) | 0x40;
    bytes[8] = (bytes[8] & 0x3f) | 0x80;
    final name = StringBuffer();
    for (final (i, byte) in bytes.indexed) {
      if (i == 4 || i == 6 || i == 8 || i == 10) name.write('-');
      name.write(byte.toRadixString(16).padLeft(2, '0'));
    }
    return '$name.local';
  }

  final _names = <InternetAddress, String>{};
  final _sockets = <UdpTransport>[];
  final _window = Stopwatch()..start();
  int _sent = 0;
  bool _ready = false;
  bool _closed = false;

  /// Every requested interface must be joined successfully before any
  /// candidate is signaled. A bind failure cannot reveal the numeric host.
  static Future<IceMdnsPublisher> bind(
    Iterable<InternetAddress> addresses, {
    String? hostname,
    Future<void>? cancelled,
  }) async {
    final publisher = IceMdnsPublisher._(addresses.toSet(), hostname);
    if (cancelled != null) unawaited(cancelled.then((_) => publisher.close()));
    try {
      final required = publisher._names.keys.toSet();
      final paths = await _paths(required);
      if (!paths
          .expand((path) => path.addresses)
          .toSet()
          .containsAll(required)) {
        throw const SocketException('An mDNS interface is unavailable');
      }
      for (final path in paths) {
        final bind = path.addresses.first.type == InternetAddressType.IPv4
            ? InternetAddress.anyIPv4
            : InternetAddress.anyIPv6;
        await publisher._open(bind, path.addresses, path);
      }
      if (publisher._closed) throw const SocketException.closed();
      publisher._ready = true;
      return publisher;
    } catch (error) {
      await publisher.close();
      if (error is UnsupportedError) {
        throw const SocketException('Multicast publication is unavailable');
      }
      rethrow;
    }
  }

  /// Exercise publication using synthetic records and no multicast traffic.
  static Future<IceMdnsPublisher> loopback(
    Iterable<InternetAddress> addresses, {
    String? hostname,
    bool ipv6 = false,
  }) async {
    final publisher = IceMdnsPublisher._(addresses.toSet(), hostname);
    await publisher._open(
      ipv6 ? InternetAddress.loopbackIPv6 : InternetAddress.loopbackIPv4,
      publisher._names.keys.toList(),
      null,
    );
    publisher._ready = true;
    return publisher;
  }

  int get port => _sockets.first.port;

  String nameFor(InternetAddress address) {
    if (_closed) throw const SocketException.closed();
    return _names[address] ??
        (throw const SocketException('Address not published'));
  }

  Future<void> _open(
    InternetAddress bind,
    List<InternetAddress> records,
    _Path? path,
  ) async {
    if (_closed) throw const SocketException.closed();
    final socket = await RawDatagramSocket.bind(
      bind,
      path == null ? 0 : 5353,
      reuseAddress: path != null,
      reusePort: path != null && !Platform.isWindows,
      ttl: 1,
    );
    if (_closed) {
      socket.close();
      throw const SocketException.closed();
    }
    final transport = UdpTransport.wrap(socket);
    _sockets.add(transport);
    InternetAddress? group;
    if (path != null) {
      group = _multicastInterface(socket, path);
      socket.joinMulticast(group, path.network);
    }
    transport.listen(
      (bytes, source, port) =>
          _respond(transport, group, records, bytes, source, port),
      (_) => unawaited(close()),
    );
  }

  void _respond(
    UdpTransport socket,
    InternetAddress? group,
    List<InternetAddress> records,
    Uint8List bytes,
    InternetAddress source,
    int port,
  ) {
    if (!_ready ||
        _closed ||
        port < 1024 ||
        source.isLoopback != (group == null) ||
        source.type != socket.address.type ||
        (!isIceAddress(source) && !source.isLinkLocal) ||
        bytes.length < 17 ||
        bytes.length > 512) {
      return;
    }
    if (_window.elapsed >= const Duration(seconds: 1)) {
      _window.reset();
      _sent = 0;
    }
    if (_sent >= 32) return;
    try {
      final data = ByteData.sublistView(bytes);
      final q = _DnsPacket(bytes, data).question();
      if (q == null) return;
      final matches = records
          .where(
            (ip) =>
                _names[ip] == q.name && (q.type == 255 || q.type == _type(ip)),
          )
          .take(_maxAddresses)
          .toList();
      if (matches.isEmpty) return;
      // RFC 6762 section 6.7 legacy clients use an ephemeral source port.
      // Echo their question and ID with a short TTL and no cache-flush bit.
      final legacy = group == null || port != 5353;
      final multicast = !legacy && !q.unicast;
      final name = _wireName(q.name);
      final response = Uint8List.fromList([
        if (legacy) ...bytes.take(2) else ...[0, 0],
        0x84,
        0,
        0,
        legacy ? 1 : 0,
        0,
        matches.length,
        0,
        0,
        0,
        0,
        if (legacy) ...bytes.skip(12),
        for (final ip in matches) ...[
          if (legacy) ...[0xc0, 12] else ...name,
          0,
          _type(ip),
          legacy ? 0 : 0x80,
          _in,
          0,
          0,
          0,
          legacy ? 10 : 120,
          0,
          ip.rawAddress.length,
          ...ip.rawAddress,
        ],
      ]);
      _sent++;
      socket.send(response, multicast ? group : source, port);
    } on FormatException {
      // Reject the entire question before disclosing any answer.
    } on SocketException {
      // A peer may disappear between question and response.
    }
  }

  static int _type(InternetAddress ip) =>
      ip.type == InternetAddressType.IPv4 ? _a : _aaaa;

  Future<void> close() async {
    _closed = true;
    await Future.wait([for (final socket in _sockets) socket.close()]);
    _sockets.clear();
  }
}

final class _Lookup {
  _Lookup(this.name, this.id);
  final String name;
  final int id;
  final result = Completer<List<InternetAddress>>();
  final addresses = <InternetAddress>{};
  late final Timer deadline;
  Timer? retry;
  Timer? settle;
}

final class _DnsPacket {
  _DnsPacket(this.bytes, this.data);
  final Uint8List bytes;
  final ByteData data;
  final _suffixes = <int, String>{};
  int offset = 12;

  int _take(int length) {
    final start = offset;
    offset += length;
    if (offset > bytes.length) {
      throw const FormatException('Truncated mDNS data');
    }
    return start;
  }

  int _word() => data.getUint16(_take(2));

  ({String name, int type, bool unicast})? question() {
    if (data.getUint16(2) != 0 ||
        data.getUint16(4) != 1 ||
        data.getUint32(6) != 0 ||
        data.getUint16(10) != 0) {
      return null;
    }
    final name = _name();
    final type = _word();
    final dnsClass = _word();
    if (offset != bytes.length ||
        !_host.hasMatch(name) ||
        (type != _a && type != _aaaa && type != 255) ||
        (dnsClass & 0x7fff) != _in) {
      return null;
    }
    return (name: name, type: type, unicast: dnsClass & _qu != 0);
  }

  /// Compression can only point to a suffix of an already decoded name.
  /// Never walk arbitrary pointers into headers, label data or cycles.
  String _name() {
    final labels = <(int, String)>[];
    String suffix;
    while (true) {
      final start = _take(1);
      final length = bytes[start];
      if (length == 0) {
        suffix = _suffixes[start] = '';
        break;
      }
      if (length >= 0xc0) {
        final target = ((length & 0x3f) << 8) | bytes[_take(1)];
        suffix =
            _suffixes[target] ??
            (throw const FormatException('Bad mDNS compression'));
        _suffixes[start] = suffix;
        break;
      }
      if (length > 63 || labels.length >= 127) {
        throw const FormatException('Bad mDNS label');
      }
      final pos = _take(length);
      final label = String.fromCharCodes(bytes, pos, offset);
      if (label.contains('.')) {
        throw const FormatException('Invalid mDNS label');
      }
      labels.add((start, label.toLowerCase()));
    }
    for (final (index, label) in labels.reversed) {
      suffix = suffix.isEmpty ? label : '$label.$suffix';
      if (suffix.length > 253) {
        throw const FormatException('Oversized mDNS name');
      }
      _suffixes[index] = suffix;
    }
    return suffix;
  }

  Set<InternetAddress> read(String hostname) {
    final questions = data.getUint16(4);
    final answers = data.getUint16(6);
    final total = answers + data.getUint16(8) + data.getUint16(10);
    // Only a complete authoritative response with no error is useful.
    if (data.getUint16(2) != 0x8400 ||
        questions > 1 ||
        answers == 0 ||
        total > 64) {
      return {};
    }
    if (questions == 1) {
      final name = _name();
      final type = _word();
      if (name != hostname ||
          (type != _a && type != _aaaa) ||
          (_word() & 0x7fff) != _in) {
        return {};
      }
    }
    final found = <InternetAddress>{};
    for (var i = 0; i < total; i++) {
      final name = _name();
      final type = _word();
      final dnsClass = _word() & 0x7fff;
      final ttl = data.getUint32(_take(4));
      final length = _word();
      final start = _take(length);
      if (i >= answers ||
          name != hostname ||
          dnsClass != _in ||
          ttl == 0 ||
          (type != _a && type != _aaaa)) {
        continue;
      }
      if (length != (type == _a ? 4 : 16)) {
        throw const FormatException('Bad mDNS address');
      }
      final ip = InternetAddress.fromRawAddress(bytes.sublist(start, offset));
      if (!ip.isLoopback && isIceAddress(ip) && found.length < _maxAddresses) {
        found.add(ip);
      }
    }
    if (offset != bytes.length) {
      throw const FormatException('Unexpected mDNS trailing data');
    }
    return found;
  }
}
