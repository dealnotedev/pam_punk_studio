// Portions ported from pion/dtls v3.1.16.
// SPDX-FileCopyrightText: 2026 The Pion community <https://pion.ly>
// SPDX-License-Identifier: MIT

import 'dart:async';
import 'dart:collection';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:cipherlib/cipherlib.dart' show AES, AuthenticationException;
import 'package:crypto/crypto.dart';

import 'credentials.dart';
import 'curves.dart';
import 'handshake.dart' show Reader, handshake, u16, u24, vector16, vector24;
import 'records.dart';

part 'config.dart';
part 'fragments.dart';
part 'hello.dart';
part 'state.dart';
part 'state_codec.dart';
part 'flights.dart';

Uint8List _freeze(List<int> b) => Uint8List.fromList(b).asUnmodifiableView();
bool _equal(List<int> a, List<int> b) {
  if (a.length != b.length) return false;
  var diff = 0;
  for (var i = 0; i < a.length; i++) {
    diff |= a[i] ^ b[i];
  }
  return diff == 0;
}

final _rng = Random.secure();
Uint8List _random(int count) =>
    Uint8List.fromList(List.generate(count, (_) => _rng.nextInt(256)));

Uint8List _helloRandom(DtlsConfig config) {
  final entropy = config.helloRandomBytesGenerator?.call() ?? _random(28);
  if (entropy.length != 28) {
    throw StateError('Expected 28 bytes of DTLS hello randomness');
  }
  final bytes = Uint8List(32)..setAll(4, entropy);
  ByteData.sublistView(bytes)
      .setUint32(0, DateTime.now().millisecondsSinceEpoch ~/ 1000);
  return bytes;
}

enum _Phase {
  hello,
  serverCertificate,
  serverKey,
  requestOrDone,
  done,
  clientCertificate,
  clientKey,
  verify,
  finished,
  ready,
  closed,
}

/// A single DTLS 1.2 association. Pass complete datagrams to [receive].
/// The callbacks are synchronous. Use [connected] to await the handshake.
@pragma('vm:isolate-unsendable')
final class DtlsConnection {
  DtlsConnection({
    required this.isClient,
    required this.config,
    required this.transmit,
    this.onData,
    this.onConnected,
    this.onClosed,
    this.onError,
  }) {
    _connected.future.ignore();
    config.validate(isClient: isClient);
  }

  final bool isClient;
  final DtlsConfig config;
  final void Function(Uint8List) transmit;
  final void Function(Uint8List)? onData;
  final void Function()? onConnected, onClosed;
  final void Function(Object)? onError;

  final _connected = Completer<void>();
  Future<void> get connected => _connected.future;
  bool get isConnected => _phase == _Phase.ready;
  bool get isClosed => _phase == _Phase.closed;
  bool get resumed => _resumed;
  bool get extendedMasterSecret => _ems;
  DtlsSuite? get cipherSuite => isConnected ? _suite : null;
  String get negotiatedProtocol => _protocol;
  String get serverName => _name;
  int? get selectedSrtpProfile => _profile;
  Uint8List get remoteSrtpMasterKeyIdentifier => _mki;
  Uint8List? get localConnectionId => _localCid;
  Uint8List? get remoteConnectionId => _remoteCid;
  List<Uint8List> get peerCertificates => _peer;
  Uint8List get peerIdentity => _hint;
  Uint8List get sessionId => _sessionId;
  int? get namedGroup => _group;

  _Phase _phase = _Phase.hello;
  late DtlsSuite _suite;
  bool _started = false,
      _resumed = false,
      _ems = false,
      _changed = false,
      _lastSender = false;
  late Uint8List _clientRandom, _serverRandom;
  Uint8List? _pskHash;
  Uint8List? _localCid, _remoteCid, _master, _peerKey, _lastFinished;
  Uint8List _sessionId = _freeze([]), _hint = _freeze([]), _mki = _freeze([]);
  Uint8List _cookie = Uint8List(0);
  List<Uint8List> _peer = const [];
  DtlsCredentials? _credentials;
  DtlsKeyExchange? _key;
  int? _group, _signature, _profile;
  String _protocol = '', _name = '';
  bool _clientCertRequested = false;
  RecordCipher? _incoming, _outgoing;
  int _tx = 0, _sequence = 0;
  final _rx = _Reassembly();
  final _history = BytesBuilder(copy: false);
  final _pending = <DtlsRecord>[];
  final _early = <Uint8List>[];
  final _queue = Queue<Uint8List>();
  bool _busy = false;
  Timer? _retry, _deadline;
  late Duration _rto;
  final _flight = <({int type, bool encrypted, Uint8List payload})>[];

  void start() {
    if (_started || isClosed) return;
    _started = true;
    _deadline = Timer(
      config.handshakeTimeout,
      () => _fail(TimeoutException('DTLS handshake timed out')),
    );
    if (isClient) {
      try {
        _name = config.serverName;
        _clientRandom = _helloRandom(config);
        _localCid = _newCid();
        final cached = config._lookup('client');
        if (cached != null && _trusted(cached)) _sessionId = cached.id;
        _clientHello();
      } catch (e) {
        _fail(e);
        if (onError == null) rethrow;
      }
    }
  }

  /// Returns true for a fresh authenticated record with a new highest
  /// sequence number. A CID router can use this to update the remote address.
  bool receive(Uint8List datagram) {
    if (isClosed) return false;
    if (!_started) start();
    if (_busy) {
      _queue.add(Uint8List.fromList(datagram));
      return false;
    }
    _busy = true;
    var fresh = false;
    try {
      fresh = _receive(datagram);
      while (_queue.isNotEmpty && !isClosed) {
        _receive(_queue.removeFirst());
      }
    } catch (e) {
      _fail(e, alert: e is HandshakeException ? 42 : 40);
      if (onError == null) rethrow;
    } finally {
      _busy = false;
    }
    return fresh;
  }

  bool _receive(Uint8List datagram) {
    var fresh = false;
    for (final record in records(
      datagram,
      client: isClient,
      connectionId: _localCid,
    )) {
      if (isClosed) break;
      if (record.epoch == 1) {
        if (!_changed || _incoming == null) {
          if (_pending.length < 16) {
            _pending.add((
              type: record.type,
              epoch: record.epoch,
              sequence: record.sequence,
              body: Uint8List.fromList(record.body),
            ));
          }
        } else {
          fresh = _decrypt(record) || fresh;
        }
      } else if (record.epoch == 0 && !isConnected) {
        switch (record.type) {
          case 22:
            _handshakes(record.body, false);
          case 20:
            if (record.body.length != 1 || record.body[0] != 1) {
              throw const FormatException('Invalid ChangeCipherSpec');
            }
            _changed = true;
          case 23:
            throw const FormatException('Unencrypted DTLS application data');
          case 21:
            if (!_changed) _alert(record.body);
        }
      }
      if (_changed && _incoming != null && _pending.isNotEmpty) {
        final queued = _pending.toList()
          ..sort((a, b) => a.sequence.compareTo(b.sequence));
        _pending.clear();
        for (final p in queued) {
          if (!isClosed) _decrypt(p);
        }
      }
    }
    return fresh;
  }

  bool _decrypt(DtlsRecord record) {
    final previous = _incoming!.highestSequence;
    final clear = _incoming!.openRecord(record);
    if (clear == null) return false;
    switch (clear.type) {
      case 22:
        _handshakes(clear.body, true);
      case 21:
        _alert(clear.body);
      case 23:
        if (isConnected) {
          onData?.call(clear.body);
        } else if (_early.length < 16) {
          _early.add(clear.body);
        }
      default:
        throw const FormatException('Unexpected DTLS record');
    }
    return record.sequence > previous;
  }

  void _alert(Uint8List data) {
    if (data.length != 2) throw const FormatException('Malformed DTLS alert');
    if (data.last == 0) {
      close();
    } else if (data.first == 2) {
      _fail(HandshakeException('Fatal DTLS alert ${data.last}'));
    }
  }

  void _handshakes(Uint8List data, bool encrypted) {
    final r = Reader(data);
    while (!r.done && !isClosed) {
      final type = r.byte(), length = r.uint24(), seq = r.short();
      final offset = r.uint24(), bytes = r.vector24();
      if (offset + bytes.length > length ||
          (length > 0 && bytes.isEmpty) ||
          encrypted != (type == 20)) {
        throw const FormatException('Invalid DTLS handshake fragment or epoch');
      }
      if (seq < _rx.next) {
        if (isConnected) {
          if (_lastSender &&
              encrypted &&
              seq == _rx.next - 1 &&
              _lastFinished != null &&
              _equal(bytes, _lastFinished!)) {
            _sendFlight();
          }
        } else if (seq == _rx.next - 1 &&
            offset == 0 &&
            (type == 1 || type == 3 || type == 14)) {
          _sendFlight();
        }
        continue;
      }
      if (isConnected) continue;
      _rx.add(type, seq, length, offset, bytes);
      while (!isClosed && !isConnected) {
        final complete = _rx.pop();
        if (complete == null) break;
        _accept(
          complete.type,
          complete.bytes,
          handshake(complete.type, _rx.next - 1, complete.bytes),
        );
      }
    }
  }

  void _begin() {
    _retry?.cancel();
    _flight.clear();
    _rto = config.flightInterval;
  }

  void _message(int type, List<int> body) {
    final hook = switch (type) {
      1 => config.clientHelloHook,
      2 => config.serverHelloHook,
      13 => config.certificateRequestHook,
      _ => null,
    };
    final raw = handshake(
      type,
      _tx++,
      hook == null ? body : hook(Uint8List.fromList(body)),
    );
    if (type != 3) _history.add(raw);
    _flight.add((type: 22, encrypted: type == 20, payload: raw));
  }

  void _sendFlight() {
    if (_flight.isEmpty || isClosed) return;
    _retry?.cancel();
    if (!isConnected && !_lastSender) {
      _retry = Timer(_rto, () {
        if (isClosed || isConnected) return;
        if (config.backoff && _rto < const Duration(seconds: 60)) {
          _rto = Duration(microseconds: min(60000000, _rto.inMicroseconds * 2));
        }
        try {
          _sendFlight();
        } catch (e) {
          _fail(e);
        }
      });
    }
    for (final item in _flight.toList()) {
      final capacity = min(16384, config.mtu - 13);
      final fragments = item.type == 22 && !item.encrypted
          ? _fragment(item.payload, capacity)
          : [item.payload];
      for (final piece in fragments) {
        if (isClosed) return;
        transmit(
          item.encrypted
              ? _outgoing!.seal(item.type, piece)
              : plainRecord(item.type, _sequence++, piece),
        );
      }
    }
  }

  DtlsConnectionState get state {
    if (!isConnected) throw StateError('DTLS is not connected');
    return DtlsConnectionState._(this);
  }

  DtlsHandover detach() {
    if (!isConnected || _busy) {
      throw StateError('DTLS must be connected and idle');
    }
    final state = DtlsHandover._(this);
    _shutdown(StateError('DTLS detached'), null);
    onClosed?.call();
    return state;
  }

  void send(Uint8List data) {
    if (!isConnected) throw StateError('DTLS is not connected');
    transmit(_outgoing!.seal(23, data));
  }

  /// RFC 5705 with the empty context supported by Pion.
  Uint8List exportKeyingMaterial(
    String label,
    int length, {
    List<int> context = const [],
  }) {
    if (!isConnected) throw StateError('DTLS is not connected');
    if (context.isNotEmpty) {
      throw UnsupportedError('Non-empty exporter context');
    }
    if (const {
      'client finished',
      'server finished',
      'master secret',
      'key expansion',
    }.contains(label)) {
      throw ArgumentError('Reserved TLS exporter label');
    }
    RangeError.checkValueInInterval(length, 0, 65535, 'length');
    return prf(
      _master!,
      label,
      [..._clientRandom, ..._serverRandom],
      length,
      hash: _suite.hash,
    );
  }

  void _fail(Object error, {int? alert}) {
    if (isClosed) return;
    _shutdown(error, alert);
    onError?.call(error);
    onClosed?.call();
  }

  void close() {
    if (isClosed) return;
    _shutdown(
      StateError('DTLS closed during handshake'),
      isConnected ? 0 : null,
    );
    onClosed?.call();
  }

  void _shutdown(Object error, int? alert) {
    final encrypted = isConnected || _flight.any((item) => item.encrypted);
    _phase = _Phase.closed;
    _deadline?.cancel();
    _retry?.cancel();
    if (alert != null) {
      try {
        final bytes = Uint8List.fromList([alert == 0 ? 1 : 2, alert]);
        transmit(
          encrypted
              ? _outgoing!.seal(21, bytes)
              : plainRecord(21, _sequence++, bytes),
        );
      } catch (_) {
        // A failed transport cannot deliver the final alert.
      }
    }
    if (!_connected.isCompleted) _connected.completeError(error);
    _incoming?.dispose();
    _outgoing?.dispose();
    _master?.fillRange(0, _master!.length, 0);
    _key?.dispose();
    _key = null;
    _history.clear();
    _flight.clear();
    _pending.clear();
    _early.clear();
    _queue.clear();
    _rx.clear();
  }
}
