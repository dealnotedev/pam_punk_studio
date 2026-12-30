import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:gap/gap.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pam_punk_icons/pam_punk_icons.dart';

import '../../l10n/l10n.dart';
import '../app/ui/buttons.dart';
import '../app/ui/clip_tag_chip.dart';
import '../app/ui/punk_dialog.dart';
import '../app/ui/punk_toggle.dart';
import '../app/ui/ripple_icon.dart';
import '../app/ui/themes.dart';
import '../catalog/clip_tags.dart';

Future<void> showClipTagsDialog(
  BuildContext context, {
  required List<String> tags,
  required Future<List<ClipTagSuggestion>> Function() loadSuggestions,
  required Future<void> Function(List<String>) onSave,
}) => showDialog<void>(
  context: context,
  barrierDismissible: false,
  builder: (context) => _ClipTagsDialog(
    tags: tags,
    loadSuggestions: loadSuggestions,
    onSave: onSave,
  ),
);

class _ClipTagsDialog extends StatefulWidget {
  const _ClipTagsDialog({
    required this.tags,
    required this.loadSuggestions,
    required this.onSave,
  });

  final List<String> tags;
  final Future<List<ClipTagSuggestion>> Function() loadSuggestions;
  final Future<void> Function(List<String>) onSave;

  @override
  State<_ClipTagsDialog> createState() => _ClipTagsDialogState();
}

class _ClipTagsDialogState extends State<_ClipTagsDialog> {
  final _input = TextEditingController();
  final _inputFocus = FocusNode();
  final _listScroll = ScrollController(keepScrollOffset: false);
  late final _initialTags = normalizeClipTags(widget.tags);
  late final _selected = {for (final tag in _initialTags) clipTagKey(tag): tag};
  List<String>? _savedTags;
  List<String> _frequent = const [];
  bool _loadFailed = false;
  bool _saving = false;
  bool _saveFailed = false;

  String get _query => clipTagKey(_input.text);
  bool get _hasChanges => !listEquals(_initialTags, _selected.values.toList());

  @override
  void initState() {
    super.initState();
    unawaited(_loadSuggestions());
  }

  @override
  void dispose() {
    _input.dispose();
    _inputFocus.dispose();
    _listScroll.dispose();
    super.dispose();
  }

  Future<void> _loadSuggestions() async {
    try {
      final suggestions = await widget.loadSuggestions();
      if (!mounted) return;
      final ranked = suggestions.toList()..sort(compareClipTagUsage);
      setState(() {
        _frequent = ranked
            .where((tag) => tag.usageCount > 0)
            .take(4)
            .map((tag) => tag.name)
            .toList();
        _savedTags = ranked.map((tag) => tag.name).toList()
          ..sort(_compareNames);
      });
    } catch (_) {
      if (mounted) setState(() => _loadFailed = true);
    }
  }

  static int _compareNames(String a, String b) =>
      clipTagKey(a).compareTo(clipTagKey(b));

  List<String> _matches(String query) {
    final matches = <String, String>{
      for (final tag in _savedTags ?? const <String>[])
        if (clipTagKey(tag).contains(query)) clipTagKey(tag): tag,
      for (final entry in _selected.entries)
        if (entry.key.contains(query)) entry.key: entry.value,
    };
    final keys = matches.keys.toList()
      ..sort((a, b) => compareClipTagMatches(a, b, query));
    return [for (final key in keys) matches[key]!];
  }

  void _updateSearch() {
    if (_listScroll.hasClients) _listScroll.jumpTo(0);
    setState(() {});
  }

  void _clearSearch() {
    _input.clear();
    _updateSearch();
    _inputFocus.requestFocus();
  }

  void _setTag(String tag, bool selected) {
    if (_saving) return;
    final key = clipTagKey(tag);
    setState(() {
      if (selected) {
        _selected.putIfAbsent(key, () => tag);
      } else {
        _selected.remove(key);
      }
    });
  }

  void _selectFirstMatch() {
    if (_query.isEmpty) return;
    final matches = _matches(_query);
    if (matches.isNotEmpty) _setTag(matches.first, true);
  }

  void _createTag(String tag) {
    _setTag(tag, true);
    _clearSearch();
  }

  void _cancel() {
    if (!_saving) Navigator.of(context).pop();
  }

  Future<void> _save() async {
    if (_saving || !_hasChanges) return;
    final tags = _selected.values.toList();
    setState(() {
      _saving = true;
      _saveFailed = false;
    });
    try {
      await widget.onSave(tags);
      if (mounted) Navigator.of(context).pop();
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _saving = false;
        _saveFailed = true;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    return PopScope(
      canPop: !_saving,
      child: CallbackShortcuts(
        bindings: {const SingleActivator(LogicalKeyboardKey.escape): _cancel},
        child: PunkDialog(
          title: l10n.clipTagsEdit,
          maxWidth: 480,
          reservedHeight: 544,
          scrollable: false,
          actions: [
            CustomButton(
              text: MaterialLocalizations.of(context).cancelButtonLabel,
              style: CustomButtonStyle.accent,
              onTap: _saving ? null : _cancel,
            ),
            CustomButton(
              text: l10n.clipTagsSave,
              style: CustomButtonStyle.primary,
              loading: _saving,
              onTap: !_saving && _hasChanges ? _save : null,
            ),
          ],
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              _buildSelectedTags(context),
              const Gap(14),
              _buildSearch(context),
              const Gap(10),
              Flexible(
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxHeight: 274),
                  child: _buildSuggestions(context),
                ),
              ),
              if (_saveFailed) ...[
                const Gap(10),
                Semantics(
                  liveRegion: true,
                  child: Text(
                    l10n.clipTagsSaveFailed,
                    style: TextStyle(
                      color: Theme.of(context).colorScheme.error,
                    ),
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildSelectedTags(BuildContext context) {
    final theme = Theme.of(context);
    final l10n = context.l10n;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _sectionLabel(context, l10n.clipTagsSelected),
        const Gap(6),
        if (_selected.isEmpty)
          Text(
            l10n.clipTagsNoneSelected,
            style: TextStyle(color: theme.textColorSecondary),
          )
        else
          ConstrainedBox(
            constraints: const BoxConstraints(maxHeight: 72),
            child: PunkScrollView(
              fadeExtent: 8,
              thickness: 4,
              child: SingleChildScrollView(
                padding: const EdgeInsetsDirectional.only(end: 8),
                child: Wrap(
                  spacing: 6,
                  runSpacing: 4,
                  children: [
                    for (final tag in _selected.values)
                      ClipTagChip.removable(
                        key: ValueKey(clipTagKey(tag)),
                        label: tag,
                        removeLabel: l10n.clipTagsRemove(tag),
                        onRemove: _saving ? null : () => _setTag(tag, false),
                      ),
                  ],
                ),
              ),
            ),
          ),
      ],
    );
  }

  Widget _buildSearch(BuildContext context) {
    final l10n = context.l10n;
    return TextField(
      controller: _input,
      focusNode: _inputFocus,
      autofocus: true,
      enabled: !_saving,
      textInputAction: TextInputAction.done,
      onChanged: (_) => _updateSearch(),
      onEditingComplete: () {},
      onSubmitted: (_) => _selectFirstMatch(),
      decoration: InputDecoration(
        labelText: l10n.clipTagsEntryLabel,
        prefixIcon: const Center(
          widthFactor: 1,
          child: PunkIcon(PunkGlyph.search, size: 18),
        ),
        prefixIconConstraints: const BoxConstraints(minWidth: 42),
        suffixIconConstraints: const BoxConstraints(
          minWidth: 42,
          minHeight: 38,
        ),
        suffixIcon: _input.text.isEmpty
            ? null
            : RippleIcon(
                size: 16,
                padding: 11,
                tooltip: l10n.clipTagsClearSearch,
                onTap: _saving ? null : _clearSearch,
                iconWidget: const PunkIcon(PunkGlyph.close, size: 16),
              ),
      ),
    );
  }

  Widget _buildSuggestions(BuildContext context) {
    final theme = Theme.of(context);
    final l10n = context.l10n;
    final saved = _savedTags;
    final query = _query;
    final searching = query.isNotEmpty;
    final matches = searching ? _matches(query) : const <String>[];
    final canCreate =
        !_saving &&
        saved != null &&
        searching &&
        (matches.isEmpty || clipTagKey(matches.first) != query);

    final Widget results;
    if (_loadFailed) {
      results = Center(
        heightFactor: 1,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            _status(context, l10n.clipTagsLoadFailed),
            CustomButton(
              style: CustomButtonStyle.secondary,
              text: l10n.clipTagsRetry,
              onTap: _saving
                  ? null
                  : () {
                      setState(() => _loadFailed = false);
                      unawaited(_loadSuggestions());
                    },
            ),
          ],
        ),
      );
    } else if (saved == null) {
      results = Center(
        heightFactor: 1,
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 18),
          child: SizedBox.square(
            dimension: 20,
            child: PunkActivityIndicator(
              strokeWidth: 2,
              semanticsLabel: l10n.clipTagsLoading,
            ),
          ),
        ),
      );
    } else if (searching && matches.isEmpty) {
      results = _status(context, l10n.clipTagsNoMatches);
    } else if (!searching && saved.isEmpty) {
      results = _status(context, l10n.clipTagsNoneSaved);
    } else {
      final remaining = searching
          ? matches
          : saved.where((tag) => !_frequent.contains(tag)).toList();
      results = PunkScrollView(
        fadeExtent: 10,
        thumbVisibility: true,
        child: CustomScrollView(
          controller: _listScroll,
          shrinkWrap: true,
          slivers: [
            if (!searching && _frequent.isNotEmpty) ...[
              _listHeading(context, l10n.clipTagsFrequent),
              _tagList(_frequent),
            ],
            if (remaining.isNotEmpty) ...[
              if (!searching)
                _listHeading(
                  context,
                  _frequent.isEmpty ? l10n.clipTagsAll : l10n.clipTagsMore,
                ),
              _tagList(remaining),
            ],
          ],
        ),
      );
    }

    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Flexible(child: results),
        if (canCreate)
          Padding(
            padding: const EdgeInsets.all(6),
            child: Semantics(
              button: true,
              child: PunkAction(
                onTap: () => _createTag(_input.text.trim()),
                radius: 9,
                padding: const EdgeInsets.symmetric(
                  horizontal: 10,
                  vertical: 9,
                ),
                child: Row(
                  spacing: 10,
                  children: [
                    PunkIcon(PunkGlyph.add, size: 18, color: theme.accentColor),
                    Expanded(
                      child: Text(
                        l10n.clipTagsCreate(_input.text.trim()),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          color: theme.textColorPrimary,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
      ],
    );
  }

  Widget _status(BuildContext context, String text) => Semantics(
    liveRegion: true,
    child: Center(
      heightFactor: 1,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 18),
        child: Text(
          text,
          textAlign: TextAlign.center,
          style: TextStyle(color: Theme.of(context).textColorSecondary),
        ),
      ),
    ),
  );

  Widget _sectionLabel(BuildContext context, String text) => Semantics(
    header: true,
    child: Text(
      text,
      style: TextStyle(
        color: Theme.of(context).textColorSecondary,
        fontSize: 12,
        fontWeight: FontWeight.w600,
      ),
    ),
  );

  Widget _listHeading(BuildContext context, String text) => SliverToBoxAdapter(
    child: Padding(
      padding: const EdgeInsets.fromLTRB(14, 9, 14, 3),
      child: _sectionLabel(context, text),
    ),
  );

  Widget _tagList(List<String> tags) => SliverList.builder(
    itemCount: tags.length,
    itemBuilder: (context, index) {
      final theme = Theme.of(context);
      final tag = tags[index];
      final key = clipTagKey(tag);
      final selected = _selected.containsKey(key);
      return AnimatedContainer(
        key: ValueKey(key),
        duration: PunkMotion.duration(context),
        curve: Curves.easeOutCubic,
        margin: const EdgeInsets.symmetric(horizontal: 6),
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(9),
          color: selected ? theme.accentSubtle : Colors.transparent,
        ),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 8),
          child: PunkCheckbox(
            label: tag,
            value: selected,
            onChanged: _saving ? null : (value) => _setTag(tag, value),
          ),
        ),
      );
    },
  );
}
