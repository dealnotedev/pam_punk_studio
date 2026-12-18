// URI vectors ported from pion/stun v4.0.1 uri_test.go.
// SPDX-FileCopyrightText: 2026 The Pion community <https://pion.ly>
// SPDX-License-Identifier: MIT

import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:pam_punk_webrtc/stun.dart';
import 'package:test/test.dart';

void main() {
  test('opt-in Pion query parsing decodes escaped keys without relaxing endpoint validation', () {
    const encoded = 'turns:relay.example?&%74ransport=%75dp&transport=udp&';
    expect(StunUri.tryParse(encoded), isNull);
    expect(
      StunUri.parsePion(encoded).toString(),
      'turns:relay.example:5349?transport=udp',
    );
    expect(StunUri.parsePion('stun:example.org?').port, 3478);
    for (final bad in [
      'stun:example.org?transport=udp',
      'turn:127.1?transport=udp',
      'turn:host?transport=tcp&transport=udp',
      'turn:host?transport=%',
      'turn:host?transport=tcp%26transport=udp',
      'turn:host?Transport=TCP',
      'turn:host?transport=udp#secret',
      'turn:host:65536?transport=udp',
    ]) {
      expect(() => StunUri.parsePion(bad), throwsFormatException, reason: bad);
    }
  });

  test('Pion raw decoding respects declared TLV boundaries and preserves the full input', () {
    final request = StunMessage.bindingRequest(
      username: 'u',
      password: 'secret',
    );
    final extended = Uint8List.fromList([...request.bytes, 0, 0x25, 0, 0]);
    final raw = StunRawMessage.decodePion(extended);
    expect(raw.frameLength, request.bytes.length);
    expect(raw.bytes, extended);
    expect(raw.get(StunAttr.useCandidate), isNull);
    expect(raw.validate, throwsFormatException);
    expect(() => StunMessage.decode(extended), throwsFormatException);
    final reserved = request.bytes.sublist(0)..[0] |= 0xc0;
    expect(StunRawMessage.isMessage(reserved), isTrue);
    expect(StunMessage.isMessage(reserved), isFalse);
    final masked = StunRawMessage.decodePion(reserved);
    expect(masked.type, request.type);
    expect(masked.validate, throwsFormatException);
    expect(() => StunRawMessage.decode(reserved), throwsFormatException);
    final zero = StunRawMessage(method: 0);
    expect(StunRawMessage.decodePion(zero.bytes).type.value, 0);
    expect(
      () => StunRawMessage.decodePion(zero.bytes, strict: true),
      throwsFormatException,
    );
    final broken = extended.sublist(0)..[23] = 255;
    expect(() => StunRawMessage.decodePion(broken), throwsFormatException);
  });

  test('Pion v4.0.1 URI acceptance and serialization matrix', () {
    const valid = {
      'stun:google.de': 'stun:google.de:3478',
      'stun:google.de:1234': 'stun:google.de:1234',
      'stuns:google.de': 'stuns:google.de:5349',
      'stun:[::1]:123': 'stun:[::1]:123',
      'turn:google.de': 'turn:google.de:3478?transport=udp',
      'turns:google.de': 'turns:google.de:5349?transport=tcp',
      'turn:google.de?transport=udp': 'turn:google.de:3478?transport=udp',
      'turns:google.de?transport=tcp': 'turns:google.de:5349?transport=tcp',
    };
    for (final entry in valid.entries) {
      final uri = StunUri.parse(entry.key);
      expect(uri.toString(), entry.value);
      expect(uri.isSecure, uri.scheme.endsWith('s'));
      expect(uri.transport, uri.isSecure ? 'tcp' : 'udp');
    }
    for (final rejected in [
      '',
      ':::',
      'stun:[::1]:123:',
      'stun:[::1]:123a',
      'google.de',
      'stun:',
      'stun:google.de:abc',
      'stun:google.de?transport=udp',
      'stuns:google.de?transport=udp',
      'turn:google.de?trans=udp',
      'turns:google.de?trans=udp',
      'turns:google.de?transport=udp&another=1',
      'turn:google.de?transport=ip',
    ]) {
      expect(StunUri.tryParse(rejected), isNull, reason: rejected);
    }
  });

  test(
    'URI safety checks reject ambiguous hosts, port overflow and repeated keys',
    () {
      for (final rejected in [
        'stun:0x7f000001',
        'stun:0x7f.0.0.1',
        'stun:127.1',
        'stun:0177.0.0.1',
        'turns:relay.example?transport=udp&transport=tcp',
        'stuns:host:65536',
        'turn:user@host:3478',
        'turn:host:3478#fragment',
        'stun:host..',
      ]) {
        expect(StunUri.tryParse(rejected), isNull, reason: rejected);
      }
      expect(StunUri.parse('turns:RELAY.example.').host, 'relay.example.');
      expect(StunUri.parse('TURN:HOST?TRANSPORT=TCP').transport, 'tcp');
    },
  );

  test(
    'wire diagnostics identify a bad cookie or attribute without logging bytes',
    () {
      final badCookie = StunMessage().bytes.sublist(0)..[4] ^= 1;
      expect(
        () => StunMessage.decode(badCookie),
        throwsA(
          isA<StunDecodeException>()
              .having((e) => e.isInvalidCookie, 'cookie error', true)
              .having((e) => e.offset, 'offset', 4),
        ),
      );
      final raw = StunRawMessage(
        attributes: [
          StunAttribute(StunAttr.priority, [0]),
        ],
      );
      expect(
        raw.validate,
        throwsA(
          isA<StunDecodeException>()
              .having((e) => e.issue, 'issue', StunDecodeIssue.attribute)
              .having((e) => e.attributeType, 'type', StunAttr.priority)
              .having((e) => e.source, 'packet source', isNull),
        ),
      );
    },
  );

  test(
    'every message type round trips without losing class or method bits',
    () {
      for (var value = 0; value < 1 << 14; value++) {
        final type = StunMessageType.fromValue(value);
        expect(type.value, value);
        expect(StunMessageType(type.method, type.messageClass), type);
      }
      expect(() => StunMessageType.fromValue(0x4000), throwsRangeError);
      expect(StunMethod.name(0xfff), '0xfff');
      expect(StunAttr.name(StunAttr.iceControlling), 'ICE-CONTROLLING');
      expect(StunAttr.name(0xffff), '0xffff');
    },
  );

  test(
    'raw extension messages preserve padding, duplicates and unknown types',
    () {
      final a = StunAttribute(0x8123, [1, 2, 3]);
      final b = StunAttribute(0x8123, [4]);
      expect(a.optional, isTrue);
      expect(a.known, isFalse);
      final msg = StunRawMessage(method: 0, attributes: [a, b, a]);
      final data = msg.bytes.sublist(0)..[27] = 0x20;
      final raw = StunRawMessage.decode(
        Uint8List.fromList([...data, 1, 2]),
        allowTrailing: true,
      );
      expect(raw.bytes, data);
      expect(raw.get(a.type), a.value);
      expect(raw.getAll(a.type), [a.value, b.value, a.value]);
      expect(raw.validate, throwsFormatException);
      expect(
        raw.equivalentTo(
          StunRawMessage(
            method: 0,
            transactionId: raw.transactionId,
            attributes: [a, a, b],
          ),
        ),
        isTrue,
      );
      expect(
        raw.equivalentTo(
          StunRawMessage(
            method: 0,
            transactionId: raw.transactionId,
            attributes: [a, b, b],
          ),
        ),
        isFalse,
      );
      expect(() => raw.attributes.clear(), throwsUnsupportedError);
      expect(() => raw.get(a.type)![0] = 99, throwsUnsupportedError);
      expect(
        () => StunRawMessage.decode(data.sublist(0, data.length - 1)),
        throwsFormatException,
      );
      final repeated = StunRawMessage(
        attributes: [
          StunAttribute.username('one'),
          StunAttribute.username('two'),
        ],
      );
      expect(repeated.getAll(StunAttr.username), hasLength(2));
      expect(repeated.validate, throwsFormatException);
    },
  );

  test(
    'post-integrity data is hidden from raw readers and rejected by strict ICE',
    () {
      final message = StunRawMessage(
        attributes: [
          StunAttribute(StunAttr.messageIntegrity, Uint8List(20)),
          StunAttribute(StunAttr.useCandidate, []),
          StunAttribute(StunAttr.fingerprint, Uint8List(4)),
        ],
      );
      expect(message.get(StunAttr.useCandidate), isNull);
      expect(message.attributes, hasLength(2));
      expect(message.validate, throwsFormatException);
      expect(() => StunMessage.decode(message.bytes), throwsFormatException);
    },
  );

  test('typed text attributes count UTF-8 bytes, including a 513-byte ICE username', () {
    final name = '${"a" * 256}:${"b" * 256}';
    final message = StunMessage(
      attributes: [
        StunAttribute.username(name),
        StunAttribute.realm('realm'),
        StunAttribute.nonce('nonce'),
        StunAttribute.software('Dart'),
      ],
    );
    expect(message.username, name);
    expect(message.realm, 'realm');
    expect(message.nonce, 'nonce');
    expect(message.software, 'Dart');
    expect(() => StunAttribute.username('é' * 257), throwsFormatException);
    expect(() => StunAttribute.nonce('a' * 764), throwsFormatException);
    expect(
      () => StunAttribute.text(0x8001, 'é', maxBytes: 1),
      throwsFormatException,
    );
  });

  test('typed response addresses, draft XOR alias, binding extensions and checksum', () {
    final v6 = InternetAddress('2001:db8::5');
    final v4 = InternetAddress('192.0.2.5');
    final request = StunMessage.bindingRequest(
      password: 'key',
      attributes: [
        StunAttribute(StunAttr.padding, Uint8List(9)),
        StunAttribute.uint32(0xc001, 3),
      ],
    );
    expect(request.checkIntegrity('key'), isTrue);
    expect(request.checkFingerprint(), isTrue);
    expect(request.contains(StunAttr.padding), isTrue);
    expect(request.uint32(0xc001), 3);
    final reply = request.reply(
      attributes: [
        StunAttribute.mappedAddress(v4, 1),
        StunAttribute.alternateServer(v4, 2),
        StunAttribute.responseOrigin(v6, 3),
        StunAttribute.otherAddress(v6, 4),
        StunAttribute.xorMappedAddress(v6, 5, request.transactionId),
      ],
      integrityKey: StunMessage.shortTermKey('key'),
      fingerprint: true,
    );
    expect(reply.mappedAddress, (address: v4, port: 1));
    expect(reply.alternateServer, (address: v4, port: 2));
    expect(reply.responseOrigin, (address: v6, port: 3));
    expect(reply.otherAddress, (address: v6, port: 4));
    expect(reply.xorMappedAddress, (address: v6, port: 5));
    expect(
      reply.uint32(StunAttr.fingerprint),
      StunMessage.fingerprintValue(
        reply.bytes.sublist(0, reply.bytes.length - 8),
      ),
    );
    final alias = StunMessage(
      attributes: [
        StunAttribute.address(
          0x8020,
          v6,
          9,
          transactionId: request.transactionId,
        ),
      ],
      transactionId: request.transactionId,
    );
    expect(alias.xorMappedAddress, (address: v6, port: 9));
    final rejected = request.reply(
      attributes: [StunAttribute.error(StunErrorCode.roleConflict)],
    );
    expect(
      rejected.throwIfError,
      throwsA(
        isA<StunResponseException>()
            .having((e) => e.code, 'error code', 487)
            .having((e) => e.reason, 'reason', 'Role Conflict'),
      ),
    );
    reply.throwIfError();
  });

  test('URI credentials are out of band and never serialized', () {
    final uri = StunUri.parse('turns:[2001:db8::1]?transport=udp')
        .withCredentials('user', 'secret');
    expect(uri.username, 'user');
    expect(uri.password, 'secret');
    expect(uri.isTurn, isTrue);
    expect(uri.isSecure, isTrue);
    expect(uri.toString(), 'turns:[2001:db8::1]:5349?transport=udp');
    expect(StunUri.tryParse('turn:user:secret@host'), isNull);
    expect(StunUri.tryParse('stun:host:0'), isNull);
  });

  test('agent collects only earlier deadlines, supports reentry and unsolicited messages', () {
    final events = <StunEvent>[];
    final agent = StunAgent(handler: events.add);
    final now = DateTime.utc(2026, 1, 1);
    final first = StunMessage.bindingRequest();
    final second = StunMessage.bindingRequest();
    final id = first.transactionId.sublist(0);
    agent.start(id, now);
    id[0] ^= 1;
    expect(() => agent.start(first.transactionId, now), throwsStateError);
    expect(() => agent.start(Uint8List(11), now), throwsArgumentError);
    agent.start(second.transactionId, now.add(const Duration(minutes: 1)));
    agent.collect(now);
    expect(events, isEmpty);
    agent.collect(now.add(const Duration(microseconds: 1)));
    expect(events.single.transactionId, first.transactionId);
    expect(events.single.error, isA<TimeoutException>());
    agent.process(second);
    expect(events.last.message, same(second));
    agent.process(first);
    expect(events.last.message, same(first));
    expect(agent.pending, 0);
    agent.setHandler((event) {
      expect(agent.pending, 0);
      events.add(event);
    });
    agent.start(id, now);
    final reason = StateError('aborted');
    agent.stop(id, error: reason);
    expect(events.last.error, same(reason));
    expect(() => agent.stop(id), throwsStateError);
    agent.start(id, now);
    agent.close();
    expect(events.last.error, isA<StateError>());
    expect(() => agent.process(first), throwsStateError);
    expect(agent.close, throwsStateError);
  });
}
