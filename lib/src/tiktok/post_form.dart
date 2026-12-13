import 'dart:io';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pam_punk_icons/pam_punk_icons.dart';

import '../../l10n/l10n.dart';
import '../app/ui/buttons.dart';
import '../app/ui/punk_text_field.dart';
import '../app/ui/punk_toggle.dart';
import '../app/ui/themes.dart';
import '../export/export_card.dart';
import '../export/export_toggle.dart';
import 'client.dart';
import 'post_clip.dart';

/// One in-memory draft per source video. Never persist consent or treat a
/// remembered setting as permission to upload.
final class TikTokDraft {
  String? _username;
  String _caption = '';
  String? _privacy;
  bool _comments = false;
  bool _duet = false;
  bool _stitch = false;
  bool _ai = false;
  bool _commercial = false;
  bool _ownBrand = false;

  void bind(TikTokCreator creator) {
    if (_username != creator.username) clear();
    _username = creator.username;
    if (!creator.privacyLevels.contains(_privacy)) _privacy = null;
    if (creator.commentDisabled) _comments = false;
    if (creator.duetDisabled) _duet = false;
    if (creator.stitchDisabled) _stitch = false;
  }

  void clear() {
    _username = null;
    _caption = '';
    _privacy = null;
    _comments = _duet = _stitch = _ai = _commercial = _ownBrand = false;
  }

  void dispose() => clear();
}

/// Both steps edit the same settings. Only a verified encoded file with a
/// loaded preview can expose the final Post action.
class TikTokPostForm extends StatefulWidget {
  const TikTokPostForm({
    super.key,
    required this.creator,
    required PostClip this.clip,
    required Widget Function(ValueChanged<bool> onReady) this.preview,
    required Future<void> Function(Uri) this.openLink,
    required ValueChanged<TikTokPost> this.onPost,
    required this.onDisconnect,
    this.draft,
  }) : duration = null,
       onReview = null;

  const TikTokPostForm.options({
    super.key,
    required this.creator,
    required this.onDisconnect,
    required TikTokDraft this.draft,
    required Duration this.duration,
    required this.onReview,
  }) : clip = null,
       preview = null,
       openLink = null,
       onPost = null;

  final TikTokCreator creator;
  final TikTokDraft? draft;
  final PostClip? clip;
  final Duration? duration;
  final Widget Function(ValueChanged<bool> onReady)? preview;
  final Future<void> Function(Uri)? openLink;
  final ValueChanged<TikTokPost>? onPost;
  final VoidCallback? onReview;
  final VoidCallback onDisconnect;

  @override
  State<TikTokPostForm> createState() => _TikTokPostFormState();
}

class _TikTokPostFormState extends State<TikTokPostForm> {
  static final _musicTerms = Uri.parse(
    'https://www.tiktok.com/legal/page/global/music-usage-confirmation/en',
  );
  static const _maxCaption = 2200;
  static const _private = 'SELF_ONLY';

  late final TikTokDraft _draft = widget.draft ?? TikTokDraft();
  late final TextEditingController _caption = TextEditingController(
    text: _draft._caption,
  );
  bool _ready = false;
  bool _linkFailed = false;

  @override
  void dispose() {
    _caption.dispose();
    super.dispose();
  }

  Future<void> _openTerms() async {
    try {
      await widget.openLink!(_musicTerms);
      if (mounted && _linkFailed) setState(() => _linkFailed = false);
    } catch (_) {
      if (mounted) setState(() => _linkFailed = true);
    }
  }

  void _post() {
    widget.onPost!(
      TikTokPost(
        caption: _draft._caption,
        privacy: _private,
        durationMs: (widget.clip!.video.duration.inMicroseconds / 1000).ceil(),
        comments: _draft._comments,
        duet: _draft._duet,
        stitch: _draft._stitch,
        ownBrand: _draft._commercial && _draft._ownBrand,
        aiGenerated: _draft._ai,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final creator = widget.creator;
    final theme = Theme.of(context);
    final clip = widget.clip;
    final issue = clip?.issue(l10n, creator.maxDurationSeconds);
    final settings = _settings(issue);
    if (clip == null) return settings;
    final video = clip.video;
    final frame = video.frameSize ?? video.codedFrameSize;
    final preview = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (frame != null && issue == null)
          Center(
            child: ConstrainedBox(
              constraints: BoxConstraints(
                maxWidth:
                    MediaQuery.sizeOf(context).height *
                    0.52 *
                    frame.width /
                    frame.height,
              ),
              child: widget.preview!((ready) {
                if (mounted) setState(() => _ready = ready);
              }),
            ),
          ),
        Text(
          File(video.path).uri.pathSegments.last,
          maxLines: 2,
          overflow: TextOverflow.ellipsis,
          style: theme.textTheme.bodySmall,
        ),
      ],
    );
    return LayoutBuilder(
      builder: (context, constraints) {
        // Keep the preview and caption mounted when the window changes size.
        final width = constraints.maxWidth;
        final wide = width >= 720;
        final previewWidth = wide
            ? ((width - 20) * 0.45).floorToDouble()
            : width;
        return Wrap(
          spacing: 20,
          runSpacing: 12,
          children: [
            SizedBox(width: previewWidth, child: preview),
            SizedBox(
              width: wide ? width - previewWidth - 20 : width,
              child: settings,
            ),
          ],
        );
      },
    );
  }

  Widget _section(Widget child) =>
      widget.duration == null ? child : ExportCard(child: child);

  Widget _settings(String? issue) {
    final l10n = context.l10n;
    final creator = widget.creator;
    final theme = Theme.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _section(
          Wrap(
            crossAxisAlignment: WrapCrossAlignment.center,
            alignment: WrapAlignment.spaceBetween,
            spacing: 8,
            children: [
              Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    creator.nickname,
                    style: theme.textTheme.titleMedium?.copyWith(
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                  Text(
                    '@${creator.username}',
                    style: TextStyle(color: theme.textColorSecondary),
                  ),
                ],
              ),
              TextButton(
                onPressed: widget.onDisconnect,
                child: Text(l10n.tiktokDisconnect),
              ),
            ],
          ),
        ),
        const SizedBox(height: 12),
        if (issue != null || !creator.privacyLevels.contains(_private))
          _section(
            Text(
              issue ?? l10n.tiktokPrivateAudienceMissing,
              style: TextStyle(color: theme.colorScheme.error),
            ),
          )
        else
          ..._controls(),
      ],
    );
  }

  Widget _audienceToggle() {
    final l10n = context.l10n;
    final choices = {
      _private: (l10n.tiktokSelfOnly, PunkGlyph.lock),
      'PUBLIC_TO_EVERYONE': (l10n.tiktokEveryone, PunkGlyph.globe),
      'MUTUAL_FOLLOW_FRIENDS': (l10n.tiktokFriends, PunkGlyph.friends),
      'FOLLOWER_OF_CREATOR': (l10n.tiktokFollowers, PunkGlyph.followers),
    };
    final levels = [
      for (final level in widget.creator.privacyLevels.toSet())
        if (choices[level] case (final label, final icon)) (level, label, icon),
    ];
    return LayoutBuilder(
      builder: (context, constraints) {
        final minWidth = MediaQuery.textScalerOf(context).scale(82);
        final stacked = constraints.maxWidth < levels.length * minWidth;
        return ExportToggle(
          label: l10n.tiktokAudience,
          axis: stacked ? Axis.vertical : Axis.horizontal,
          options: [
            for (final (level, label, icon) in levels)
              ExportToggleOption(
                label: label,
                icon: icon,
                dense: !stacked && levels.length > 2,
                selected: _draft._privacy == level,
                onTap: level == _private
                    ? () => setState(() => _draft._privacy = level)
                    : null,
              ),
          ],
        );
      },
    );
  }

  List<Widget> _controls() {
    final theme = Theme.of(context);
    final l10n = context.l10n;
    final creator = widget.creator;
    final missingBrand = _draft._commercial && !_draft._ownBrand;
    final tooLong = _draft._caption.length > _maxCaption;
    final canPost =
        _ready && _draft._privacy == _private && !missingBrand && !tooLong;
    final duration = widget.duration;
    final exceedsLimit =
        duration != null &&
        duration > Duration(seconds: creator.maxDurationSeconds);
    final hint = theme.textTheme.bodySmall?.copyWith(
      color: theme.textColorSecondary,
    );
    final metadata = <Widget>[
      Focus(
        canRequestFocus: false,
        onKeyEvent: (_, event) => event.logicalKey == LogicalKeyboardKey.space
            ? KeyEventResult.skipRemainingHandlers
            : KeyEventResult.ignored,
        child: PunkTextField(
          label: l10n.tiktokCaption,
          hintText: l10n.tiktokCaptionHint,
          controller: _caption,
          limit: _maxCaption,
          minLines: 3,
          maxLines: 4,
          onChanged: (caption) => setState(() => _draft._caption = caption),
        ),
      ),
      const SizedBox(height: 12),
      Text(l10n.tiktokAudience, style: theme.textTheme.labelLarge),
      const SizedBox(height: 8),
      _audienceToggle(),
      const SizedBox(height: 6),
      Text(l10n.tiktokSandbox, style: hint),
      const SizedBox(height: 6),
      _check(
        l10n.tiktokComments,
        _draft._comments,
        creator.commentDisabled ? null : (v) => _draft._comments = v,
      ),
      if (duration == null) ...[
        _check(
          l10n.tiktokDuet,
          _draft._duet,
          creator.duetDisabled ? null : (v) => _draft._duet = v,
        ),
        _check(
          l10n.tiktokStitch,
          _draft._stitch,
          creator.stitchDisabled ? null : (v) => _draft._stitch = v,
        ),
        _check(l10n.tiktokAi, _draft._ai, (v) => _draft._ai = v),
      ],
      PunkSwitch(
        label: l10n.tiktokDisclose,
        value: _draft._commercial,
        onChanged: (v) => setState(() {
          _draft._commercial = v;
          if (!v) _draft._ownBrand = false;
        }),
      ),
      if (_draft._commercial)
        Padding(
          padding: const EdgeInsets.only(bottom: 6),
          child: _brandOptions(hint),
        ),
      if (exceedsLimit) ...[
        const SizedBox(height: 10),
        Text(
          l10n.tiktokDuration(creator.maxDurationSeconds),
          style: TextStyle(color: theme.colorScheme.error),
        ),
      ],
    ];
    return [
      if (duration != null) ...[
        ExportCard(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: metadata,
          ),
        ),
        const SizedBox(height: 12),
        CustomButton(
          text: l10n.tiktokReviewPost,
          style: CustomButtonStyle.primary,
          suffixIcon: PunkGlyph.chevronRight,
          tooltip: missingBrand ? l10n.tiktokMissingBrand : null,
          onTap:
              duration <= Duration.zero ||
                  exceedsLimit ||
                  tooLong ||
                  missingBrand
              ? null
              : widget.onReview,
        ),
      ] else ...[
        ...metadata,
        const Divider(height: 20),
        Text(l10n.tiktokNotice, style: hint),
        TextButton(
          style: TextButton.styleFrom(
            alignment: Alignment.centerLeft,
            padding: EdgeInsets.zero,
          ),
          onPressed: _openTerms,
          child: Text(
            l10n.tiktokConsent,
            style: const TextStyle(decoration: TextDecoration.underline),
          ),
        ),
        if (_linkFailed)
          Text(
            l10n.tiktokBrowserError,
            style: TextStyle(color: theme.colorScheme.error),
          ),
        CustomButton(
          text: l10n.tiktokPost,
          style: CustomButtonStyle.primary,
          tooltip: missingBrand ? l10n.tiktokMissingBrand : null,
          onTap: canPost ? _post : null,
        ),
      ],
    ];
  }

  Widget _brandOptions(TextStyle? hint) {
    final l10n = context.l10n;
    final own = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _check(
          l10n.tiktokOwnBrand,
          _draft._ownBrand,
          (v) => _draft._ownBrand = v,
        ),
        if (_draft._ownBrand) Text(l10n.tiktokPromotional, style: hint),
      ],
    );
    final branded = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _check(l10n.tiktokBranded, false, null),
        Text(l10n.tiktokBrandedDisabled, style: hint),
      ],
    );
    return LayoutBuilder(
      builder: (context, constraints) {
        if (constraints.maxWidth <
            MediaQuery.textScalerOf(context).scale(240)) {
          return Column(children: [own, branded]);
        }
        return Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          spacing: 12,
          children: [
            Expanded(flex: 4, child: own),
            Expanded(flex: 5, child: branded),
          ],
        );
      },
    );
  }

  Widget _check(String label, bool value, ValueChanged<bool>? onChanged) {
    return PunkCheckbox(
      label: label,
      value: value,
      onChanged: onChanged == null ? null : (v) => setState(() => onChanged(v)),
    );
  }
}
