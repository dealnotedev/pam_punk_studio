/// A later editor owns this index. Built-in items can still be used.
final class NewerLibraryException extends FormatException {
  const NewerLibraryException() : super('Library saved by a newer editor');
}
