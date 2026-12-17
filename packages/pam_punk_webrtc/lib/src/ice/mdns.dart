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

/// One-shot mDNS queries for masked host candidates (RFC 6762 sections 5–6).
/// This socket only receives unicast replies to its ephemeral port. Resolved
/// addresses are hints and still require authenticated ICE checks.
final class IceMdnsResolver {
  IceMdnsResolver()
    : _destination = InternetAddress('224.0.0.251'),
      _port = 5353;

  /// Exercise the same packet and socket paths without sending LAN traffic.
  IceMdnsResolver.loopback(int port)
    : _destination = InternetAddress.loopbackIPv4,
      _port = RangeError.checkValueInInterval(port, 1, 65535);

  final InternetAddress _destination;
  final int _port;
  final _random = Random.secure();
  final _pending = <int, _Lookup>{};
  UdpTransport? _socket;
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
      final socket = await UdpTransport.bind(
        _destination.isLoopback ? _destination : InternetAddress.anyIPv4,
      );
      if (_closed) {
        await socket.close();
        return;
      }
      _socket = socket;
      socket.listen(_receive, (_) => unawaited(close()));
    } on SocketException {
      _cancel();
    } on UnsupportedError {
      _cancel();
    }
  }

  void _send(_Lookup query, {required bool qu}) {
    if (_closed || query.result.isCompleted) return;
    try {
      final label = query.name.split('.').first.codeUnits;
      final name = [label.length, ...label, 5, ...'local'.codeUnits, 0];
      for (final type in [_a, _aaaa]) {
        final packet = Uint8List(12 + name.length + 4)..setAll(12, name);
        ByteData.sublistView(packet)
          ..setUint16(0, query.id)
          ..setUint16(4, 1)
          ..setUint16(packet.length - 4, type)
          ..setUint16(packet.length - 2, qu ? _qu | _in : _in);
        _socket!.send(packet, _destination, _port);
      }
    } on SocketException {
      _finish(query);
    }
  }

  void _receive(Uint8List bytes, InternetAddress source, int port) {
    if (port != _port ||
        source.isLoopback != _destination.isLoopback ||
        !isIceAddress(source) ||
        bytes.length < 12 ||
        bytes.length > 4096) {
      return;
    }
    final data = ByteData.sublistView(bytes);
    final query = _pending[data.getUint16(0)];
    if (query == null) return;
    try {
      final answers = _Response(bytes, data).read(query.name);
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
    await _socket?.close();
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

final class _Response {
  _Response(this.bytes, this.data);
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
