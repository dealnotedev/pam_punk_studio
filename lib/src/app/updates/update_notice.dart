import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:pam_punk_icons/pam_punk_icons.dart';

import '../../../l10n/l10n.dart';
import '../ui/buttons.dart';
import '../ui/ripple_icon.dart';
import '../ui/themes.dart';
import 'update_service.dart';

class UpdateNotice extends StatefulWidget {
  const UpdateNotice({super.key, required this.service, required this.child});

  final UpdateService service;
  final Widget child;

  @override
  State<UpdateNotice> createState() => _UpdateNoticeState();
}

class _UpdateNoticeState extends State<UpdateNotice> {
  String? _version;
  bool _opening = false;
  bool _launchFailed = false;

  @override
  void initState() {
    super.initState();
    unawaited(_check());
  }

  Future<void> _check() async {
    final version = await widget.service.check();
    if (mounted && version != null) setState(() => _version = version);
  }

  Future<void> _open() async {
    if (_opening) return;
    final theme = Theme.of(context).brightness.name;
    setState(() {
      _opening = true;
      _launchFailed = false;
    });
    try {
      await widget.service.open(theme: theme);
    } catch (_) {
      if (mounted) setState(() => _launchFailed = true);
    } finally {
      if (mounted) setState(() => _opening = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Expanded(child: widget.child),
        if (_version case final version?) _buildBanner(context, version),
      ],
    );
  }

  Widget _buildBanner(BuildContext context, String version) {
    final theme = Theme.of(context);
    final l10n = context.l10n;
    return Material(
      color: theme.dark
          ? theme.accentSubtle
          : Color.lerp(theme.accentSubtle, theme.accentColor, 0.12),
      shape: theme.dark
          ? null
          : Border(
              top: BorderSide(color: theme.accentColor.withValues(alpha: 0.65)),
            ),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
        child: Row(
          children: [
            PunkIcon(
              PunkGlyph.update,
              size: 20,
              color: theme.colorScheme.secondary,
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Semantics(
                liveRegion: true,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      l10n.updateAvailable(version),
                      style: TextStyle(
                        color: theme.textColorPrimary,
                        fontSize: 13,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    if (_launchFailed)
                      Text(
                        l10n.updateLaunchFailed,
                        style: TextStyle(
                          color: theme.textColorSecondary,
                          fontSize: 12,
                        ),
                      ),
                  ],
                ),
              ),
            ),
            const SizedBox(width: 12),
            CustomButton(
              text: l10n.updateOpen,
              style: CustomButtonStyle.primary,
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
              loading: _opening,
              onTap: _opening ? null : _open,
            ),
            const SizedBox(width: 8),
            RippleIcon(
              tooltip: l10n.updateDismiss,
              size: 16,
              borderRadius: BorderRadius.circular(8),
              iconWidget: PunkIcon(
                PunkGlyph.close,
                size: 16,
                color: theme.textColorPrimary,
              ),
              onTap: _opening ? null : () => setState(() => _version = null),
            ),
          ],
        ),
      ),
    );
  }
}
