import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:pam_punk_webrtc/sdp.dart';
import 'package:test/test.dart';

void main() {
  final pion = Platform.environment['PION_INTEROP'];
  test(
    'Dart and live Pion agree on 12000 mutations and raw byte cases',
    () async {
      final descriptions = _descriptions();
      final inputs = [
        ...descriptions.map(utf8.encode),
        for (var byte = 0x80; byte <= 0xff; byte++)
          [
            ...ascii.encode('v=0\no=- 1 2 IN\ns='),
            byte,
            ...ascii.encode('\nu=https://example.org/'),
            byte,
            ...ascii.encode('\nt=0 0\na=x-raw:'),
            byte,
            10,
          ],
      ];
      final process = await Process.start(pion!, ['-sdp', '-timeout', '45s']);
      final errors = process.stderr.transform(utf8.decoder).join();
      // Read while writing, as either pipe can fill during the batch.
      final results = process.stdout
          .transform(utf8.decoder)
          .transform(const LineSplitter())
          .map(jsonDecode)
          .toList();
      try {
        for (final input in inputs) {
          process.stdin.writeln(jsonEncode(base64Encode(input)));
        }
        await process.stdin.close();
        final output = await results;
        expect(await process.exitCode, 0, reason: await errors);
        expect(output, hasLength(inputs.length));
        var accepted = 0;
        for (final (index, input) in inputs.indexed) {
          final actual = _result(
            () => SessionDescription.fromBytes(input, raw: true),
          );
          if (actual != null) accepted++;
          expect(
            actual,
            output[index],
            reason: 'Case $index: ${jsonEncode(latin1.decode(input))}',
          );
          if (index < descriptions.length) {
            expect(
              _result(() => SessionDescription.parse(descriptions[index])),
              output[index],
              reason: 'Text case $index',
            );
          }
        }
        expect(accepted, inInclusiveRange(1000, inputs.length - 1000));
      } finally {
        process.kill();
      }
    },
    skip: pion == null
        ? 'Set PION_INTEROP to the Go harness executable'
        : false,
    timeout: const Timeout(Duration(seconds: 60)),
  );
}

Map<String, Object>? _result(SessionDescription Function() parse) {
  final SessionDescription description;
  try {
    description = parse();
  } on FormatException {
    return null;
  }
  return {
    'wire': base64Encode(description.marshalBytes()),
    'size': description.marshalSize(),
    'codecs': description.getCodecMap().map(
      (key, codec) => MapEntry('$key', '$codec'),
    ),
  };
}

List<String> _descriptions() {
  final fixtures =
      jsonDecode(File('test/fixtures/pion/sdp.json').readAsStringSync()) as Map;
  // Mutate ASCII code units so every generated JSON string stays valid UTF-8.
  final seeds = [
    for (final item in fixtures['sessions'] as List)
      if (item['valid'] == true &&
          (item['input'] as String).codeUnits.every((c) => c < 128))
        item['input'] as String,
    fixtures['jsep'] as String,
    fixtures['codecs']['input'] as String,
    File('test/fixtures/pion/offer.sdp').readAsStringSync(),
    File('test/fixtures/pion/answer.sdp').readAsStringSync(),
  ];
  const replacements = [
    '',
    ' ',
    '\r\n',
    '\n',
    '\r',
    '\t',
    '0',
    '-1',
    '+3',
    '65536',
    '/',
    '18446744073709551616',
    ':',
    '%xx',
    'a=',
    'm=',
    's=',
    'k=',
    'i=',
    'b=AS:9\n',
    'a=rtpmap:111 opus/48000/2\n',
    'a=rtcp-fb:* nack\n',
    'a=fmtp:111 test\n',
  ];
  final random = Random(0x5d30);
  T pick<T>(List<T> values) => values[random.nextInt(values.length)];
  return List.generate(12000, (index) {
    final input = pick(seeds);
    final start = random.nextInt(input.length + 1);
    final end = min(input.length, start + random.nextInt(7));
    return switch (index % 6) {
      0 => input.substring(0, start),
      1 => input.replaceRange(start, end, ''),
      2 => input.replaceRange(start, start, pick(replacements)),
      3 => input.replaceRange(start, end, pick(replacements)),
      4 => input + pick(replacements),
      _ => input.replaceAll(
        pick(['\r\n', ' ', '=', ':', '/']),
        pick(replacements),
      ),
    };
  });
}
