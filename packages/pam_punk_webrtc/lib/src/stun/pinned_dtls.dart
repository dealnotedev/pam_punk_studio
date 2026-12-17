// Portions ported from pion/dtls v3.1.16 flight3handler.go and flight5handler.go.
// SPDX-FileCopyrightText: 2026 The Pion community <https://pion.ly>
// SPDX-License-Identifier: MIT

import 'dart:async';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';

import '../dtls/handshake.dart';
import '../dtls/identity.dart';
import '../dtls/records.dart';
import '../ice/transport.dart';
import 'connection.dart';
import 'message.dart';

/// A DTLS 1.2 dialer for a P-256 server. The exact certificate
/// digest and host must be provisioned over a trusted, independent channel.
/// Re-provision the pin when the server rotates its certificate.
final class PinnedStunDtls {
  PinnedStunDtls({required String host, required String sha256Hex})
    : host = host.toLowerCase(),
      _digest = _parse(sha256Hex),
      _verify = null;

  /// Delegate certificate path and host authentication to the application.
  /// The callback must authenticate the leaf for [host] against trusted
  /// material. The server-supplied chain alone establishes no trust.
  PinnedStunDtls.withVerifier({
    required String host,
    required bool Function(String host, List<Uint8List> chain) this._verify,
  }) : host = host.toLowerCase(),
       _digest = null;

  final String host;
  final Uint8List? _digest;
  final bool Function(String, List<Uint8List>)? _verify;

  Uint8List _authenticate(List<Uint8List> chain) {
    if (_digest != null) return _digest;
    if (!_verify!(host, List.unmodifiable(chain))) {
      throw const HandshakeException('Untrusted DTLS server certificate chain');
    }
    return Uint8List.fromList(sha256.convert(chain.first).bytes);
  }

  static Uint8List _parse(String hex) {
    if (!RegExp(r'^[0-9a-fA-F]{64}$').hasMatch(hex)) {
      throw ArgumentError('Expected a SHA-256 certificate pin');
    }
    return Uint8List.fromList([
      for (var i = 0; i < 64; i += 2)
        int.parse(hex.substring(i, i + 2), radix: 16),
    ]);
  }

  Future<StunDtlsTransport> connect(StunDtlsRequest request) async {
    if (request.uri.host != host ||
        request.uri.scheme != 'turns' ||
        request.uri.transport != 'udp') {
      throw const HandshakeException(
        'DTLS server does not match the configured host',
      );
    }
    final peer =
        request.serverAddress ??
        (await InternetAddress.lookup(
          host,
          type: request.bindAddress?.type ?? InternetAddressType.any,
        ).timeout(request.timeout)).first;
    final ip =
        request.bindAddress ??
        (peer.type == InternetAddressType.IPv4
            ? InternetAddress.anyIPv4
            : InternetAddress.anyIPv6);
    final socket = await UdpTransport.bind(ip);
    final session = _Session(
      socket,
      (address: peer, port: request.uri.port),
      host,
      _authenticate,
    );
    return session.open(request);
  }
}

enum _Phase { hello, certificate, key, done, finished, ready }

final class _Session implements StunDtlsTransport {
  _Session(
    this._socket,
    this.remote,
    this.verifiedServerName,
    this._authenticate,
  ) : local = (address: _socket.address, port: _socket.port);

  @override
  final StunAddress remote, local;
  @override
  final String verifiedServerName;
  @override
  Stream<Uint8List> get packets => _packets.stream;
  final _packets = StreamController<Uint8List>();
  final UdpTransport _socket;
  final Uint8List Function(List<Uint8List>) _authenticate;
  late Uint8List _pin;
  final _opened = Completer<StunDtlsTransport>();
  final _history = BytesBuilder();
  final _decoder = ServerFlightDecoder();
  final _rng = Random.secure();
  late final _random = Uint8List.fromList(
    List.generate(32, (_) => _rng.nextInt(256)),
  );
  late Uint8List _serverRandom, _certificate, _peerKey;
  late Uint8List _flight, _finished, _expected;
  RecordCipher? _outgoing, _incoming;
  int _tx = 0, _rx = 0, _sequence = 0;
  var _phase = _Phase.hello;
  bool _closed = false, _changed = false;
  Timer? _retry;
  Duration _rto = const Duration(milliseconds: 500);

  Future<StunDtlsTransport> open(StunDtlsRequest request) async {
    _socket.listen(_receive, _fail);
    unawaited(
      request.cancelled.then((_) {
        if (!_opened.isCompleted) {
          _fail(const SocketException('DTLS handshake cancelled'));
        }
      }),
    );
    try {
      _hello(const []);
      return await _opened.future.timeout(request.timeout);
    } catch (_) {
      await close();
      rethrow;
    }
  }

  void _send(Uint8List record) =>
      _socket.send(record, remote.address, remote.port);

  void _hello(List<int> cookie) {
    _history.clear();
    final name = verifiedServerName.codeUnits;
    final extensions = <int>[
      if (InternetAddress.tryParse(verifiedServerName) == null) ...[
        0,
        0,
        ...vector16(vector16([0, ...vector16(name)])),
      ],
      0, 10, 0, 4, 0, 2, ...u16(p256),
      0, 11, 0, 2, 1, 0,
      0, 13, 0, 4, 0, 2, ...u16(ecdsaSha256),
      0, 23, 0, 0, // extended_master_secret
      255, 1, 0, 1, 0, // renegotiation_info
    ];
    _flight = handshake(1, _tx++, [
      ...u16(dtls12),
      ..._random,
      0,
      cookie.length,
      ...cookie,
      ...vector16(u16(suite)),
      1,
      0,
      ...vector16(extensions),
    ]);
    _history.add(_flight);
    _sendFlight();
  }

  void _sendFlight() {
    _retry?.cancel();
    _send(plainRecord(22, _sequence++, _flight));
    if (_phase == _Phase.finished) {
      _send(plainRecord(20, _sequence++, Uint8List.fromList([1])));
      _send(_outgoing!.seal(22, _finished));
    }
    _retry = Timer(_rto, () {
      if (_closed || _opened.isCompleted) return;
      if (_rto < const Duration(seconds: 4)) _rto *= 2;
      try {
        _sendFlight();
      } catch (e) {
        _fail(e);
      }
    });
  }

  void _receive(Uint8List data, InternetAddress ip, int port) {
    if (_closed || ip != remote.address || port != remote.port) return;
    try {
      for (final r in records(data, client: true)) {
        if (_closed) return;
        if (r.epoch == 0 && !_changed && _phase != _Phase.ready) {
          if (r.type == 20 &&
              _phase == _Phase.finished &&
              r.body.length == 1 &&
              r.body.first == 1) {
            _changed = true;
          } else if (r.type == 22) {
            for (final msg in _decoder.messages(r.body)) {
              _handshake(msg.type, msg.body);
            }
          } else if (r.type == 21) {
            throw const HandshakeException('DTLS server alert');
          }
        } else if (r.epoch == 1 && _changed) {
          final clear = _incoming!.open(r);
          if (clear == null) continue;
          if (r.type == 21) {
            _fail(const SocketException.closed());
          } else if (_phase == _Phase.finished && r.type == 22) {
            if (clear.length != _expected.length) {
              throw const HandshakeException('Malformed DTLS Finished');
            }
            var difference = 0;
            for (var i = 0; i < clear.length; i++) {
              difference |= clear[i] ^ _expected[i];
            }
            if (difference != 0) {
              throw const HandshakeException('Invalid DTLS Finished');
            }
            _phase = _Phase.ready;
            _retry?.cancel();
            _history.clear();
            _opened.complete(this);
          } else if (r.type == 23 && _phase == _Phase.ready) {
            _packets.add(clear);
          }
        }
      }
    } on FormatException catch (error) {
      _fail(HandshakeException(error.message));
    } catch (error) {
      _fail(error);
    }
  }

  void _handshake(int type, Uint8List body) {
    final r = Reader(body);
    if (_phase == _Phase.hello && type == 3 && _rx == 0) {
      if (![0xfeff, dtls12].contains(r.short())) {
        throw const FormatException('DTLS cookie version');
      }
      final cookie = r.vector8();
      r.finish();
      _rx++;
      _hello(cookie);
      return;
    }
    _history.add(handshake(type, _rx++, body));
    switch ((_phase, type)) {
      case (_Phase.hello, 2):
        if (r.short() != dtls12) {
          throw const FormatException('Expected DTLS 1.2');
        }
        _serverRandom = r.take(32);
        if (r.vector8().length > 32 || r.short() != suite || r.byte() != 0) {
          throw const FormatException('Unsupported DTLS cipher or compression');
        }
        final options = Reader(r.vector16());
        final seen = <int>{};
        while (!options.done) {
          final id = options.short();
          final value = options.vector16();
          if (!seen.add(id) || (id == 23 && value.isNotEmpty)) {
            throw const FormatException('Invalid DTLS extension');
          }
        }
        if (!seen.contains(23)) {
          throw const FormatException('Missing extended master secret');
        }
        _phase = _Phase.certificate;
      case (_Phase.certificate, 11):
        final chain = Reader(r.vector24());
        final certs = <Uint8List>[];
        while (!chain.done) {
          final cert = chain.vector24();
          if (cert.isEmpty || cert.length > 8192 || certs.length >= 8) {
            throw const FormatException('Invalid server certificate chain');
          }
          certs.add(Uint8List.fromList(cert).asUnmodifiableView());
        }
        r.finish();
        if (certs.isEmpty) {
          throw const FormatException('Empty DTLS certificate chain');
        }
        _certificate = certs.first;
        _pin = _authenticate(certs);
        _phase = _Phase.key;
      case (_Phase.key, 12):
        if (r.byte() != 3 || r.short() != p256) {
          throw const FormatException('Expected ECDHE P-256');
        }
        _peerKey = r.vector8();
        if (_peerKey.length != 65 || r.short() != ecdsaSha256) {
          throw const FormatException('Expected ECDSA/SHA-256');
        }
        DtlsIdentity.verifyPeer(
          certificate: _certificate,
          fingerprint: _pin,
          selfSigned: false,
          message: Uint8List.fromList([
            ..._random,
            ..._serverRandom,
            ...body.take(69),
          ]),
          signature: r.vector16(),
        );
        _phase = _Phase.done;
      case (_Phase.done, 14):
        r.finish();
        _keyExchange();
      default:
        throw const FormatException('Unexpected DTLS server flight');
    }
    r.finish();
  }

  void _keyExchange() {
    final key = EphemeralKey();
    _flight = handshake(16, _tx++, [65, ...key.publicKey]);
    _history.add(_flight);
    final shared = key.sharedSecret(_peerKey);
    final master = prf(
      shared,
      'extended master secret',
      sha256.convert(_history.toBytes()).bytes,
      48,
    );
    shared.fillRange(0, shared.length, 0);
    final block = prf(master, 'key expansion', [
      ..._serverRandom,
      ..._random,
    ], 40);
    _outgoing = RecordCipher(block.sublist(0, 16), block.sublist(32, 36));
    _incoming = RecordCipher(block.sublist(16, 32), block.sublist(36));
    block.fillRange(0, block.length, 0);
    Uint8List finished(String role, int sequence) => handshake(
      20,
      sequence,
      prf(
        master,
        '$role finished',
        sha256.convert(_history.toBytes()).bytes,
        12,
      ),
    );
    _finished = finished('client', _tx++);
    _history.add(_finished);
    _expected = finished('server', _rx);
    master.fillRange(0, master.length, 0);
    _phase = _Phase.finished;
    _rto = const Duration(milliseconds: 500);
    _sendFlight();
  }

  void _fail(Object error) {
    if (_closed) return;
    if (!_opened.isCompleted) {
      _opened.completeError(error);
    } else if (_phase == _Phase.ready) {
      _packets.addError(error);
    }
    unawaited(close());
  }

  @override
  void send(Uint8List bytes) {
    if (_closed || _phase != _Phase.ready) throw const SocketException.closed();
    _send(_outgoing!.seal(23, bytes));
  }

  @override
  Future<void> close() async {
    if (_closed) return;
    _closed = true;
    _retry?.cancel();
    _history.clear();
    _incoming?.dispose();
    _outgoing?.dispose();
    unawaited(_packets.close());
    await _socket.close();
  }
}
