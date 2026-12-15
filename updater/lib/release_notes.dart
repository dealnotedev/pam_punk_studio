import 'dart:async';
import 'dart:io';

import 'package:ffi/ffi.dart';
import 'package:flutter_markdown_plus/flutter_markdown_plus.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pam_punk_icons/pam_punk_icons.dart';
import 'package:pam_punk_ui/pam_punk_ui.dart';
import 'package:win32/win32.dart';

import 'l10n/generated/updater_localizations.dart';

/// Selectable release notes, styled to match the updater.
class ReleaseNotes extends StatelessWidget {
  const ReleaseNotes({required this.data, this.openLink, super.key});

  final String data;
  final Future<void> Function(Uri)? openLink;

  static bool _webUrl(Uri uri) =>
      (uri.scheme == 'https' || uri.scheme == 'http') &&
      uri.host.isNotEmpty &&
      uri.userInfo.isEmpty;

  static void _launchInWindows(Uri uri) {
    if (!Platform.isWindows) throw UnsupportedError('Windows is required');
    using((arena) {
      final url = uri.toString().toNativeUtf16(allocator: arena);
      final result = ShellExecute(
        null,
        null,
        PCWSTR(url),
        null,
        null,
        SW_SHOWNORMAL,
      );
      if (result.address <= 32) throw StateError('Browser launch failed');
    });
  }

  Future<void> _follow(BuildContext context, String? href) async {
    final uri = Uri.tryParse(href ?? '');
    if (uri == null || !_webUrl(uri)) return;
    try {
      if (openLink case final launch?) {
        await launch(uri);
      } else {
        _launchInWindows(uri);
      }
    } catch (_) {
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(UpdaterLocalizations.of(context).linkOpenFailed),
          ),
        );
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final text = TextStyle(
      fontFamily: Themes.fontFamily,
      color: theme.textColorPrimary,
      fontSize: 14,
      height: 1.45,
    );
    final heading = text.copyWith(
      fontWeight: FontWeight.w700,
      height: 1.35,
    );
    return MarkdownBody(
      data: data,
      selectable: true,
      fitContent: false,
      onTapLink: (_, href, _) => unawaited(_follow(context, href)),
      checkboxBuilder: (checked) => Padding(
        padding: const EdgeInsetsDirectional.only(end: 4),
        child: PunkIcon(
          checked ? PunkGlyph.checkboxChecked : PunkGlyph.checkbox,
          size: 14,
          color: theme.accentColor,
        ),
      ),
      imageBuilder: (uri, title, alt) {
        final fallback = Text(alt ?? title ?? '', style: text);
        if (uri.scheme != 'https' || !_webUrl(uri)) return fallback;
        return ConstrainedBox(
          constraints: const BoxConstraints(maxHeight: 240),
          child: Image.network(
            uri.toString(),
            fit: BoxFit.contain,
            semanticLabel: alt,
            errorBuilder: (_, _, _) => fallback,
          ),
        );
      },
      styleSheet: MarkdownStyleSheet(
        p: text,
        h1: heading.copyWith(fontSize: 19),
        h2: heading.copyWith(fontSize: 16),
        h3: heading.copyWith(fontSize: 15),
        h4: heading.copyWith(fontSize: 14),
        h5: heading.copyWith(fontSize: 13),
        h6: heading.copyWith(fontSize: 13),
        a: TextStyle(
          color: theme.accentColor,
          decoration: TextDecoration.underline,
        ),
        strong: TextStyle(
          color: theme.textColorPrimary,
          fontWeight: FontWeight.w700,
        ),
        listBullet: text.copyWith(color: theme.accentColor),
        blockSpacing: 8,
        listIndent: 16,
        blockquote: text,
        blockquotePadding: const EdgeInsets.symmetric(
          horizontal: 14,
          vertical: 10,
        ),
        blockquoteDecoration: BoxDecoration(
          color: theme.accentSubtle,
          border: Border(left: BorderSide(color: theme.accentColor, width: 3)),
        ),
        code: TextStyle(
          fontFamily: 'Consolas',
          fontSize: 12,
          color: theme.accentColor,
          backgroundColor: theme.surfaceTertiary,
          height: 1.5,
        ),
        codeblockPadding: const EdgeInsets.all(12),
        codeblockDecoration: BoxDecoration(
          color: theme.surfaceTertiary,
          border: Border.all(color: theme.border),
          borderRadius: BorderRadius.circular(8),
        ),
        tableHead: text.copyWith(
          color: theme.textColorPrimary,
          fontWeight: FontWeight.w600,
        ),
        tableBody: text,
        tableBorder: TableBorder.all(color: theme.border),
        tableCellsPadding: const EdgeInsets.symmetric(
          horizontal: 10,
          vertical: 8,
        ),
        horizontalRuleDecoration: BoxDecoration(
          border: Border(top: BorderSide(color: theme.border)),
        ),
      ),
    );
  }
}
