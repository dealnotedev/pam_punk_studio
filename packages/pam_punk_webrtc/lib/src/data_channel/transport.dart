// Portions ported from pion/datachannel v1.6.4.
// SPDX-FileCopyrightText: 2026 The Pion community <https://pion.ly>
// SPDX-License-Identifier: MIT

import 'dart:async';
import 'dart:collection';
import 'dart:math';

import '../sctp/association.dart';
import 'channel.dart';
import 'dcep.dart';

/// Multiplex DataChannels on an established SCTP association. This object
/// owns the association's accept queue. The DTLS client opens even stream
/// IDs and the server opens odd IDs. Negotiated channels use explicit IDs.
final class DataChannelTransport {
  DataChannelTransport(
    this.association, {
    required this.isDtlsClient,
    this.maxMessageSize,
    this.receiveLimit,
    this.queueLimit = 64,
    this.acceptBacklog = 16,
    this.openTimeout = const Duration(seconds: 30),
    this.onChannel,
    this.onChannelError,
  }) {
    if (!association.isEstablished ||
        association.onStream != null ||
        association.onMessage != null) {
      throw StateError(
        'Expected an established SCTP association with its own accept queue',
      );
    }
    if (openTimeout <= Duration.zero ||
        acceptBacklog < 1 ||
        queueLimit < 1 ||
        (maxMessageSize != null && maxMessageSize! < 1) ||
        (receiveLimit != null && receiveLimit! < 1)) {
      throw ArgumentError('Invalid DataChannel transport limits');
    }
    unawaited(_listen());
  }
  final SctpAssociation association;
  final bool isDtlsClient;
  final int? maxMessageSize, receiveLimit;
  final int queueLimit, acceptBacklog;
  final Duration openTimeout;
  final void Function(RtcDataChannel)? onChannel;
  final void Function(int id, Object error)? onChannelError;
  final _ids = <int>{};
  final _incoming = Queue<RtcDataChannel>();
  final _waiting = Queue<Completer<RtcDataChannel>>();
  int _opening = 0;
  Object? _stopped;

  int get _limit {
    final metadata = association.metadata;
    if (metadata == null) return 0;
    return min(metadata.outboundStreams, metadata.inboundStreams);
  }

  int _allocate() {
    final limit = _limit;
    for (var id = isDtlsClient ? 0 : 1; id < limit; id += 2) {
      if (!_ids.contains(id)) return id;
    }
    throw StateError('No DataChannel stream IDs available');
  }

  /// Wait for the OPEN acknowledgement before returning a locally opened
  /// channel. A manually negotiated channel is usable immediately.
  Future<RtcDataChannel> open(DataChannelConfig config, {int? id}) async {
    if (!association.isEstablished || _stopped != null) {
      throw StateError('DataChannel transport closed');
    }
    if (id == null && config.negotiated) {
      throw ArgumentError('A negotiated channel needs an explicit ID');
    }
    final sid = id ?? _allocate();
    RangeError.checkValueInInterval(sid, 0, _limit - 1, 'id');
    if (!config.negotiated && sid.isEven != isDtlsClient) {
      throw ArgumentError.value(
        sid,
        'id',
        'Incorrect DCEP stream parity for DTLS role',
      );
    }
    if (!_ids.add(sid)) throw StateError('DataChannel ID $sid is busy');
    RtcDataChannel? channel;
    try {
      channel = await RtcDataChannel.dial(
        association,
        sid,
        config,
        maxMessageSize: maxMessageSize,
        receiveLimit: receiveLimit,
        queueLimit: queueLimit,
        strict: true,
      );
      _track(channel);
      await channel.opened.timeout(openTimeout);
      if (channel.state != DataChannelState.open || _stopped != null) {
        throw StateError('DataChannel closed during open');
      }
      onChannel?.call(channel);
      return channel;
    } catch (e) {
      if (channel == null) {
        _ids.remove(sid);
      } else {
        channel.close().ignore();
      }
      rethrow;
    }
  }

  /// One peer-created channel per call. A failed OPEN resets only that
  /// stream. Other channels and pending accept operations stay usable.
  Future<RtcDataChannel> accept() async {
    if (_incoming.isNotEmpty) return _incoming.removeFirst();
    if (_stopped != null) throw _stopped!;
    final c = Completer<RtcDataChannel>();
    _waiting.add(c);
    return c.future;
  }

  void _track(RtcDataChannel channel) {
    void remove() {
      _incoming.remove(channel);
      _ids.remove(channel.id);
    }

    unawaited(
      channel.done.then(
        (_) => remove(),
        onError: (Object e) {
          remove();
          onChannelError?.call(channel.id, e);
        },
      ),
    );
  }

  Future<void> _listen() async {
    try {
      while (association.isEstablished) {
        final stream = await association.acceptStream();
        if (!association.isEstablished) break;
        final id = stream.id;
        // A negotiated open may have adopted the same stream while its
        // accept notification was queued. Its owner handles all messages.
        if (_ids.contains(id) && stream.interceptMessage != null) continue;
        if (id >= _limit ||
            id.isEven == isDtlsClient ||
            _ids.contains(id) ||
            _opening + _incoming.length >= acceptBacklog + _waiting.length) {
          stream.close().ignore();
          onChannelError?.call(
            id,
            const FormatException(
              'Unexpected DCEP stream or accept queue full',
            ),
          );
          continue;
        }
        _ids.add(id);
        _opening++;
        unawaited(_receive(stream));
      }
    } catch (e) {
      _stopped = e;
    } finally {
      _stopped ??= StateError('DataChannel transport closed');
      while (_waiting.isNotEmpty) {
        _waiting.removeFirst().completeError(_stopped!);
      }
    }
  }

  Future<void> _receive(SctpStream stream) async {
    try {
      final channel = await RtcDataChannel.server(
        stream,
        maxMessageSize: maxMessageSize,
        receiveLimit: receiveLimit,
        queueLimit: queueLimit,
        strict: true,
        openTimeout: openTimeout,
      );
      _track(channel);
      if (_stopped != null || channel.state != DataChannelState.open) {
        channel.close().ignore();
        return;
      }
      if (_waiting.isEmpty) {
        _incoming.add(channel);
      } else {
        _waiting.removeFirst().complete(channel);
      }
      onChannel?.call(channel);
    } catch (e) {
      _ids.remove(stream.id);
      onChannelError?.call(stream.id, e);
    } finally {
      _opening--;
    }
  }
}
