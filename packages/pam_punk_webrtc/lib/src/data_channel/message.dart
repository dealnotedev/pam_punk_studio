// Portions ported from pion/datachannel and pion/sctp.
// SPDX-FileCopyrightText: 2026 The Pion community <https://pion.ly>
// SPDX-License-Identifier: MIT

import 'dart:convert';
import 'dart:typed_data';

/// A complete SCTP user message after reassembly, before DataChannel decoding.
typedef SctpPayload = ({int ppid, Uint8List bytes});

/// A single reliable DataChannel message. See RFC 8831 section 6.6.
sealed class DataChannelMessage {
  static const _text = 51;
  static const _binary = 53;
  static const _emptyText = 56;
  static const _emptyBinary = 57;

  const DataChannelMessage._();

  /// Accepts a complete message on an already negotiated stream.
  ///
  /// Empty PPIDs discard their placeholder. DCEP, deprecated partial messages
  /// and malformed UTF-8 raise a [FormatException].
  factory DataChannelMessage.fromSctp(SctpPayload payload) {
    final bytes = payload.bytes;
    return switch (payload.ppid) {
      _text => TextMessage(_decodeText(bytes)),
      _binary => BinaryMessage(bytes),
      _emptyText => const TextMessage(''),
      _emptyBinary => BinaryMessage(Uint8List(0)),
      _ => throw FormatException('Unsupported DataChannel PPID', payload.ppid),
    };
  }

  static String _decodeText(Uint8List bytes) {
    // Dart's decoder strips a leading UTF-8 BOM. Pion preserves the first
    // U+FEFF as application data, even when it is the whole message.
    final text = utf8.decode(bytes);
    if (bytes.length >= 3 &&
        bytes[0] == 0xef &&
        bytes[1] == 0xbb &&
        bytes[2] == 0xbf) {
      return '\uFEFF$text';
    }
    return text;
  }

  /// Encodes one SCTP user message. SCTP requires a nonempty payload even
  /// when the application sends an empty string or an empty byte array.
  SctpPayload toSctp() => switch (this) {
    TextMessage(:final text) =>
      text.isEmpty
          ? (ppid: _emptyText, bytes: Uint8List(1))
          : (ppid: _text, bytes: utf8.encode(text)),
    BinaryMessage(:final bytes) =>
      bytes.isEmpty
          ? (ppid: _emptyBinary, bytes: Uint8List(1))
          : (ppid: _binary, bytes: bytes),
  };
}

/// A UTF-8 text message.
final class TextMessage extends DataChannelMessage {
  const TextMessage(this.text) : super._();

  final String text;
}

/// A binary message. Takes a snapshot so a receive buffer may be reused.
final class BinaryMessage extends DataChannelMessage {
  BinaryMessage(Uint8List bytes)
    : bytes = Uint8List.fromList(bytes).asUnmodifiableView(),
      super._();

  final Uint8List bytes;
}
