import 'package:material_ui/material_ui.dart';

import '../../l10n/l10n.dart';

enum LibrarySection {
  all,
  unseen,
  rated,
  sessions,
  exports,
  sources,
  search;

  String label(BuildContext context) {
    final l10n = context.l10n;
    return switch (this) {
      all => l10n.libraryAll,
      unseen => l10n.libraryNew,
      rated => l10n.libraryRated,
      sessions => l10n.librarySessions,
      exports => l10n.libraryExports,
      sources => l10n.librarySources,
      search => l10n.librarySearch,
    };
  }
}
