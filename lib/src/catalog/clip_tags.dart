typedef ClipTagSuggestion = ({String name, int usageCount});

String clipTagKey(String tag) => tag.trim().toLowerCase();

List<String> normalizeClipTags(Iterable<String> tags) {
  final names = <String, String>{};
  for (final tag in tags) {
    final name = tag.trim();
    if (name.isNotEmpty) names.putIfAbsent(clipTagKey(name), () => name);
  }
  return List.unmodifiable(names.values);
}
