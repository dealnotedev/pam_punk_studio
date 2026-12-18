// Portions ported from pion/stun v4.0.1.
// SPDX-FileCopyrightText: 2026 The Pion community <https://pion.ly>
// SPDX-License-Identifier: MIT

import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:pam_punk_webrtc/stun.dart';
import 'package:test/test.dart';

Uint8List _hex(String s) => Uint8List.fromList([
  for (var i = 0; i < s.length; i += 2)
    int.parse(s.substring(i, i + 2), radix: 16),
]);

// RFC 5769 as used by pion/stun rfc5769_test.go. Padding here is nonzero.
const _password = 'VOkJxbRl1RmTxUk/WvJxBt';
const _id = 'b7e7a701bc34d686fa87dfae';
const _request =
    '000100582112a442$_id'
    '802200105354554e207465737420636c69656e74002400046e0001ff'
    '80290008932ff9b151263b36000600096576746a3a68367659202020'
    '000800149aeaa70cbfd8cb56781ef2b5b2d3f249c1b571a280280004e57a3bcf';

void main() {
  test('RFC 5769 Binding request preserves exact bytes and authenticates', () {
    final data = _hex(_request);
    final m = StunMessage.decode(data);
    data[0] = 255;
    expect(m.isBindingRequest, isTrue);
    expect(m.transactionId, _hex(_id));
    expect(m.username, 'evtj:h6vY');
    expect(m.software, 'STUN test client');
    expect(m.priority, 0x6e0001ff);
    expect(m.iceControlled, 0x932ff9b151263b36);
    expect(m.iceControlling, isNull);
    expect(m.checkFingerprint(), isTrue);
    expect(m.checkIntegrity(_password), isTrue);
    expect(m.checkIntegrity('bad'), isFalse);
    expect(m.bytes, _hex(_request));
    expect(() => m.bytes[0] = 1, throwsUnsupportedError);
    expect(() => m.transactionId[0] = 1, throwsUnsupportedError);
    expect(() => m.get(StunAttr.username)![0] = 1, throwsUnsupportedError);
    expect(() => m.attributes.clear(), throwsUnsupportedError);
  });

  test('RFC 5769 long-term key authenticates UTF-8 credentials', () {
    final data = _hex(
      '000100602112a44278ad3433c6ad72c029da412e'
      '00060012e3839ee38388e383aae38383e382afe382b90000'
      '0015001c662f2f3439396b39353464364f4c33346f4c39465354767936347341'
      '0014000b6578616d706c652e6f726700'
      '00080014f67024656dd64a3e02b8e0712e85c9a28ca89666',
    );
    final m = StunMessage.decode(data);
    expect(m.username, '\u30de\u30c8\u30ea\u30c3\u30af\u30b9');
    expect(m.realm, 'example.org');
    expect(m.nonce, 'f//499k954d6OL34oL9FSTvy64sA');
    final key = StunMessage.longTermKey(m.username!, m.realm!, 'TheMatrIX');
    expect(m.checkIntegrityKey(key), isTrue);
    final encoded = StunMessage(
      transactionId: m.transactionId,
      integrityKey: key,
      attributes: [
        StunAttribute.text(StunAttr.username, m.username!),
        StunAttribute.text(StunAttr.nonce, m.nonce!),
        StunAttribute.text(StunAttr.realm, m.realm!),
      ],
    );
    expect(encoded.bytes, data);
  });

  for (final (ip, header, addr, digest) in [
    (
      '192.0.2.1',
      '0101003c',
      '00080001a147e112a643',
      '2b91f599fd9e90c38c7489f92af9ba53f06be7d780280004c07d4c96',
    ),
    (
      '2001:db8:1234:5678:11:2233:4455:6677',
      '01010048',
      '00140002a1470113a9faa5d3f179bc25f4b5bed2b9d9',
      'a382954e4be67bf11784c97c8292c275bfe3ed4180280004c8fb0b4c',
    ),
  ]) {
    test('RFC 5769 XOR-MAPPED-ADDRESS for $ip', () {
      final packet = _hex(
        '${header}2112a442$_id'
        '8022000b7465737420766563746f72200020${addr}00080014$digest',
      );
      final m = StunMessage.decode(packet);
      expect(m.isBindingSuccess, isTrue);
      expect(m.checkFingerprint(), isTrue);
      expect(m.checkIntegrity(_password), isTrue);
      expect(m.xorMappedAddress, (address: InternetAddress(ip), port: 32853));
      final reply = StunMessage.decode(_hex(_request))
          .success(InternetAddress(ip), 32853, password: _password);
      expect(
        reply.get(StunAttr.xorMappedAddress),
        m.get(StunAttr.xorMappedAddress),
      );
      expect(reply.transactionId, m.transactionId);
      expect(reply.checkIntegrity(_password), isTrue);
      expect(reply.checkFingerprint(), isTrue);
    });
  }

  test('The class bits leave all 12 method bits intact', () {
    for (final method in [1, 3, 15, 16, 127, 128, 0xbee, 0xfff]) {
      for (final c in StunClass.values) {
        final message = StunMessage(method: method, messageClass: c);
        final decoded = StunMessage.decode(message.bytes);
        expect(decoded.messageClass, c);
        expect(decoded.method, method);
      }
    }
  });

  test('Signed nomination, 487 response and fingerprint coverage', () {
    final m = StunMessage.bindingRequest(
      username: 'local:peer',
      priority: 1234,
      iceControlling: -2,
      useCandidate: true,
      password: _password,
    );
    expect(m.iceControlling, -2);
    expect(m.useCandidate, isTrue);
    expect(m.iceControlled, isNull);
    final conflict = m.error(487, password: _password);
    expect(conflict.isBindingError, isTrue);
    expect(conflict.errorCode, 487);
    expect(conflict.errorReason, 'Role Conflict');
    expect(conflict.transactionId, m.transactionId);
    expect(conflict.checkIntegrity(_password), isTrue);
    final changed = Uint8List.fromList(m.bytes);
    changed.last ^= 1;
    expect(StunMessage.decode(changed).checkFingerprint(), isFalse);
    expect(StunMessage.decode(changed).checkIntegrity(_password), isTrue);
    changed[8] ^= 1;
    expect(StunMessage.decode(changed).checkIntegrity(_password), isFalse);
  });

  test('Comprehension-required unknown attributes generate a 420 list', () {
    final m = StunMessage(
      attributes: [
        StunAttribute(0xe001, []),
        StunAttribute(0x3001, [1]),
        StunAttribute(0x3001, [2]),
        StunAttribute(0x3002, []),
      ],
    );
    expect(m.unknownRequiredAttributes, [0x3001, 0x3002]);
    expect(m.error(420, password: 'example').unknownAttributes, [
      0x3001,
      0x3002,
    ]);
  });

  test(
    'Raw TURN attributes preserve distinct peers, binary data and SHA-256',
    () {
      final id = StunMessage.newTransactionId();
      final key = StunMessage.longTermKey(
        'user',
        'realm',
        'pwd',
        useSha256: true,
      );
      final m = StunMessage(
        method: StunMethod.createPermission,
        transactionId: id,
        useSha256: true,
        integrityKey: key,
        fingerprint: true,
        attributes: [
          for (final ip in ['192.0.2.1', '2001:db8::1'])
            StunAttribute.address(
              StunAttr.xorPeerAddress,
              InternetAddress(ip),
              3024,
              transactionId: id,
            ),
          StunAttribute(StunAttr.data, [0, 1, 2, 255, 7]),
        ],
      );
      expect(
        m.attributes.where((a) => a.type == StunAttr.xorPeerAddress),
        hasLength(2),
      );
      expect(m.address(StunAttr.xorPeerAddress)?.port, 3024);
      expect(m.get(StunAttr.data), [0, 1, 2, 255, 7]);
      expect(m.checkIntegrityKey(key, useSha256: true), isTrue);
      expect(m.checkIntegrityKey(key), isFalse);
      expect(
        m.checkIntegrityKey(utf8.encode('wrong'), useSha256: true),
        isFalse,
      );
      expect(m.checkFingerprint(), isTrue);
    },
  );

  test(
    'Malformed lengths, duplicate ICE fields and unauthenticated suffixes fail',
    () {
      final m = StunMessage.bindingRequest(
        username: 'user',
        password: 'pass',
        fingerprint: false,
      );
      for (var i = 0; i < m.bytes.length; i++) {
        expect(
          () => StunMessage.decode(m.bytes.sublist(0, i)),
          throwsFormatException,
        );
      }
      final appended = Uint8List.fromList([...m.bytes, 0, 0x25, 0, 0]);
      appended[3] += 4;
      for (final bytes in [
        appended,
        Uint8List.fromList(m.bytes)..[0] = 128,
        Uint8List.fromList(m.bytes)..[4] = 0,
        Uint8List.fromList(m.bytes)..[22] = 255,
        Uint8List.fromList(m.bytes)..[31] = 19,
        Uint8List.fromList(m.bytes)..[24] = 255,
        _hex('000100082112a442${_id}0020000400010101'),
        _hex('000100082112a442${_id}0025000000250000'),
        _hex('0001000c2112a442${_id}802800040000000000250000'),
      ]) {
        expect(() => StunMessage.decode(bytes), throwsFormatException);
      }
      expect(
        () => StunMessage.bindingRequest(iceControlled: 1, iceControlling: 2),
        throwsFormatException,
      );
    },
  );

  test('STUN and TURN URI profiles follow RFC 7064 and 7065', () {
    expect(
      StunUri.parse('stun:host.example').toString(),
      'stun:host.example:3478',
    );
    final secure = StunUri.parse('stuns:[2001:db8::1]');
    expect(secure.isSecure, isTrue);
    expect(secure.transport, 'tcp');
    expect(secure.port, 5349);
    expect(secure.host, '2001:db8::1');
    expect(StunUri.parse('turn:192.0.2.1:3000').transport, 'udp');
    expect(StunUri.parse('turns:example.org?transport=udp').transport, 'udp');
    for (final bad in [
      'https://a',
      'stun:',
      'stun:example.org:0',
      'stun://x',
      'turn:host:65536',
      'turn:user@host',
      'stun:[no]',
      'turn:a?transport=tcp&x',
      'stun:host?transport=udp',
      'turn:a?transport=unknown',
    ]) {
      expect(() => StunUri.parse(bad), throwsFormatException);
    }
  });
}
