// Portions ported from pion/datachannel and pion/sctp.
// SPDX-FileCopyrightText: 2026 The Pion community <https://pion.ly>
// SPDX-License-Identifier: MIT

import 'dart:convert';
import 'dart:typed_data';

/// A complete SCTP user message after reassembly, before DataChannel decoding.
typedef SctpPayload = ({int ppid, Uint8List bytes});

/// SCTP payload protocol identifiers used by WebRTC DataChannels.
abstract final class DataChannelPpid {
  static const dcep = 50,
      text = 51,
      binary = 53,
      emptyText = 56,
      emptyBinary = 57;

  static bool isText(int id) => id == text || id == emptyText;
  static bool isEmpty(int id) => id == emptyText || id == emptyBinary;
  static bool isApplication(int id) =>
      id == text || id == binary || isEmpty(id);

  static int forMessage({required bool isString, required bool empty}) =>
      isString ? (empty ? emptyText : text) : (empty ? emptyBinary : binary);
}

/// A single DataChannel message. See RFC 8831 section 6.6.
sealed class DataChannelMessage {
  const DataChannelMessage._();

  /// Accepts a complete message on an already negotiated stream.
  ///
  /// Empty PPIDs discard their placeholder. DCEP, deprecated partial messages
  /// and malformed UTF-8 raise a [FormatException].
  factory DataChannelMessage.fromSctp(SctpPayload payload) {
    final bytes = payload.bytes;
    return switch (payload.ppid) {
      DataChannelPpid.text => TextMessage(decodeChannelText(bytes)),
      DataChannelPpid.binary => BinaryMessage(bytes),
      DataChannelPpid.emptyText => const TextMessage(''),
      DataChannelPpid.emptyBinary => BinaryMessage(Uint8List(0)),
      _ => throw FormatException('Unsupported DataChannel PPID', payload.ppid),
    };
  }

  /// Encodes one SCTP user message. SCTP requires a nonempty payload even
  /// when the application sends an empty string or an empty byte array.
  SctpPayload toSctp() => switch (this) {
    TextMessage(:final text) =>
      text.isEmpty
          ? (ppid: DataChannelPpid.emptyText, bytes: Uint8List(1))
          : (ppid: DataChannelPpid.text, bytes: utf8.encode(text)),
    BinaryMessage(:final bytes) =>
      bytes.isEmpty
          ? (ppid: DataChannelPpid.emptyBinary, bytes: Uint8List(1))
          : (ppid: DataChannelPpid.binary, bytes: bytes),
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

String decodeChannelText(Uint8List bytes) {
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
