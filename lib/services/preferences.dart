import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path_provider/path_provider.dart';

import '../utils/safe_file.dart';

/// Small choices the app remembers between launches, such as sorting and
/// hidden amounts.
///
/// They're loaded before the first screen opens, so reading one never waits.
class Preferences {
  /// Without a [file] they last only until the app closes.
  Preferences({Map<String, Object?> saved = const {}, File? file})
      : _values = {...saved},
        _file = file;

  final Map<String, Object?> _values;
  final File? _file;
  bool _changed = false;
  Future<void>? _saving;

  static Future<Preferences> load() async {
    File? file;
    try {
      final dir = await getApplicationDocumentsDirectory();
      file = File('${dir.path}/preferences.json');
      if (!file.existsSync()) return Preferences(file: file);
      final saved = jsonDecode(await file.readAsString()) as Map<String, dynamic>;
      return Preferences(saved: saved, file: file);
    } catch (e) {
      debugPrint('Could not load preferences: $e');
      return Preferences(file: file);
    }
  }

  bool readBool(String key, {required bool or}) {
    final value = _values[key];
    return value is bool ? value : or;
  }

  double readDouble(String key, {required double or}) {
    final value = _values[key];
    return value is num ? value.toDouble() : or;
  }

  /// An enum saved by name. A name this version doesn't know gives [or].
  T readEnum<T extends Enum>(String key, List<T> options, {required T or}) =>
      options.asNameMap()[_values[key]] ?? or;

  void write(String key, Object value) {
    if (_values[key] == value) return;
    _values[key] = value;
    _changed = true;
    _saving ??= _save().whenComplete(() => _saving = null);
  }

  void writeEnum(String key, Enum value) => write(key, value.name);

  /// Changes made during a save go into one more save after it, so dragging a
  /// slider doesn't write the file for every step.
  Future<void> _save() async {
    final file = _file;
    if (file == null) return;
    while (_changed) {
      _changed = false;
      try {
        await writeWhole(file, jsonEncode(_values));
      } catch (e) {
        debugPrint('Could not save preferences: $e');
      }
    }
  }

  /// Completes once everything written so far is on disk.
  @visibleForTesting
  Future<void> get saved => _saving ?? Future.value();
}
