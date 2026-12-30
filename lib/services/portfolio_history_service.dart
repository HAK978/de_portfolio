import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:intl/intl.dart';
import 'package:path_provider/path_provider.dart';

import '../utils/safe_file.dart';

/// What everything together was worth, and how many items that was. Older
/// versions didn't save the Buff163 total (before 1.5.0) or the inventory's
/// share of the Steam total (before 1.7.0).
typedef PortfolioTotal = ({
  double steam,
  double csfloat,
  double? buff,
  double? inventory,
  int items,
});

Map<String, dynamic> totalToJson(PortfolioTotal total) => {
  'steam': _cents(total.steam),
  'csfloat': _cents(total.csfloat),
  if (total.buff case final buff?) 'buff': _cents(buff),
  if (total.inventory case final inventory?) 'inventory': _cents(inventory),
  'items': total.items,
};

PortfolioTotal totalFromJson(Map<String, dynamic> json) => (
  steam: (json['steam'] as num).toDouble(),
  csfloat: (json['csfloat'] as num).toDouble(),
  buff: (json['buff'] as num?)?.toDouble(),
  inventory: (json['inventory'] as num?)?.toDouble(),
  items: (json['items'] as num).toInt(),
);

double _cents(double value) => (value * 100).roundToDouble() / 100;

/// Keeps one portfolio total per day, so a value chart has history to show.
///
/// One file per Steam account, backed up to the cloud (see historyBackupProvider):
/// `{"2026-12-22": {"steam": 1234.56, "csfloat": 1101.2, "buff": 1088.4,
/// "inventory": 420.1, "items": 2811}}`
class PortfolioHistoryService {
  static final _dayFormat = DateFormat('yyyy-MM-dd');

  Future<void> _lastSave = Future.value();

  Future<File> _file(String steamId) async =>
      File('${(await getApplicationDocumentsDirectory()).path}/portfolio_history_$steamId.json');

  /// The saved totals by day, oldest first. Throws if the file is unreadable,
  /// so that [record] can't replace history it failed to load.
  Future<Map<String, PortfolioTotal>> load(String steamId) async {
    final file = await _file(steamId);
    if (!file.existsSync()) return {};
    final days = jsonDecode(await file.readAsString()) as Map<String, dynamic>;
    return {
      for (final MapEntry(key: day, value: total) in days.entries)
        day: totalFromJson(total as Map<String, dynamic>),
    };
  }

  Future<void> _save(String steamId, Map<String, PortfolioTotal> days) async {
    final inOrder = days.keys.toList()..sort();
    await writeWhole(
      await _file(steamId),
      jsonEncode({for (final day in inOrder) day: totalToJson(days[day]!)}),
    );
  }

  static String dayOf(DateTime time) => _dayFormat.format(time);

  /// Adds the days in [backup] that this phone doesn't have. Returns the days
  /// the backup is missing.
  Future<Map<String, PortfolioTotal>> mergeBackup(
    String steamId,
    Map<String, PortfolioTotal> backup,
  ) async {
    var missing = <String, PortfolioTotal>{};
    await (_lastSave = _lastSave.then((_) async {
      try {
        final days = await load(steamId);
        missing = {
          for (final MapEntry(:key, :value) in days.entries)
            if (!backup.containsKey(key)) key: value,
        };
        if (backup.keys.any((day) => !days.containsKey(day))) {
          await _save(steamId, {...backup, ...days});
        }
      } catch (e) {
        debugPrint('Could not merge the history backup: $e');
      }
    }));
    return missing;
  }

  /// Saves [total] for the day [at] falls on, replacing an earlier one from
  /// the same day.
  Future<void> record(String steamId, PortfolioTotal total, {required DateTime at}) =>
      // One at a time: each save adds to what the one before it wrote.
      _lastSave = _lastSave.then((_) => _record(steamId, total, at));

  Future<void> _record(String steamId, PortfolioTotal total, DateTime at) async {
    try {
      final days = await load(steamId);
      days[dayOf(at)] = total;
      await _save(steamId, days);
    } catch (e) {
      debugPrint('Could not save the portfolio total: $e');
    }
  }
}
