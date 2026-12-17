import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'certificate_reader.dart';
import 'credentials.dart';
import 'curve_tools.dart';

/// A restricted private-PKI verifier for DtlsConfig.verifyPeer.
///
/// Supply self-signed DER root CAs with distinct, nonempty names. The peer
/// supplies one ordered leaf-first path and may omit the root. Every issuer
/// name must exactly match its parent's DER subject. The eight-certificate
/// limit includes the root. Cross-signing, rollover within a path, revocation
/// checks, policy processing, external downloads and platform roots are outside
/// this profile. Rebuild the store and clear sessions when trust changes.
///
/// Certificates must be v3 with nonempty subject names and explicit key usage.
/// CAs require critical basic constraints. Leaves require a matching TLS
/// extended key usage. RSA keys must be at least 2048 bits. EC keys must
/// use P-256, P-384, P-521 or Ed25519.
/// Server identities use DNS/IP SANs only. Use ASCII DNS names (A-labels).
/// A wildcard matches one leftmost label beneath a multi-label private suffix.
/// Unsupported critical extensions and policy or name constraints fail closed.
final class DtlsTrustStore {
  DtlsTrustStore({required List<Uint8List> roots, DateTime Function()? clock})
    : _clock = clock ?? DateTime.now {
    if (roots.isEmpty || roots.length > 64) {
      throw ArgumentError('Provide between one and 64 private DTLS roots');
    }
    for (final der in roots) {
      final root = _Certificate.parse(der);
      if (root.subject != root.issuer || _roots.containsKey(root.subject)) {
        throw const FormatException('Expected unique self-issued DTLS roots');
      }
      root.requireAuthority(0);
      root.verifyIssuedBy(root);
      _roots[root.subject] = root;
    }
  }

  final DateTime Function() _clock;
  final _roots = <String, _Certificate>{};

  /// DER-encoded issuer names for DtlsConfig.certificateAuthorities.
  List<Uint8List> get certificateAuthorities => List.unmodifiable([
    for (final name in _roots.keys) base64.decode(name).asUnmodifiableView(),
  ]);

  /// Bind the authenticated server certificate to the configured host.
  bool verifyServer(String host, List<Uint8List> chain) =>
      _verify(chain, host: host);

  /// Authorize a TLS client under these private roots. The SNI value names
  /// the server. Applications requiring a specific client must additionally
  /// apply their own identity policy to the authenticated client certificate.
  bool verifyClient(String serverName, List<Uint8List> chain) => _verify(chain);

  bool _verify(List<Uint8List> chain, {String? host}) {
    if (chain.isEmpty || chain.length > DtlsCredentials.maxChainLength) {
      return false;
    }
    try {
      final path = chain.map(_Certificate.parse).toList();
      final last = path.last;
      if (last.issuer == last.subject) {
        final root = _roots[last.subject];
        if (root == null || !dtlsEqual(last.der, root.der)) return false;
        path.last = root;
      } else {
        final root = _roots[last.issuer];
        if (root == null || path.length == DtlsCredentials.maxChainLength) {
          return false;
        }
        path.add(root);
      }
      if (path.length < 2) return false;
      final now = _clock().toUtc();
      final names = <String>{};
      for (var i = 0; i < path.length; ++i) {
        final cert = path[i];
        if (!names.add(cert.subject) ||
            now.isBefore(cert.start) ||
            now.isAfter(cert.end) ||
            !cert.permits(server: host != null)) {
          return false;
        }
        if (i == 0) {
          if (cert.ca ||
              !cert.digitalSignature ||
              cert.signsCertificates ||
              cert.signsCrl ||
              cert.purposes == null) {
            return false;
          }
          if (host != null && !cert.matches(host)) return false;
        } else {
          cert.requireAuthority(i - 1);
        }
      }
      // Verify from the trusted root down. An untrusted intermediate never
      // gets to choose the key used to check the next certificate.
      for (var i = path.length - 1; i > 0; --i) {
        path[i - 1].verifyIssuedBy(path[i]);
      }
      return true;
    } on FormatException {
      return false;
    } on ArgumentError {
      return false;
    }
  }
}

final class _Certificate {
  _Certificate.parse(Uint8List bytes) {
    if (bytes.length > DtlsCredentials.maxCertificateSize) {
      throw const FormatException('Oversized DTLS certificate');
    }
    der = Uint8List.fromList(bytes).asUnmodifiableView();
    scheme = DtlsCredentials.certificateSignatureScheme(der);
    final envelope = DtlsDer.sequence(der);
    signed = envelope.read(0x30, encoded: true);
    envelope.read(0x30);
    signature = envelope.bits();
    envelope.finish();

    final tbs = DtlsDer.sequence(signed);
    final version = DtlsDer(tbs.read(0xa0));
    if (version.integer(1) != BigInt.two) {
      throw const FormatException('Expected a v3 certificate');
    }
    version.finish();
    tbs.integer(20);
    tbs.read(0x30);
    issuer = _name(tbs);
    final validity = DtlsDer(tbs.read(0x30));
    start = _time(validity);
    end = _time(validity);
    validity.finish();
    if (!start.isBefore(end)) {
      throw const FormatException('Invalid validity interval');
    }
    subject = _name(tbs);
    final spki = DtlsDer(tbs.read(0x30));
    spki.read(0x30); // AlgorithmIdentifier, validated by peerCertificateType
    final key = spki.bits();
    // Credentials validates key encoding, curve membership, and key type.
    final keyType = DtlsCredentials.peerCertificateType(der);
    if (keyType == 1) {
      if (DtlsDer.sequence(key).integer(1025).bitLength < 2048) {
        throw const FormatException(
          'Private PKI requires RSA keys of at least 2048 bits',
        );
      }
    } else if (key.length != 32 && key.length < 65) {
      throw const FormatException('Private PKI requires at least P-256');
    }
    final extensions = DtlsDer.sequence(tbs.read(0xa3));
    tbs.finish();
    final seen = <String>{};
    while (!extensions.done) {
      final extension = DtlsDer(extensions.read(0x30));
      final id = _oid(extension);
      if (!seen.add(base64.encode(id))) {
        throw const FormatException('Repeated certificate extension');
      }
      final critical = _flag(extension);
      final value = DtlsDer(extension.read(4));
      extension.finish();
      switch (id) {
        case [85, 29, 19]: // Basic constraints
          final constraints = DtlsDer(value.read(0x30));
          ca = _flag(constraints);
          if (ca && !critical) {
            throw const FormatException('Non-critical CA constraints');
          }
          if (ca && !constraints.done) {
            pathLength = constraints.integer(4, allowZero: true).toInt();
          }
          constraints.finish();
        case [85, 29, 15]: // Key usage
          final bits = value.read(3);
          if (bits.length < 2 ||
              bits.length > 3 ||
              bits.first > 7 ||
              bits.last == 0 ||
              bits.length == 3 && bits.first != 7 ||
              (bits.last & ((1 << bits.first) - 1)) != 0 ||
              (bits.last & (1 << bits.first)) == 0) {
            throw const FormatException('Invalid certificate key usage');
          }
          digitalSignature = bits[1] & 0x80 != 0;
          signsCertificates = bits[1] & 4 != 0;
          signsCrl = bits[1] & 2 != 0;
        case [85, 29, 37]: // Extended key usage
          final usages = DtlsDer(value.read(0x30));
          final purposes = this.purposes = <int>{};
          while (!usages.done) {
            switch (_oid(usages)) {
              case [43, 6, 1, 5, 5, 7, 3, 1]:
                purposes.add(1);
              case [43, 6, 1, 5, 5, 7, 3, 2]:
                purposes.add(2);
            }
          }
        case [85, 29, 17]: // Subject alternative name
          _readNames(DtlsDer(value.read(0x30)));
        case [85, 29, 30 || 33 || 36 || 54]:
          throw const FormatException('Unsupported certificate constraints');
        default:
          if (critical) {
            throw const FormatException('Unknown critical extension');
          }
          continue;
      }
      value.finish();
    }
  }

  late final Uint8List der, signed, signature;
  late final int scheme;
  late final String issuer, subject;
  late final DateTime start, end;
  bool ca = false,
      digitalSignature = false,
      signsCertificates = false,
      signsCrl = false;
  int? pathLength;
  Set<int>? purposes;
  final _dns = <String>{};
  final _addresses = <Uint8List>[];

  void requireAuthority(int subordinateCas) {
    if (!ca ||
        !signsCertificates ||
        pathLength != null && pathLength! < subordinateCas) {
      throw const FormatException(
        'Invalid certificate authority or path length',
      );
    }
  }

  bool permits({required bool server}) =>
      purposes?.contains(server ? 1 : 2) ?? true;

  void verifyIssuedBy(_Certificate parent) {
    if (issuer != parent.subject) {
      throw const FormatException('Wrong certificate issuer');
    }
    DtlsCredentials.verify(parent.der, scheme, signed, signature);
  }

  void _readNames(DtlsDer names) {
    if (names.done) throw const FormatException('Empty SAN extension');
    while (!names.done) {
      if (names.has(0x82)) {
        final dns = ascii.decode(names.read(0x82)).toLowerCase();
        if (!_validDns(dns, wildcard: true)) {
          throw const FormatException('Invalid DNS name');
        }
        _dns.add(dns);
      } else if (names.has(0x87)) {
        final address = names.read(0x87);
        if (address.length != 4 && address.length != 16) {
          throw const FormatException('Invalid IP address');
        }
        _addresses.add(address);
      } else {
        throw const FormatException('Only DNS and IP SANs are supported');
      }
    }
  }

  bool matches(String host) {
    if (host.isEmpty ||
        host.length > 254 ||
        host.contains('%') ||
        host.codeUnits.any((code) => code <= 32 || code >= 127)) {
      return false;
    }
    final ip = InternetAddress.tryParse(host);
    if (ip != null) return _addresses.any((a) => dtlsEqual(a, ip.rawAddress));
    if (host.endsWith('.')) host = host.substring(0, host.length - 1);
    final dns = host.toLowerCase();
    if (!_validDns(dns, wildcard: false)) return false;
    if (_dns.contains(dns)) return true;
    final dot = dns.indexOf('.');
    return dot > 0 && _dns.contains('*${dns.substring(dot)}');
  }
}

final _label = RegExp(r'^[a-z0-9](?:[a-z0-9-]{0,61}[a-z0-9])?$');
final _numeric = RegExp(r'^[0-9.]+$');

bool _validDns(String name, {required bool wildcard}) {
  if (name.isEmpty || name.length > 253 || _numeric.hasMatch(name)) {
    return false;
  }
  final labels = name.split('.');
  if (wildcard && labels.first == '*') {
    if (labels.length < 3) return false;
    labels.removeAt(0);
  }
  return labels.every(_label.hasMatch);
}

bool _flag(DtlsDer r) {
  if (!r.has(1)) return false;
  if (!dtlsEqual(r.read(1), const [0xff])) {
    throw const FormatException('Expected canonical DER TRUE');
  }
  return true;
}

Uint8List _oid(DtlsDer r) {
  final oid = r.read(6);
  var start = true;
  for (final b in oid) {
    if (start && b == 128) throw const FormatException('Nonminimal DER OID');
    start = b < 128;
  }
  if (oid.isEmpty || !start) throw const FormatException('Malformed DER OID');
  return oid;
}

String _name(DtlsDer tbs) {
  final encoded = tbs.read(0x30, encoded: true);
  final name = DtlsDer.sequence(encoded);
  if (name.done) throw const FormatException('Empty distinguished name');
  while (!name.done) {
    final set = DtlsDer(name.read(0x31));
    if (set.done) {
      throw const FormatException('Empty relative distinguished name');
    }
    while (!set.done) {
      final entry = DtlsDer(set.read(0x30));
      _oid(entry);
      final tag = entry.has(0x0c)
          ? 0x0c
          : entry.has(0x13)
          ? 0x13
          : 0x16;
      final bytes = entry.read(tag);
      if (bytes.isEmpty || bytes.contains(0)) {
        throw const FormatException('Invalid name value');
      }
      if (tag == 0x0c) {
        utf8.decode(bytes);
      } else {
        ascii.decode(bytes);
      }
      entry.finish();
    }
  }
  return base64.encode(encoded);
}

DateTime _time(DtlsDer validity) {
  final utcTime = validity.has(0x17);
  final raw = ascii.decode(validity.read(utcTime ? 0x17 : 0x18));
  if (raw.length != (utcTime ? 13 : 15) ||
      !RegExp(r'^[0-9]+Z$').hasMatch(raw)) {
    throw const FormatException('Invalid certificate time');
  }
  var at = 0;
  int next() {
    final value = int.parse(raw.substring(at, at + 2));
    at += 2;
    return value;
  }

  var year = next();
  if (utcTime) {
    year += year < 50 ? 2000 : 1900;
  } else {
    year = 100 * year + next();
    if (year < 2050) throw const FormatException('Expected UTCTime');
  }
  final month = next(),
      day = next(),
      hour = next(),
      minute = next(),
      second = next();
  final result = DateTime.utc(year, month, day, hour, minute, second);
  if (result.year != year ||
      result.month != month ||
      result.day != day ||
      result.hour != hour ||
      result.minute != minute ||
      result.second != second) {
    throw const FormatException('Out-of-range certificate time');
  }
  return result;
}
