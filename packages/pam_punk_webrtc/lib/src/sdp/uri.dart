part of '../../sdp.dart';

// Pion parses u= and extmap values with net/url. Dart's Uri.parse would
// normalize host case, ports and dot segments, and escape opaque URNs.
// Keep the spelling that a Go URL would emit without resolving any resource.
final _scheme = RegExp(r'^[A-Za-z][A-Za-z0-9+.-]*:');
final _badEscape = RegExp(r'%(?![0-9a-fA-F]{2})');
final _control = RegExp(r'[\x00-\x1f\x7f]');
final _port = RegExp(r'^:[0-9]*$');
const _unreserved =
    'abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789-_.~';
const _userSafe = _unreserved + r'$&+,;=';
const _hostSafe = "$_userSafe!'()*:[]<>\"";
const _pathSafe = '$_userSafe/:@';

Never _badUri() => throw const FormatException('Invalid SDP URI');

String _parseUri(String raw, {bool rawBytes = false}) {
  final hash = raw.indexOf('#');
  var main = hash < 0 ? raw : raw.substring(0, hash);
  if (_control.hasMatch(main)) _badUri();
  final fragment = hash < 0 ? '' : raw.substring(hash + 1);
  final question = main.indexOf('?');
  final query = question < 0 ? '' : main.substring(question);
  if (question >= 0) main = main.substring(0, question);
  final scheme = _scheme.stringMatch(main)?.toLowerCase() ?? '';
  var rest = main.substring(scheme.length);
  final output = StringBuffer(scheme);
  if (scheme.isNotEmpty && !rest.startsWith('/')) {
    output.write(rest);
  } else {
    if (rest.startsWith('//') &&
        (scheme.isNotEmpty || !rest.startsWith('///'))) {
      final slash = rest.indexOf('/', 2);
      final authority = rest.substring(2, slash < 0 ? null : slash);
      rest = slash < 0 ? '' : rest.substring(slash);
      if (authority.isNotEmpty || rest.isNotEmpty) {
        output.write('//${_authority(authority, scheme, rawBytes)}');
      }
    } else if (scheme.isEmpty && RegExp(r'^[^/]*:').hasMatch(rest)) {
      _badUri();
    }
    final path = _pathOrFragment(rest, rawBytes);
    if (output.isEmpty && RegExp(r'^[^/]*:').hasMatch(path)) output.write('./');
    output.write(path);
  }
  output.write(query);
  if (fragment.isNotEmpty) {
    output.write('#${_pathOrFragment(fragment, rawBytes, fragment: true)}');
  }
  return output.toString();
}

String _pathOrFragment(String text, bool rawBytes, {bool fragment = false}) {
  if (_badEscape.hasMatch(text)) _badUri();
  final allowed = "$_pathSafe!'()*[]%${fragment ? '?' : ''}";
  if (text.codeUnits.every((c) => allowed.contains(String.fromCharCode(c)))) {
    return text;
  }
  return _escape(
    text,
    fragment ? "$_pathSafe?!()*" : _pathSafe,
    rawBytes: rawBytes,
  );
}

String _authority(String text, String scheme, bool rawBytes) {
  if (_badEscape.hasMatch(text)) _badUri();
  final at = text.lastIndexOf('@');
  final host = text.substring(at + 1);
  var user = '';
  if (at >= 0) {
    final info = text.substring(0, at);
    if (info.codeUnits.any(
      (c) => !"$_userSafe!'()*:@%".contains(String.fromCharCode(c)),
    )) {
      _badUri();
    }
    final colon = info.indexOf(':');
    user = colon < 0
        ? _escape(info, _userSafe)
        : '${_escape(info.substring(0, colon), _userSafe)}:${_escape(info.substring(colon + 1), _userSafe)}';
    user += '@';
  }
  final bracket = host.lastIndexOf('[');
  if (bracket > 0) _badUri();
  var zone = -1;
  if (bracket == 0) {
    final end = host.lastIndexOf(']');
    if (end < 1 ||
        (end + 1 < host.length && !_port.hasMatch(host.substring(end + 1)))) {
      _badUri();
    }
    zone = host.indexOf('%25');
    if (zone >= 0 && zone + 3 >= end) _badUri();
    try {
      Uri.parseIPv6Address(host.substring(1, zone < 0 ? end : zone));
    } on FormatException {
      _badUri();
    }
  } else {
    final colon = scheme == 'http:' || scheme == 'https:'
        ? host.indexOf(':')
        : host.lastIndexOf(':');
    if (colon >= 0 && !_port.hasMatch(host.substring(colon))) _badUri();
  }
  for (var i = 0; i < host.length; i++) {
    if (host[i] == '%') {
      final value = int.parse(host.substring(i + 1, i + 3), radix: 16);
      if (value != 37) {
        if (zone >= 0 && i >= zone) {
          if (value != 32 && !_hostSafe.contains(String.fromCharCode(value))) {
            _badUri();
          }
        } else if (value < 128) {
          _badUri();
        }
      }
      i += 2;
    } else if (host.codeUnitAt(i) < 128 && !_hostSafe.contains(host[i])) {
      _badUri();
    }
  }
  return user + _escape(host, _hostSafe, rawBytes: rawBytes);
}

String _escape(String text, String safe, {bool rawBytes = false}) {
  final bytes = rawBytes ? text.codeUnits : utf8.encode(text);
  final output = StringBuffer();
  for (var i = 0; i < bytes.length; i++) {
    var byte = bytes[i];
    if (byte == 37) {
      byte = int.parse(String.fromCharCodes(bytes, i + 1, i + 3), radix: 16);
      i += 2;
    }
    if (safe.contains(String.fromCharCode(byte))) {
      output.writeCharCode(byte);
    } else {
      output.write('%${byte.toRadixString(16).padLeft(2, '0').toUpperCase()}');
    }
  }
  return output.toString();
}
