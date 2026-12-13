typedef ClipTagSuggestion = ({String name, int usageCount});

String clipTagKey(String tag) => tag.trim().toLowerCase();

int compareClipTagUsage(ClipTagSuggestion a, ClipTagSuggestion b) {
  final byCount = b.usageCount.compareTo(a.usageCount);
  return byCount != 0
      ? byCount
      : clipTagKey(a.name).compareTo(clipTagKey(b.name));
}

/// Rank matching normalized keys identically in the editor and gallery.
int compareClipTagMatches(String a, String b, String query) {
  int rank(String key) {
    if (key == query) return 0;
    return key.startsWith(query) ? 1 : 2;
  }

  final byMatch = rank(a).compareTo(rank(b));
  return byMatch != 0 ? byMatch : a.compareTo(b);
}

List<String> normalizeClipTags(Iterable<String> tags) {
  final names = <String, String>{};
  for (final tag in tags) {
    final name = tag.trim();
    if (name.isNotEmpty) names.putIfAbsent(clipTagKey(name), () => name);
  }
  return List.unmodifiable(names.values);
}
