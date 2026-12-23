/// The full menu and the editor's recording list share the same width.
enum LibraryLayout {
  compact(96),
  wide(248);

  const LibraryLayout(this.paneWidth);
  final double paneWidth;

  static LibraryLayout forWidth(double width) => width < 1000 ? compact : wide;
}
