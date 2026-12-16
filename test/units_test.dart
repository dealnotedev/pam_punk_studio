import 'package:flutter_test/flutter_test.dart';
import 'package:pam_punk_studio/l10n/app_localizations_en.dart';
import 'package:pam_punk_studio/src/app/ui/units.dart';

void main() {
  final en = AppLocalizationsEn();

  test('duration labels strip trailing zeros and preserve short intervals', () {
    expect(formatSeconds(en, Duration.zero), '0 s');
    expect(formatSeconds(en, const Duration(milliseconds: 250)), '0.25 s');
    expect(formatSeconds(en, const Duration(milliseconds: 1400)), '1.4 s');
    expect(formatSeconds(en, const Duration(seconds: 3)), '3 s');
    expect(formatSeconds(en, const Duration(microseconds: 1750)), '0.00175 s');
    expect(formatSeconds(en, const Duration(microseconds: 1256789)), '1.26 s');
  });

  test('rate labels retain thousandths and follow the decimal separator', () {
    final comma = AppLocalizationsEn('fr');
    expect(formatRate(en, .125), '0.125×');
    expect(formatRate(en, 2), '2×');
    expect(formatRate(comma, 2.5), '2,5×');
    expect(formatSeconds(comma, const Duration(milliseconds: 250)), '0,25 s');
  });
}
