import 'package:flutter_test/flutter_test.dart';
import 'package:pam_punk_icons/pam_punk_icons.dart';

Finder findPunkGlyph(PunkGlyph glyph) => find.byWidgetPredicate(
  (widget) => widget is PunkIcon && widget.glyph == glyph,
  description: '${glyph.name} icon',
);
