import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

enum EmojiCategory {
  gaming,
  faces,
  hands,
  symbols,
  people,
  nature,
  food,
  travel,
  activities,
  objects,
  flags,
  components,
}

final class EmojiEntry {
  EmojiEntry._(this.value, this.name, String keywords)
    : _name = _normalize(name),
      _terms = ' ${_normalize('$name $keywords')}';

  final String value;
  final String name;
  final String _name;
  final String _terms;
}

final _separators = RegExp(r'[\s,:-]+');
String _normalize(String text) =>
    text.toLowerCase().replaceAll(_separators, ' ').trim();

final class EmojiCatalog {
  EmojiCatalog._(this._byValue, this._categories, this.quickPicks);

  static Future<EmojiCatalog> load() => rootBundle.loadStructuredData(
    'assets/emoji/catalog.json',
    (data) => compute(EmojiCatalog.parse, data),
  );

  factory EmojiCatalog.parse(String json) {
    final byValue = <String, EmojiEntry>{};
    final categories = <EmojiCategory, List<EmojiEntry>>{};
    final variants = <EmojiCategory, List<EmojiEntry>>{};
    final tone = RegExp(r'[\u{1F3FB}-\u{1F3FF}]', unicode: true);
    for (final row in jsonDecode(json) as List) {
      final [value, name, group, subgroup, keywords] = (row as List)
          .cast<String>();
      final category = switch (group) {
        'Smileys & Emotion' => EmojiCategory.faces,
        'People & Body' when subgroup.startsWith('hand') => EmojiCategory.hands,
        'People & Body' => EmojiCategory.people,
        'Component' => EmojiCategory.components,
        'Animals & Nature' => EmojiCategory.nature,
        'Food & Drink' => EmojiCategory.food,
        'Travel & Places' => EmojiCategory.travel,
        'Activities' => EmojiCategory.activities,
        'Objects' => EmojiCategory.objects,
        'Symbols' => EmojiCategory.symbols,
        'Flags' => EmojiCategory.flags,
        _ => throw FormatException('Unknown emoji group: $group'),
      };
      final item = EmojiEntry._(value, name, keywords);
      byValue[value] = item;
      // Keep the first rows varied while retaining every tone combination.
      final target = group == 'People & Body' && tone.hasMatch(value)
          ? variants
          : categories;
      (target[category] ??= []).add(item);
    }
    variants.forEach((category, items) => categories[category]!.addAll(items));

    List<EmojiEntry> picks(String list) =>
        List.unmodifiable(list.split(' ').map((value) => byValue[value]!));
    categories[EmojiCategory.gaming] = picks(
      '🎮 🕹️ 🎯 🏆 🥇 🏁 ⚡ 🚀 💥 💣 🛡️ ⚔️ 👑 💎 🧩 🎲 👾 🤖 👻 🐉 🥷 🎧 🎬 📸',
    );
    categories.updateAll((_, items) => List.unmodifiable(items));
    return EmojiCatalog._(
      byValue,
      categories,
      picks('🔥 😂 💀 👀 🤯 👏 💯 ❤️'),
    );
  }

  final Map<String, EmojiEntry> _byValue;
  final Map<EmojiCategory, List<EmojiEntry>> _categories;
  final List<EmojiEntry> quickPicks;

  EmojiEntry? lookup(String value) => _byValue[value];

  List<EmojiEntry> entries(EmojiCategory category) => _categories[category]!;

  static const _aliases = {
    'gg': ['🏆', '👏', '🤝'],
    'clutch': ['🎯', '🏆'],
    'rip': ['💀'],
    'headshot': ['🎯'],
    'gamepad': ['🎮'],
  };

  List<EmojiEntry> search(String query) {
    final raw = query.trim();
    final emoji = lookup(raw) ?? lookup('$raw\uFE0F');
    if (emoji != null) return [emoji];
    final text = _normalize(raw);
    if (text.isEmpty) return const [];
    for (final category in EmojiCategory.values) {
      if (category.name == text) return entries(category);
    }

    // Match word prefixes so "gg" doesn't pick up "egg" or "shrugging".
    final words = text.split(' ').map((word) => ' $word').toList();
    final exact = <EmojiEntry>[];
    final names = <EmojiEntry>[];
    final matches = <EmojiEntry>[];
    for (final entry in _byValue.values) {
      if (entry._name == text) {
        exact.add(entry);
      } else if (entry._name.startsWith(text)) {
        names.add(entry);
      } else if (words.every(entry._terms.contains)) {
        matches.add(entry);
      }
    }
    return <EmojiEntry>{
      ...exact,
      for (final value in _aliases[text] ?? const <String>[]) _byValue[value]!,
      ...names,
      ...matches,
    }.toList();
  }
}
