import 'dart:convert';

import 'package:flutter/widgets.dart';
import 'package:home_widget/home_widget.dart';
import 'package:uuid/uuid.dart';

import '../data/database_helper.dart';
import '../models/bathroom_log.dart';
import '../models/favorite_place.dart';
import '../models/stats_summary.dart';
import 'location_service.dart';
import 'settings_service.dart';

const String kAndroidWidgetProvider = 'TronoWidgetProvider';
const String kWidgetTimerStartKey = 'timer_start_ms';
const String kWidgetTodayDateKey = 'today_date';
const String kWidgetPendingLogsKey = 'pending_widget_logs';

/// Durable pending log entry written natively by `TronoWidgetProvider.kt`
/// so widget taps are never lost even when Android Doze/Standby kills the
/// background Flutter isolate.
class PendingWidgetLog {
  const PendingWidgetLog({
    required this.id,
    required this.type,
    required this.timestamp,
    this.durationSeconds,
  });

  final String id;
  final BathroomType type;
  final DateTime timestamp;
  final int? durationSeconds;

  BathroomLog toBathroomLog({required ShareLevel defaultShareLevel}) {
    return BathroomLog(
      id: id,
      type: type,
      timestamp: timestamp,
      durationSeconds: durationSeconds,
      shareLevel: defaultShareLevel,
      createdAt: timestamp,
      updatedAt: timestamp,
    );
  }

  Map<String, dynamic> toJson() => {
    'id': id,
    'type': type.dbValue,
    'timestampMs': timestamp.millisecondsSinceEpoch,
    if (durationSeconds != null && durationSeconds! > 0)
      'durationSeconds': durationSeconds,
  };

  static List<PendingWidgetLog> decodeQueue(String? raw) {
    if (raw == null || raw.trim().isEmpty) return const [];
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! List) return const [];
      final out = <PendingWidgetLog>[];
      for (final item in decoded) {
        if (item is! Map) continue;
        final id = (item['id'] as String?)?.trim() ?? '';
        final typeRaw = (item['type'] as String?)?.trim() ?? 'poop';
        final tsRaw = item['timestampMs'];
        final tsMs = tsRaw is int
            ? tsRaw
            : (tsRaw is num ? tsRaw.toInt() : null);
        if (id.isEmpty || tsMs == null || tsMs <= 0) continue;
        final durRaw = item['durationSeconds'];
        int? dur = durRaw is int
            ? durRaw
            : (durRaw is num ? durRaw.toInt() : null);
        if (dur != null) {
          if (dur <= 0) {
            dur = null;
          } else if (dur > WidgetLogPayload.maxDurationSeconds) {
            dur = WidgetLogPayload.maxDurationSeconds;
          }
        }
        out.add(
          PendingWidgetLog(
            id: id,
            type: BathroomType.fromDb(typeRaw),
            timestamp: DateTime.fromMillisecondsSinceEpoch(tsMs),
            durationSeconds: dur,
          ),
        );
      }
      return out;
    } catch (_) {
      return const [];
    }
  }

  static String encodeQueue(List<PendingWidgetLog> items) {
    return jsonEncode(items.map((e) => e.toJson()).toList());
  }
}

/// Parsed payload from Android Home Screen Widget background callback URIs,
/// e.g. `trono://log?type=poop&id=<uuid>&ts=<ms>&duration=245`.
class WidgetLogPayload {
  const WidgetLogPayload({
    required this.type,
    this.id,
    this.timestamp,
    this.durationSeconds,
  });

  /// Cap recorded durations at 4 hours to protect against forgotten timers.
  static const int maxDurationSeconds = 14400;

  final BathroomType type;
  final String? id;
  final DateTime? timestamp;
  final int? durationSeconds;

  static WidgetLogPayload? tryParseUri(Uri? uri) {
    if (uri == null) return null;
    final typeParam = uri.queryParameters['type'];
    if (typeParam == null || typeParam.trim().isEmpty) return null;

    final rawId = uri.queryParameters['id']?.trim();
    final id = (rawId != null && rawId.isNotEmpty) ? rawId : null;

    DateTime? timestamp;
    final rawTs = uri.queryParameters['ts']?.trim();
    if (rawTs != null && rawTs.isNotEmpty) {
      final parsedTs = int.tryParse(rawTs);
      if (parsedTs != null && parsedTs > 0) {
        timestamp = DateTime.fromMillisecondsSinceEpoch(parsedTs);
      }
    }

    int? duration;
    final rawDuration = uri.queryParameters['duration'];
    if (rawDuration != null) {
      final parsed = int.tryParse(rawDuration.trim());
      if (parsed != null && parsed > 0) {
        duration = parsed > maxDurationSeconds ? maxDurationSeconds : parsed;
      }
    }

    return WidgetLogPayload(
      type: BathroomType.fromDb(typeParam),
      id: id,
      timestamp: timestamp,
      durationSeconds: duration,
    );
  }
}

/// Background entrypoint invoked when the user taps "+1" or finishes the live
/// timer directly on the Android Home Screen Widget.
///
/// Performance-first order:
/// 1. Writes the BathroomLog to SQLite immediately (0ms) so it is never lost.
/// 2. Syncs updated widget stats right away.
/// 3. Enriches the saved row with silent GPS + Favorite Place match afterwards.
@pragma('vm:entry-point')
Future<void> tronoWidgetBackgroundCallback(Uri? uri) async {
  final payload = WidgetLogPayload.tryParseUri(uri);
  if (payload == null) return;
  WidgetsFlutterBinding.ensureInitialized();

  final settings = SettingsService();
  await settings.init();

  final ts = payload.timestamp ?? DateTime.now();
  final log = BathroomLog(
    id: payload.id ?? const Uuid().v4(),
    type: payload.type,
    timestamp: ts,
    durationSeconds: payload.durationSeconds,
    shareLevel: settings.defaultShareLevel,
    createdAt: ts,
    updatedAt: ts,
  );

  // 1. Persist immediately to SQLite before any slow GPS work
  final repo = LocalBathroomRepository.instance;
  await repo.upsertLog(log);
  await WidgetSyncService.removePendingWidgetLogId(log.id);

  // 2. Sync accurate stats + today_date back to the widget immediately
  final allLogs = await repo.getAllLogs();
  final stats = StatsCalculator.calculate(
    allLogs,
    homeLat: settings.homeLat,
    homeLng: settings.homeLng,
  );
  await WidgetSyncService.syncStats(stats, lastType: payload.type);

  // 3. Optional non-blocking silent GPS + Favorite Place enrichment
  if (settings.autoGpsEnabled) {
    final pos = await LocationService.tryGetPositionSilently();
    if (pos != null) {
      final matched = FavoritePlacesEngine.matchPlace(
        pos.latitude,
        pos.longitude,
        settings.favoritePlaces,
      );
      final locKind = matched?.locationKind ??
          LocationService.classifyAgainstBases(
            pos.latitude,
            pos.longitude,
            homeLat: settings.homeLat,
            homeLng: settings.homeLng,
            workLat: settings.workLat,
            workLng: settings.workLng,
          );
      final enriched = log.copyWith(
        latitude: pos.latitude,
        longitude: pos.longitude,
        locationKind: locKind,
        placeLabel: matched?.name,
        updatedAt: DateTime.now(),
      );
      await repo.upsertLog(enriched);
    }
  }
}

class WidgetSyncService {
  static String? _lastStatsSignature;

  static String formatDateKey(DateTime dt) {
    final y = dt.year.toString().padLeft(4, '0');
    final m = dt.month.toString().padLeft(2, '0');
    final d = dt.day.toString().padLeft(2, '0');
    return '$y-$m-$d';
  }

  static Future<void> initialize() async {
    try {
      await HomeWidget.registerInteractivityCallback(
        tronoWidgetBackgroundCallback,
      );
    } catch (e) {
      debugPrint('HomeWidget init skipped: $e');
    }
  }

  static Future<void> syncStats(
    StatsSummary stats, {
    BathroomType? lastType,
    DateTime? now,
  }) async {
    final dateKey = formatDateKey(now ?? DateTime.now());
    final avgStr = stats.weeklyAvg.avgPoopPerDay.toStringAsFixed(1);
    final signature =
        '$dateKey|${stats.todayTotal}|${stats.todayPoop}|$avgStr|${stats.currentStreak}|${lastType?.dbValue}';
    if (_lastStatsSignature == signature) return;

    try {
      await Future.wait([
        HomeWidget.saveWidgetData<String>(kWidgetTodayDateKey, dateKey),
        HomeWidget.saveWidgetData<int>('today_count', stats.todayTotal),
        HomeWidget.saveWidgetData<int>('today_poop', stats.todayPoop),
        HomeWidget.saveWidgetData<String>('avg_daily', avgStr),
        HomeWidget.saveWidgetData<int>('streak', stats.currentStreak),
        if (lastType != null)
          HomeWidget.saveWidgetData<String>('last_emoji', lastType.emoji),
      ]);
      await HomeWidget.updateWidget(
        androidName: kAndroidWidgetProvider,
        qualifiedAndroidName: 'com.trono.trono.$kAndroidWidgetProvider',
      );
      _lastStatsSignature = signature;
    } catch (e) {
      debugPrint('HomeWidget sync skipped: $e');
    }
  }

  /// Syncs the active live timer start timestamp (epoch ms) to the Android
  /// Home Screen Widget so its native `<Chronometer>` stays 2-way synced.
  static Future<void> syncTimerState(DateTime? timerStart) async {
    try {
      await HomeWidget.saveWidgetData<int>(
        kWidgetTimerStartKey,
        timerStart?.millisecondsSinceEpoch ?? 0,
      );
      await HomeWidget.updateWidget(
        androidName: kAndroidWidgetProvider,
        qualifiedAndroidName: 'com.trono.trono.$kAndroidWidgetProvider',
      );
    } catch (e) {
      debugPrint('HomeWidget timer sync skipped: $e');
    }
  }

  /// Reads the active timer start timestamp stored by the Android widget, or
  /// `null` if no widget timer is running.
  static Future<DateTime?> readWidgetTimerStart() async {
    try {
      final raw = await HomeWidget.getWidgetData<int>(kWidgetTimerStartKey);
      if (raw == null || raw <= 0) return null;
      return DateTime.fromMillisecondsSinceEpoch(raw);
    } catch (_) {
      return null;
    }
  }

  /// Removes a single log ID from the native pending queue once persisted.
  static Future<void> removePendingWidgetLogId(String id) async {
    try {
      final raw = await HomeWidget.getWidgetData<String>(kWidgetPendingLogsKey);
      final items = PendingWidgetLog.decodeQueue(raw);
      if (items.isEmpty) return;
      final remaining = items.where((e) => e.id != id).toList();
      if (remaining.length == items.length) return;
      await HomeWidget.saveWidgetData<String>(
        kWidgetPendingLogsKey,
        remaining.isEmpty ? '' : PendingWidgetLog.encodeQueue(remaining),
      );
    } catch (_) {}
  }

  /// Drains any pending logs queued natively by `TronoWidgetProvider.kt` into
  /// SQLite (idempotent by `id`) so widget taps are never lost after Doze.
  static Future<List<BathroomLog>> drainPendingWidgetLogs(
    BathroomRepository repo,
    SettingsService settings, {
    Future<String?> Function()? readRawQueue,
    Future<void> Function(String value)? writeRawQueue,
  }) async {
    try {
      final raw = readRawQueue != null
          ? await readRawQueue()
          : await HomeWidget.getWidgetData<String>(kWidgetPendingLogsKey);
      final pending = PendingWidgetLog.decodeQueue(raw);
      if (pending.isEmpty) return const [];

      final drained = <BathroomLog>[];
      for (final item in pending) {
        final log = item.toBathroomLog(
          defaultShareLevel: settings.defaultShareLevel,
        );
        await repo.upsertLog(log);
        drained.add(log);
      }

      if (writeRawQueue != null) {
        await writeRawQueue('');
      } else {
        await HomeWidget.saveWidgetData<String>(kWidgetPendingLogsKey, '');
      }
      _lastStatsSignature = null;
      return drained;
    } catch (_) {
      return const [];
    }
  }
}
