import 'dart:convert';
import 'dart:typed_data';

import 'package:crypto/crypto.dart' show sha256;
import 'package:pam_punk_webrtc/src/dtls/identity.dart';
import 'package:test/test.dart';

Uint8List _digest(Uint8List bytes) =>
    Uint8List.fromList(sha256.convert(bytes).bytes);

void main() {
  final local = DtlsIdentity();
  final remote = DtlsIdentity();
  final transcript = Uint8List.fromList([1, 0, 0, 4, 0x80, 0, 2, 3]);
  final signature = remote.sign(transcript);

  void verify({
    Uint8List? certificate,
    Uint8List? fingerprint,
    Uint8List? message,
    Uint8List? proof,
  }) {
    final der = certificate ?? remote.certificate;
    DtlsIdentity.verifyPeer(
      certificate: der,
      fingerprint: fingerprint ?? _digest(der),
      message: message ?? transcript,
      signature: proof ?? signature,
    );
  }

  test('The SDP fingerprint pins a fresh, immutable signing identity', () {
    expect(local.fingerprint, isNot(remote.fingerprint));
    expect(
      remote.fingerprint,
      matches(RegExp(r'^([0-9A-F]{2}:){31}[0-9A-F]{2}$')),
    );
    expect(
      remote.fingerprint.replaceAll(':', '').toLowerCase(),
      sha256.convert(remote.certificate).toString(),
    );
    expect(() => remote.certificate[0] = 0, throwsUnsupportedError);
    expect(remote.sign(transcript), signature);
    verify();
  });

  test('An independently signed P-256 leaf and proof verify', () {
    // .NET CertificateRequest.CreateSelfSigned with a digitalSignature
    // extension, then ECDsa.SignData(transcript, SHA256, Rfc3279DerSequence).
    verify(
      certificate: base64Decode(
        'MIIBKTCB0aADAgECAgkA7gtXEbFu+FIwCgYIKoZIzj0EAwIwETEPMA0GA1UEAxMG'
        'V2ViUlRDMB4XDTI2MTIxNjEzNDAxNVoXDTI2MTIxODEzNDAxNVowETEPMA0GA1UE'
        'AxMGV2ViUlRDMFkwEwYHKoZIzj0CAQYIKoZIzj0DAQcDQgAEW6PKJVuOy1/WojCp'
        '/o93ppUB/zJAlt75sqBMseBMBet01+Pi94CbdywpRKw1bBHjbqMiZ0B/BVq4+f9f'
        'b8L3m6MSMBAwDgYDVR0PAQH/BAQDAgeAMAoGCCqGSM49BAMCA0cAMEQCIHYxJEhi'
        'pJxpMhR/VAku8JEf0XomKpZK2Bbv7E9sD/jvAiATIZeOcz2vo8vENEccDgHv+rGfc'
        'JwcSxp4MXLm9cA4rA==',
      ),
      fingerprint: base64Decode('22Ib52zpj6z5rh83VRJLd3vbWmFpCDwtRmdE8dFzPpo='),
      proof: base64Decode(
        'MEUCIQC9R7aLCKzYF/p3gc1YBC5poH1pzL1WQ6ooKI9LFgR6CQIgD3//acpSR9FC'
        '+FT0L0cLPBzEZQvC/j5ervnF8MSSIc4=',
      ),
    );
  });

  test('The SDP pin, certificate and signed transcript must all agree', () {
    expect(
      () => verify(fingerprint: _digest(local.certificate)),
      throwsFormatException,
    );
    expect(() => verify(fingerprint: Uint8List(31)), throwsFormatException);
    expect(() => verify(proof: local.sign(transcript)), throwsFormatException);
    final altered = Uint8List.fromList(transcript);
    altered.last ^= 1;
    expect(() => verify(message: altered), throwsFormatException);
    final damaged = Uint8List.fromList(remote.certificate);
    damaged.last ^= 1;
    expect(() => verify(certificate: damaged), throwsFormatException);
  });

  test('A matching fingerprint cannot bypass DER or curve checks', () {
    final der = remote.certificate;
    const p256Oid = [6, 8, 42, 134, 72, 206, 61, 3, 1, 7];
    final oidAt = String.fromCharCodes(der)
        .indexOf(String.fromCharCodes(p256Oid));
    expect(oidAt, greaterThan(0));
    final otherCurve = Uint8List.fromList(der);
    otherCurve[oidAt + p256Oid.length - 1] ^= 1;
    for (final bytes in [
      otherCurve,
      der.sublist(0, der.length - 1),
      Uint8List.fromList([...der, 0]),
      Uint8List.fromList([48, 128, 0, 0]),
      Uint8List.fromList([48, 129, 3, 48, 1, 0]),
      Uint8List.fromList([48, 130, 0]),
      Uint8List(8193),
    ]) {
      expect(() => verify(certificate: bytes), throwsFormatException);
    }
  });

  test('ECDSA signatures require exactly two positive, minimal integers', () {
    for (final bytes in [
      [...signature, 0],
      [48, 6, 2, 1, 0, 2, 1, 1],
      [48, 6, 2, 1, 128, 2, 1, 1],
      [48, 7, 2, 2, 0, 1, 2, 1, 1],
      [48, 3, 2, 1, 1],
    ]) {
      expect(
        () => verify(proof: Uint8List.fromList(bytes)),
        throwsFormatException,
      );
    }
  });

  test('Ephemeral P-256 agreement returns the same 32 bytes at both ends', () {
    final a = EphemeralKey();
    final b = EphemeralKey();
    expect(a.publicKey.length, 65);
    expect(a.publicKey.first, 4);
    expect(a.publicKey, isNot(b.publicKey));
    final secret = a.sharedSecret(b.publicKey);
    expect(secret.length, 32);
    expect(secret, b.sharedSecret(a.publicKey));
  });

  test('ECDH rejects malformed, out-of-field and off-curve points', () {
    final key = EphemeralKey();
    for (final bytes in [
      Uint8List(0),
      Uint8List(1),
      Uint8List(33)..first = 2,
      Uint8List(65)..first = 4,
      Uint8List(65)..first = 6,
      Uint8List(65)
        ..first = 4
        ..fillRange(1, 33, 255),
    ]) {
      expect(() => key.sharedSecret(bytes), throwsFormatException);
    }
  });
}
