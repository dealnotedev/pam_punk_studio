// Adapted from pion/sdp v3.0.20 base_lexer.go and unmarshal.go.
// SPDX-FileCopyrightText: 2026 The Pion community <https://pion.ly>
// SPDX-License-Identifier: MIT

part of '../../sdp.dart';

/// Pion reads token-based and free-text lines differently. A token can end
/// at CR, LF or a space/tab run. A text line needs a terminating LF.
final class _SdpParser {
  _SdpParser(this._text, {this.raw = false});

  final String _text;
  final bool raw;
  int _pos = 0;

  Never _invalid(String reason) {
    // Keep the offer, which may include credentials, out of exceptions.
    throw FormatException(reason, null, _pos);
  }

  bool get _eof => _pos == _text.length;
  int get _current => _text.codeUnitAt(_pos);
  bool get _newline => _current == 10 || _current == 13;
  bool get _space => _current == 32 || _current == 9;

  String? _type() {
    while (!_eof && _newline) {
      _pos++;
    }
    // The reference readType returns EOF for an incomplete final key.
    if (_pos + 1 >= _text.length) {
      if (!_eof && !raw && _current > 127) _invalid('Invalid SDP key');
      return null;
    }
    final key = _text[_pos++];
    if (_text[_pos++] != '=') _invalid('Expected an SDP field separator');
    return key;
  }

  String _line() {
    final start = _pos;
    final lf = _text.indexOf('\n', start);
    if (lf < 0) _invalid('Unterminated SDP line');
    var end = lf;
    // baseLexer.readLine subtracts the number of CRs from the line length.
    for (var i = start; i < lf; i++) {
      if (_text.codeUnitAt(i) == 13) end--;
    }
    _pos = lf + 1;
    return _text.substring(start, end);
  }

  String _field() {
    if (_eof) _invalid('Unexpected end of SDP field');
    final start = _pos;
    while (!_eof && !_space && !_newline) {
      _pos++;
    }
    final end = _pos;
    while (!_eof && _space) {
      _pos++;
    }
    return _text.substring(start, end);
  }

  // Match readUint64Field's wrapping accumulator. Bandwidth uses a
  // different upstream parser (ParseUint), which rejects overflow.
  BigInt _number() {
    var result = 0;
    while (!_eof && !_space && !_newline) {
      final digit = _current - 48;
      if (digit < 0 || digit > 9) _invalid('Invalid SDP number');
      result = result * 10 + digit;
      _pos++;
    }
    if (_eof && result == 0) _invalid('Unexpected end of SDP number');
    while (!_eof && _space) {
      _pos++;
    }
    return BigInt.from(result).toUnsigned(64);
  }

  SessionDescription parse() {
    // Matching Pion, EOF at a field boundary is legal even for a prefix.
    final session = SessionDescription(
      origin: Origin(
        username: '',
        sessionId: BigInt.zero,
        sessionVersion: BigInt.zero,
        networkType: '',
        addressType: '',
        unicastAddress: '',
      ),
      sessionName: '',
      raw: raw,
    );
    MediaDescription? media;
    var allowed = 'v';
    while (true) {
      final key = _type();
      if (key == null) return session;
      if (!allowed.contains(key)) _invalid('Unexpected SDP field');
      if (key == 'm') {
        media = MediaDescription(mediaName: _mediaName());
        session.mediaDescriptions.add(media);
        // All four media states in Pion accept the same keys, including
        // out-of-order fields after attributes and repeated media titles.
        allowed = 'icbkam';
        continue;
      }
      if (media != null) {
        switch (key) {
          case 'i':
            media.mediaTitle = _line();
          case 'c':
            media.connectionInformation = _connection();
          case 'b':
            media.bandwidth.add(_bandwidth());
          case 'k':
            media.encryptionKey = _line();
          case 'a':
            media.attributes.add(Attribute.parse(_line()));
        }
        continue;
      }

      // Session transitions follow v o s i? u? e? p? c? b* (t r*)+ z? k? a*.
      switch (key) {
        case 'v':
          if (_number() != BigInt.zero) _invalid('Unsupported SDP version');
          allowed = 'o';
        case 'o':
          session.origin = _origin();
          allowed = 's';
        case 's':
          session.sessionName = _line();
          allowed = 'iuepcbt';
        case 'i':
          session.sessionInformation = _line();
          allowed = 'uepcbt';
        case 'u':
          session.uri = _parseUri(_line(), rawBytes: raw);
          allowed = 'epcbt';
        case 'e':
          session.emailAddress = _line();
          allowed = 'pcbt';
        case 'p':
          session.phoneNumber = _line();
          allowed = 'cbt';
        case 'c':
          session.connectionInformation = _connection();
          allowed = 'bt';
        case 'b':
          session.bandwidth.add(_bandwidth());
          allowed = 'bt';
        case 't':
          session.timeDescriptions.add(
            TimeDescription(Timing(_number(), _number())),
          );
          allowed = 'trzkam';
        case 'r':
          final repeat = RepeatTime(_seconds(_field()), _seconds(_field()));
          for (var field = _field(); field.isNotEmpty; field = _field()) {
            repeat.offsets.add(_seconds(field));
          }
          session.timeDescriptions.last.repeatTimes.add(repeat);
        case 'z':
          while (true) {
            final time = _number();
            final offset = _field();
            if (offset.isEmpty) break;
            session.timeZones.add(TimeZone(time, _seconds(offset)));
          }
          allowed = 'kam';
        case 'k':
          session.encryptionKey = _line();
          allowed = 'am';
        case 'a':
          session.attributes.add(Attribute.parse(_line()));
          allowed = 'am';
      }
    }
  }

  void _network() {
    if (_field() != 'IN') _invalid('Invalid SDP network type');
  }

  String _addressType({bool optional = false}) {
    final type = _field();
    if (optional && type.isEmpty) return 'IP4';
    if (type != 'IP4' && type != 'IP6') _invalid('Invalid SDP address type');
    return type;
  }

  Origin _origin() {
    final username = _field();
    final id = _number();
    final version = _number();
    _network();
    final type = _addressType(optional: true);
    final address = _field();
    return Origin(
      username: username,
      sessionId: id,
      sessionVersion: version,
      addressType: type,
      unicastAddress: address.isNotEmpty
          ? address
          : (type == 'IP6' ? '::' : '0.0.0.0'),
    );
  }

  ConnectionInformation _connection() {
    _network();
    final type = _addressType();
    final address = _field();
    return ConnectionInformation(
      addressType: type,
      address: address.isEmpty ? null : Address(address),
    );
  }

  static final _unsigned = RegExp(r'^[0-9]+$');
  static final _signed = RegExp(r'^[+-]?[0-9]+$');

  Bandwidth _bandwidth() {
    final text = _line();
    final colon = text.indexOf(':');
    if (colon < 0) _invalid('Missing SDP bandwidth value');
    final type = text.substring(0, colon);
    final experimental = type.startsWith('X-');
    if (!experimental &&
        !const {'CT', 'AS', 'TIAS', 'RS', 'RR'}.contains(type)) {
      _invalid('Invalid SDP bandwidth type');
    }
    final number = text.substring(colon + 1);
    if (!_unsigned.hasMatch(number)) _invalid('Invalid SDP bandwidth');
    // Cap the significant digits before invoking the arbitrary-precision parser.
    final start = number.indexOf(RegExp('[1-9]'));
    if (start >= 0 && number.length - start > 20) {
      _invalid('SDP bandwidth overflow');
    }
    final value = start < 0
        ? BigInt.zero
        : BigInt.parse(number.substring(start));
    if (value.bitLength > 64) _invalid('SDP bandwidth overflow');
    return Bandwidth(
      experimental ? type.substring(2) : type,
      value,
      experimental: experimental,
    );
  }

  int _integer(String text) {
    if (!_signed.hasMatch(text)) _invalid('Invalid signed SDP integer');
    return int.tryParse(text, radix: 10) ?? _invalid('SDP integer overflow');
  }

  int _seconds(String text) {
    if (text.isEmpty) _invalid('Missing SDP time');
    final unit = switch (text[text.length - 1]) {
      'd' => 86400,
      'h' => 3600,
      'm' => 60,
      's' => 1,
      _ => null,
    };
    if (unit == null) return _integer(text);
    return _integer(text.substring(0, text.length - 1)) * unit;
  }

  static const _protocols = {
    'UDP',
    'RTP',
    'AVP',
    'SAVP',
    'SAVPF',
    'TLS',
    'DTLS',
    'SCTP',
    'AVPF',
    'TCP',
    'MSRP',
    'BFCP',
    'UDT',
    'IX',
    'MRCPv2',
    'FEC',
  };

  MediaName _mediaName() {
    final kind = _field();
    if (!const {
      'audio',
      'video',
      'text',
      'application',
      'message',
    }.contains(kind)) {
      _invalid('Unsupported SDP media type');
    }
    final parts = _field().split('/');
    final port = _integer(parts.first);
    if (port < 0 || port > 65535) _invalid('Invalid SDP media port');
    final range = parts.length > 1 ? _integer(parts[1]) : null;
    final protocols = _field().split('/');
    if (!protocols.every(_protocols.contains)) {
      _invalid('Unsupported SDP protocol');
    }
    final name = MediaName(
      media: kind,
      port: RangedPort(port, range: range),
      protos: protocols,
    );
    for (var field = _field(); field.isNotEmpty; field = _field()) {
      name.formats.add(field);
    }
    return name;
  }
}
