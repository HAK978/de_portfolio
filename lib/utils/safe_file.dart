import 'dart:convert';
import 'dart:io';

/// Replaces [file]'s contents in one step, so being closed halfway through
/// leaves the old contents instead of half of the new ones.
Future<void> writeWhole(File file, String contents) => writeWholeBytes(file, utf8.encode(contents));

/// Like [writeWhole], for files that aren't text.
Future<void> writeWholeBytes(File file, List<int> contents) async {
  final draft = File('${file.path}.tmp');
  await draft.writeAsBytes(contents, flush: true);
  await draft.rename(file.path);
}
