import 'dart:convert';
import 'dart:ffi';

import 'package:crypto/crypto.dart';
import 'package:ffi/ffi.dart';
import 'package:win32/win32.dart';

import '../../tiktok/session_store.dart';

/// One Windows Credential Manager entry per API origin, local to this PC.
final class WindowsTikTokSessionStore implements TikTokSessionStore {
  WindowsTikTokSessionStore(Uri origin)
    : _target =
          'PamPunkStudio/TikTok/v1/${sha256.convert(utf8.encode(origin.origin))}';

  static const _maxBytes = 5 * 512; // CRED_MAX_CREDENTIAL_BLOB_SIZE
  final String _target;

  static void _wipe(List<int> bytes) => bytes.fillRange(0, bytes.length, 0);

  @override
  String? read() => using((arena) {
    final output = arena<Pointer<CREDENTIAL>>();
    final result = CredRead(arena.pcwstr(_target), CRED_TYPE_GENERIC, output);
    if (!result.value) {
      if (result.error == ERROR_NOT_FOUND) return null;
      throw StateError('Could not read the TikTok session.');
    }
    final credential = arena.using(output.value, CredFree).ref;
    final length = credential.CredentialBlobSize;
    final blob = credential.CredentialBlob;
    if (length == 0 || length > _maxBytes || blob == nullptr) {
      clear();
      return null;
    }
    // Arena callbacks run in reverse order, before CredFree releases the blob.
    final bytes = arena.using(blob.asTypedList(length), _wipe);
    try {
      return utf8.decode(bytes);
    } on FormatException {
      clear();
      return null;
    }
  });

  @override
  void write(String value) => using((arena) {
    final bytes = arena.using(utf8.encode(value), _wipe);
    if (bytes.isEmpty || bytes.length > _maxBytes) {
      throw StateError('Invalid TikTok session size.');
    }
    final blob = arena<Uint8>(bytes.length);
    arena.using(blob.asTypedList(bytes.length), _wipe).setAll(0, bytes);
    final credential = arena<CREDENTIAL>();
    credential.ref
      ..Type = CRED_TYPE_GENERIC
      ..TargetName = arena.pwstr(_target)
      ..Persist = CRED_PERSIST_LOCAL_MACHINE
      ..CredentialBlobSize = bytes.length
      ..CredentialBlob = blob;
    if (!CredWrite(credential, 0).value) {
      throw StateError('Could not save the TikTok session.');
    }
  });

  @override
  void clear() => using((arena) {
    final result = CredDelete(arena.pcwstr(_target), CRED_TYPE_GENERIC);
    if (!result.value && result.error != ERROR_NOT_FOUND) {
      throw StateError('Could not remove the TikTok session.');
    }
  });
}
