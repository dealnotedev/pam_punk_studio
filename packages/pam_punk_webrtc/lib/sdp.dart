/// Session Description Protocol, JSEP builders and RTP metadata.
///
/// Import this library with a prefix to distinguish SDP types such as
/// [Codec] from similarly named Dart classes. Parsing a description does
/// not authorize an ICE destination or authenticate a peer.
library;

import 'dart:convert' show latin1, utf8;
import 'dart:math';
import 'dart:typed_data';

part 'src/sdp/model.dart';
part 'src/sdp/parser.dart';
part 'src/sdp/uri.dart';
part 'src/sdp/jsep.dart';
part 'src/sdp/codec.dart';
part 'src/sdp/extmap.dart';
