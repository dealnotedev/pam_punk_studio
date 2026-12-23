import 'package:flutter_test/flutter_test.dart';
import 'package:pam_punk_studio/src/gallery/library_sidebar.dart';

Future<void> selectLibrarySection(WidgetTester tester, String name) async {
  await tester.tap(
    find.descendant(
      of: find.byType(LibrarySidebar),
      matching: find.bySemanticsLabel(name),
    ),
  );
  await tester.pumpAndSettle();
}
