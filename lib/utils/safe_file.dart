import 'dart:io';

/// Replaces [file]'s contents in one step, so being closed halfway through
/// leaves the old contents instead of half of the new ones.
Future<void> writeWhole(File file, String contents) async {
  final draft = File('${file.path}.tmp');
  await draft.writeAsString(contents, flush: true);
  await draft.rename(file.path);
}
