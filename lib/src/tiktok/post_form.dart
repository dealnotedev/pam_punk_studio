import 'dart:async';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pam_punk_icons/pam_punk_icons.dart';

import '../../l10n/l10n.dart';
import '../app/app_settings.dart';
import '../app/ui/buttons.dart';
import '../app/ui/punk_dropdown.dart';
import '../app/ui/punk_emoji_picker.dart';
import '../app/ui/punk_text_field.dart';
import '../app/ui/punk_toggle.dart';
import '../app/ui/themes.dart';
import '../export/export_card.dart';
import '../export/export_toggle.dart';
import 'client.dart';
import 'video_limits.dart';

/// One in-memory draft per source video. Never persist consent or treat a
/// remembered setting as permission to upload.
final class TikTokDraft {
  String? _username;
  bool? _asDraft;
  String _caption = '';
  String? _privacy;
  bool _comments = false;
  bool _duet = false;
  bool _stitch = false;
  bool _ai = false;
  bool _commercial = false;
  bool _ownBrand = false;
  bool _branded = false;

  void bind(TikTokCreator creator) {
    if (_username != creator.username) clear();
    _username = creator.username;
    if (!creator.allowsAudience(_privacy, branded: _branded)) _privacy = null;
    if (_branded && !creator.canPromoteThirdParty) {
      // Require a new disclosure choice if the original one became invalid.
      _ownBrand = _branded = false;
    }
    if (creator.commentDisabled) _comments = false;
    if (creator.duetDisabled) _duet = false;
    if (creator.stitchDisabled) _stitch = false;
  }

  void clear() {
    _username = null;
    _asDraft = null;
    _caption = '';
    _privacy = null;
    _comments = _duet = _stitch = _ai = _commercial = _ownBrand = _branded =
        false;
  }

  void dispose() => clear();
}

/// The editor previews the selected trim beside these publishing controls.
class TikTokPostForm extends StatefulWidget {
  const TikTokPostForm({
    super.key,
    required this.settings,
    required this.creator,
    required this.directIssue,
    required this.onRecheck,
    required this.draft,
    required this.duration,
    required this.openLink,
    required this.onPost,
    required this.onDisconnect,
  }) : assert(creator != null || directIssue != null);

  final AppSettings settings;
  final TikTokCreator? creator;
  final String? directIssue;
  final VoidCallback onRecheck;
  final TikTokDraft draft;
  final Duration duration;
  final Future<void> Function(Uri) openLink;
  final ValueChanged<TikTokDestination>? onPost;
  final VoidCallback onDisconnect;

  @override
  State<TikTokPostForm> createState() => _TikTokPostFormState();
}

class _TikTokPostFormState extends State<TikTokPostForm> {
  static final _musicTerms = Uri.parse(
    'https://www.tiktok.com/legal/page/global/music-usage-confirmation/en',
  );
  static final _brandedTerms = Uri.parse(
    'https://www.tiktok.com/legal/page/global/bc-policy/en',
  );
  static const _maxCaption = 2200;

  TikTokDraft get _draft => widget.draft;
  late final TextEditingController _caption = TextEditingController(
    text: _draft._caption,
  );
  final _captionFocus = FocusNode();
  bool _linkFailed = false;

  @override
  void dispose() {
    _captionFocus.dispose();
    _caption.dispose();
    super.dispose();
  }

  void _captionChanged(String text) => setState(() => _draft._caption = text);

  void _insertEmoji(String emoji) {
    final text = _caption.text;
    final selection = _caption.selection;
    final start = selection.isValid ? selection.start : text.length;
    final end = selection.isValid ? selection.end : text.length;
    _caption.value = TextEditingValue(
      text: text.replaceRange(start, end, emoji),
      selection: TextSelection.collapsed(offset: start + emoji.length),
    );
    // TextField.onChanged only reports edits made by the user in the field.
    _captionChanged(_caption.text);
    unawaited(
      widget.settings.recordEmoji(emoji).catchError((Object error) {
        debugPrint('Could not save recent emoji: $error');
      }),
    );
  }

  Future<void> _openTerms(Uri url) async {
    try {
      await widget.openLink(url);
      if (mounted && _linkFailed) setState(() => _linkFailed = false);
    } catch (_) {
      if (mounted) setState(() => _linkFailed = true);
    }
  }

  void _post() {
    widget.onPost!(
      TikTokPost(
        caption: _draft._caption,
        privacy: _draft._privacy!,
        comments: _draft._comments,
        duet: _draft._duet,
        stitch: _draft._stitch,
        ownBrand: _draft._commercial && _draft._ownBrand,
        branded: _draft._commercial && _draft._branded,
        aiGenerated: _draft._ai,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final creator = widget.creator;
    final theme = Theme.of(context);
    final blocked = widget.directIssue;
    final asDraft = _draft._asDraft ?? blocked != null;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        ExportCard(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Wrap(
                crossAxisAlignment: WrapCrossAlignment.center,
                alignment: WrapAlignment.spaceBetween,
                spacing: 8,
                children: [
                  Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        creator?.nickname ?? l10n.tiktokConnected,
                        style: theme.textTheme.titleMedium?.copyWith(
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                      if (creator != null)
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
              const SizedBox(height: 12),
              ExportToggle(
                label: l10n.tiktokMode,
                options: [
                  ExportToggleOption(
                    selected: asDraft,
                    label: l10n.tiktokDraft,
                    icon: PunkGlyph.edit,
                    onTap: () => setState(() => _draft._asDraft = true),
                  ),
                  ExportToggleOption(
                    selected: !asDraft,
                    label: l10n.tiktokDirect,
                    icon: PunkGlyph.musicNote,
                    onTap: () => setState(() => _draft._asDraft = false),
                  ),
                ],
              ),
            ],
          ),
        ),
        const SizedBox(height: 12),
        if (asDraft)
          ..._draftControls()
        else ...[
          if (creator != null) ..._controls(creator, blocked),
          if (blocked != null) ...[
            if (creator == null)
              CustomButton(
                text: l10n.tiktokShare,
                prefixIcon: PunkGlyph.musicNote,
                style: CustomButtonStyle.primary,
                tooltip: blocked,
              ),
            const SizedBox(height: 8),
            Text(blocked, style: theme.textTheme.bodySmall),
            const SizedBox(height: 8),
            Align(
              alignment: AlignmentDirectional.centerStart,
              child: CustomButton(
                text: l10n.tiktokCheckAgain,
                prefixIcon: PunkGlyph.refresh,
                style: CustomButtonStyle.secondary,
                onTap: widget.onRecheck,
              ),
            ),
          ],
        ],
      ],
    );
  }

  List<Widget> _draftControls() {
    final l10n = context.l10n;
    final theme = Theme.of(context);
    final tooLong =
        widget.duration >
        const Duration(seconds: TikTokVideoLimits.maxDraftSeconds);
    final submit = widget.onPost;
    return [
      Text(l10n.tiktokDraftHint, style: theme.textTheme.bodyMedium),
      if (tooLong) ...[
        const SizedBox(height: 8),
        Text(
          l10n.tiktokDraftLength,
          style: TextStyle(color: theme.colorScheme.error),
        ),
      ],
      const SizedBox(height: 16),
      CustomButton(
        text: l10n.tiktokSendDraft,
        prefixIcon: PunkGlyph.upload,
        style: CustomButtonStyle.primary,
        onTap: submit == null || tooLong || widget.duration <= Duration.zero
            ? null
            : () => submit(const TikTokInboxDraft()),
      ),
    ];
  }

  Widget _audienceDropdown(TikTokCreator creator) {
    final l10n = context.l10n;
    final choices = {
      TikTokAudience.onlyMe: (l10n.tiktokSelfOnly, PunkGlyph.lock),
      TikTokAudience.everyone: (l10n.tiktokEveryone, PunkGlyph.globe),
      TikTokAudience.friends: (l10n.tiktokFriends, PunkGlyph.friends),
      TikTokAudience.followers: (l10n.tiktokFollowers, PunkGlyph.followers),
    };
    String? disabledReason(String level) {
      if (creator.allowsAudience(level, branded: _draft._branded)) return null;
      if (!creator.audited) return l10n.tiktokPrivateOnly;
      return level == TikTokAudience.onlyMe
          ? l10n.tiktokBrandedPrivate
          : l10n.tiktokBrandedDisabled;
    }

    return PunkDropdown<String>(
      label: l10n.tiktokAudience,
      placeholder: l10n.tiktokChooseAudience,
      value: _draft._privacy,
      options: [
        for (final level in creator.privacyLevels.toSet())
          if (choices[level] case (final label, final icon))
            PunkDropdownOption(
              value: level,
              label: label,
              icon: icon,
              disabledReason: disabledReason(level),
            ),
      ],
      onChanged: (level) => setState(() => _draft._privacy = level),
    );
  }

  List<Widget> _controls(TikTokCreator creator, String? blocked) {
    final theme = Theme.of(context);
    final l10n = context.l10n;
    final missingBrand =
        _draft._commercial && !_draft._ownBrand && !_draft._branded;
    final canChooseBranded = _draft._privacy == null
        ? creator.canPromoteThirdParty
        : creator.allowsAudience(_draft._privacy, branded: true);
    final tooLong = _draft._caption.length > _maxCaption;
    final duration = widget.duration;
    final exceedsLimit =
        duration > Duration(seconds: creator.maxDurationSeconds);
    final canPost =
        blocked == null &&
        widget.onPost != null &&
        duration > Duration.zero &&
        !exceedsLimit &&
        creator.allowsAudience(_draft._privacy, branded: _draft._branded) &&
        !missingBrand &&
        !tooLong;
    final hint = theme.textTheme.bodySmall?.copyWith(
      color: theme.textColorSecondary,
    );
    final metadata = <Widget>[
      Focus(
        canRequestFocus: false,
        onKeyEvent: (_, event) => event.logicalKey == LogicalKeyboardKey.space
            ? KeyEventResult.skipRemainingHandlers
            : KeyEventResult.ignored,
        child: PunkEmojiPicker(
          fieldFocus: _captionFocus,
          recent: widget.settings.recentEmoji,
          onSelected: _insertEmoji,
          builder: (button) => PunkTextField(
            label: l10n.tiktokCaption,
            labelAction: button,
            hintText: l10n.tiktokCaptionHint,
            controller: _caption,
            focusNode: _captionFocus,
            fontFamilyFallback: const [PunkEmojiPicker.fontFamily],
            limit: _maxCaption,
            minLines: 3,
            maxLines: 4,
            onChanged: _captionChanged,
          ),
        ),
      ),
      const SizedBox(height: 12),
      Text(l10n.tiktokAudience, style: theme.textTheme.labelLarge),
      const SizedBox(height: 8),
      _audienceDropdown(creator),
      if (!creator.audited && blocked == null) ...[
        const SizedBox(height: 6),
        Text(l10n.tiktokPrivateOnly, style: hint),
      ],
      const SizedBox(height: 6),
      _check(
        l10n.tiktokComments,
        _draft._comments,
        creator.commentDisabled ? null : (v) => _draft._comments = v,
      ),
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
      PunkSwitch(
        label: l10n.tiktokDisclose,
        dense: true,
        value: _draft._commercial,
        onChanged: (v) => setState(() {
          _draft._commercial = v;
          if (!v) _draft._ownBrand = _draft._branded = false;
        }),
      ),
      if (_draft._commercial) ...[
        _check(
          l10n.tiktokOwnBrand,
          _draft._ownBrand,
          (v) => _draft._ownBrand = v,
        ),
        if (_draft._ownBrand && !_draft._branded)
          Text(l10n.tiktokPromotional, style: hint),
        _check(
          l10n.tiktokBranded,
          _draft._branded,
          canChooseBranded ? (v) => _draft._branded = v : null,
        ),
        if (!canChooseBranded)
          Text(l10n.tiktokBrandedDisabled, style: hint)
        else if (_draft._branded)
          Text(l10n.tiktokPaidPartnership, style: hint),
      ],
      if (exceedsLimit) ...[
        const SizedBox(height: 10),
        Text(
          l10n.tiktokDuration(creator.maxDurationSeconds),
          style: TextStyle(color: theme.colorScheme.error),
        ),
      ],
    ];
    return [
      ExportCard(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: metadata,
        ),
      ),
      const SizedBox(height: 12),
      Text(l10n.tiktokNotice, style: hint),
      const SizedBox(height: 8),
      _consent(),
      if (_linkFailed) ...[
        const SizedBox(height: 8),
        Text(
          l10n.tiktokBrowserError,
          style: TextStyle(color: theme.colorScheme.error),
        ),
      ],
      const SizedBox(height: 16),
      CustomButton(
        text: l10n.tiktokShare,
        prefixIcon: PunkGlyph.musicNote,
        style: CustomButtonStyle.primary,
        tooltip: blocked ?? (missingBrand ? l10n.tiktokMissingBrand : null),
        onTap: canPost ? _post : null,
      ),
    ];
  }

  Widget _consent() {
    final l10n = context.l10n;
    Widget link(String text, Uri url) => TextButton(
      style: TextButton.styleFrom(
        alignment: Alignment.centerLeft,
        padding: EdgeInsets.zero,
        minimumSize: Size.zero,
        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
      ),
      onPressed: () => _openTerms(url),
      child: Text(
        text,
        style: const TextStyle(decoration: TextDecoration.underline),
      ),
    );

    if (!_draft._branded) return link(l10n.tiktokConsent, _musicTerms);
    return Wrap(
      spacing: 4,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        Text(l10n.tiktokBrandedConsentIntro),
        link(l10n.tiktokBrandedPolicy, _brandedTerms),
        Text(l10n.tiktokConsentAnd),
        link('${l10n.tiktokMusicConfirmation}.', _musicTerms),
      ],
    );
  }

  Widget _check(String label, bool value, ValueChanged<bool>? onChanged) {
    return PunkCheckbox(
      dense: true,
      label: label,
      value: value,
      onChanged: onChanged == null ? null : (v) => setState(() => onChanged(v)),
    );
  }
}
