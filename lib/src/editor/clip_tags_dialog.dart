import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pam_punk_icons/pam_punk_icons.dart';

import '../../l10n/l10n.dart';
import '../app/ui/buttons.dart';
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
      final ranked = suggestions.toList()
        ..sort((a, b) {
          final byUsage = b.usageCount.compareTo(a.usageCount);
          return byUsage != 0 ? byUsage : _compareNames(a.name, b.name);
        });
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

  static int _matchRank(String key, String query) {
    if (key == query) return 0;
    return key.startsWith(query) ? 1 : 2;
  }

  List<String> _matches(String query) {
    final matches = <String, String>{
      for (final tag in _savedTags ?? const <String>[])
        if (clipTagKey(tag).contains(query)) clipTagKey(tag): tag,
      for (final entry in _selected.entries)
        if (entry.key.contains(query)) entry.key: entry.value,
    };
    final keys = matches.keys.toList()
      ..sort((a, b) {
        final byMatch = _matchRank(a, query).compareTo(_matchRank(b, query));
        return byMatch != 0 ? byMatch : a.compareTo(b);
      });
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
    return PopScope(
      canPop: !_saving,
      child: CallbackShortcuts(
        bindings: {const SingleActivator(LogicalKeyboardKey.escape): _cancel},
        child: Dialog(
          insetPadding: const EdgeInsets.all(16),
          backgroundColor: Colors.transparent,
          elevation: 0,
          // Keep the search field in place as the results panel changes height.
          child: SizedBox(
            width: 480,
            height: 544,
            child: Align(
              alignment: Alignment.topCenter,
              child: _buildSurface(context),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildSurface(BuildContext context) {
    final theme = Theme.of(context);
    final l10n = context.l10n;
    return Material(
      color: theme.surfaceSecondary,
      elevation: 24,
      shape: BeveledRectangleBorder(
        borderRadius: const BorderRadius.only(
          topRight: Radius.circular(12),
          bottomLeft: Radius.circular(12),
        ),
        side: BorderSide(color: theme.border),
      ),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(22, 18, 22, 16),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Semantics(
              header: true,
              child: Text(
                l10n.clipTagsEdit,
                style: theme.textTheme.headlineSmall?.copyWith(
                  fontWeight: FontWeight.w600,
                  color: theme.textColorPrimary,
                ),
              ),
            ),
            const SizedBox(height: 16),
            _buildSelectedTags(context),
            const SizedBox(height: 14),
            _buildSearch(context),
            const SizedBox(height: 10),
            Flexible(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxHeight: 274),
                child: _buildSuggestions(context),
              ),
            ),
            if (_saveFailed)
              Padding(
                padding: const EdgeInsets.only(top: 10),
                child: Semantics(
                  liveRegion: true,
                  child: Text(
                    l10n.clipTagsSaveFailed,
                    style: TextStyle(color: theme.colorScheme.error),
                  ),
                ),
              ),
            const SizedBox(height: 14),
            Row(
              mainAxisAlignment: MainAxisAlignment.end,
              children: [
                TextButton(
                  onPressed: _saving ? null : _cancel,
                  child: Text(
                    MaterialLocalizations.of(context).cancelButtonLabel,
                  ),
                ),
                const SizedBox(width: 10),
                CustomButton(
                  text: l10n.clipTagsSave,
                  style: CustomButtonStyle.primary,
                  loading: _saving,
                  onTap: !_saving && _hasChanges ? _save : null,
                ),
              ],
            ),
          ],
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
        const SizedBox(height: 6),
        if (_selected.isEmpty)
          Text(
            l10n.clipTagsNoneSelected,
            style: TextStyle(color: theme.textColorSecondary),
          )
        else
          ConstrainedBox(
            constraints: const BoxConstraints(maxHeight: 72),
            child: SingleChildScrollView(
              child: Wrap(
                spacing: 6,
                runSpacing: 4,
                children: [
                  for (final tag in _selected.values)
                    InputChip(
                      key: ValueKey(clipTagKey(tag)),
                      label: Text(
                        tag,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                      labelStyle: TextStyle(color: theme.textColorPrimary),
                      backgroundColor: theme.accentSubtle,
                      isEnabled: !_saving,
                      visualDensity: VisualDensity.compact,
                      materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                      deleteIcon: PunkIcon(
                        PunkGlyph.close,
                        size: 14,
                        color: theme.textColorSecondary,
                      ),
                      deleteButtonTooltipMessage: l10n.clipTagsRemove(tag),
                      onDeleted: _saving ? null : () => _setTag(tag, false),
                    ),
                ],
              ),
            ),
          ),
      ],
    );
  }

  Widget _buildSearch(BuildContext context) {
    final theme = Theme.of(context);
    final l10n = context.l10n;
    final border = OutlineInputBorder(
      borderRadius: BorderRadius.circular(6),
      borderSide: BorderSide(color: theme.border),
    );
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
        filled: true,
        fillColor: theme.inputBackground,
        border: border,
        enabledBorder: border,
        focusedBorder: border.copyWith(
          borderSide: BorderSide(color: theme.accentColor),
        ),
        isDense: true,
        prefixIcon: const Center(
          widthFactor: 1,
          child: PunkIcon(PunkGlyph.search, size: 18),
        ),
        prefixIconConstraints: const BoxConstraints(minWidth: 42),
        suffixIcon: _input.text.isEmpty
            ? null
            : IconButton(
                tooltip: l10n.clipTagsClearSearch,
                onPressed: _saving ? null : _clearSearch,
                icon: const PunkIcon(PunkGlyph.close, size: 16),
                constraints: const BoxConstraints(minWidth: 42, minHeight: 38),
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
            TextButton(
              onPressed: _saving
                  ? null
                  : () {
                      setState(() => _loadFailed = false);
                      unawaited(_loadSuggestions());
                    },
              child: Text(l10n.clipTagsRetry),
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
            child: CircularProgressIndicator(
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
      results = Scrollbar(
        controller: _listScroll,
        thumbVisibility: true,
        child: ScrollConfiguration(
          behavior: ScrollConfiguration.of(context).copyWith(scrollbars: false),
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
              const SliverToBoxAdapter(child: SizedBox(height: 4)),
            ],
          ),
        ),
      );
    }

    return Material(
      color: theme.inputBackground,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(6),
        side: BorderSide(color: theme.border),
      ),
      clipBehavior: Clip.antiAlias,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Flexible(child: results),
          if (canCreate) ...[
            Divider(height: 1, color: theme.border),
            ListTile(
              dense: true,
              leading: PunkIcon(
                PunkGlyph.add,
                size: 18,
                color: theme.accentColor,
              ),
              tileColor: theme.accentSubtle,
              textColor: theme.textColorPrimary,
              contentPadding: const EdgeInsets.symmetric(horizontal: 14),
              horizontalTitleGap: 10,
              minLeadingWidth: 18,
              title: Text(
                l10n.clipTagsCreate(_input.text.trim()),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(fontWeight: FontWeight.w600),
              ),
              onTap: () => _createTag(_input.text.trim()),
            ),
          ],
        ],
      ),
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
      return CheckboxListTile(
        key: ValueKey(key),
        value: selected,
        onChanged: _saving ? null : (value) => _setTag(tag, value ?? false),
        selected: selected,
        selectedTileColor: theme.accentSubtle,
        activeColor: theme.accentColor,
        checkColor: theme.textColorPrimaryInverted,
        controlAffinity: ListTileControlAffinity.leading,
        contentPadding: const EdgeInsets.symmetric(horizontal: 4),
        dense: true,
        visualDensity: VisualDensity.compact,
        title: Text(
          tag,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(
            color: theme.textColorPrimary,
            fontSize: 14,
            fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
          ),
        ),
      );
    },
  );
}
