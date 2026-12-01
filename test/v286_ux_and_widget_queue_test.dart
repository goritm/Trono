import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:trono/data/database_helper.dart';
import 'package:trono/l10n/app_strings.dart';
import 'package:trono/models/achievement.dart';
import 'package:trono/models/bathroom_log.dart';
import 'package:trono/models/insights.dart';
import 'package:trono/models/social_models.dart';
import 'package:trono/models/stats_summary.dart';
import 'package:trono/services/settings_service.dart';
import 'package:trono/services/widget_sync_service.dart';
import 'package:trono/theme/app_theme.dart';
import 'package:trono/widgets/log_detail_sheet.dart';
import 'package:trono/widgets/log_tile.dart';

class _MemRepo implements BathroomRepository {
  final Map<String, BathroomLog> _map = {};

  @override
  Future<void> clearAll() async => _map.clear();

  @override
  Future<void> softDeleteLog(String id) async => _map.remove(id);

  @override
  Future<List<BathroomLog>> getAllLogs() async => _map.values.toList();

  @override
  Future<List<BathroomLog>> getAllLogsIncludingDeleted() async =>
      _map.values.toList();

  @override
  Future<List<BathroomLog>> getPendingSyncLogs() async =>
      _map.values.toList();

  @override
  Future<void> markLogsSynced(List<String> ids) async {}

  @override
  Future<void> upsertLog(BathroomLog log) async => _map[log.id] = log;

  @override
  Future<void> upsertLogsBatch(List<BathroomLog> logs) async {
    for (final l in logs) {
      _map[l.id] = l;
    }
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('v2.8.6 Durable Widget Queue, False Alarms, Form UX & Reactions', () {
    test('PendingWidgetLog encodes/decodes cleanly and drains idempotently into SQLite', () async {
      SharedPreferences.setMockInitialValues({});
      final settings = SettingsService();
      await settings.init();
      final repo = _MemRepo();

      final t1 = DateTime(2026, 11, 30, 9, 15);
      final t2 = DateTime(2026, 11, 30, 14, 30);
      String storedQueue = PendingWidgetLog.encodeQueue([
        PendingWidgetLog(id: 'wid-1', type: BathroomType.poop, timestamp: t1),
        PendingWidgetLog(
          id: 'wid-2',
          type: BathroomType.poop,
          timestamp: t2,
          durationSeconds: 312,
        ),
      ]);

      final drained = await WidgetSyncService.drainPendingWidgetLogs(
        repo,
        settings,
        readRawQueue: () async => storedQueue,
        writeRawQueue: (v) async => storedQueue = v,
      );

      expect(drained.length, 2);
      expect(storedQueue, isEmpty);
      final all = await repo.getAllLogs();
      expect(all.length, 2);
      expect(all.firstWhere((l) => l.id == 'wid-2').durationSeconds, 312);

      // Re-draining same ID is idempotent (zero duplicates)
      final dupRaw = PendingWidgetLog.encodeQueue([
        PendingWidgetLog(id: 'wid-1', type: BathroomType.poop, timestamp: t1),
      ]);
      await WidgetSyncService.drainPendingWidgetLogs(
        repo,
        settings,
        readRawQueue: () async => dupRaw,
        writeRawQueue: (_) async {},
      );
      expect((await repo.getAllLogs()).length, 2);
    });

    test('WidgetLogPayload parses id, ts, and duration from widget URI', () {
      final ts = DateTime(2026, 11, 30, 10, 0).millisecondsSinceEpoch;
      final payload = WidgetLogPayload.tryParseUri(
        Uri.parse('trono://log?type=poop&id=abc-123&ts=$ts&duration=240'),
      );
      expect(payload, isNotNull);
      expect(payload!.id, 'abc-123');
      expect(payload.timestamp?.millisecondsSinceEpoch, ts);
      expect(payload.durationSeconds, 240);
    });

    test('falseAlarm logs are strictly informational and excluded from stats, earnings, and streaks', () {
      final now = DateTime(2026, 11, 30, 12, 0);
      final falseAlarm = BathroomLog(
        id: 'fa-1',
        type: BathroomType.falseAlarm,
        timestamp: now,
        locationKind: LocationKind.work,
        durationSeconds: 600,
        createdAt: now,
        updatedAt: now,
      );

      final stats = StatsCalculator.calculate([falseAlarm], now: now);
      expect(stats.todayTotal, 0);
      expect(stats.todayPoop, 0);
      expect(stats.currentStreak, 0);
      expect(stats.dailyCounts, isEmpty);
      expect(stats.peakHour, isNull);
      expect(stats.totalBathroomSeconds, 0);

      expect(
        InsightsEngine.calculateLogEarnings(falseAlarm, hourlyRate: 20.0),
        isNull,
      );
      final paid = InsightsEngine.calculatePaidOnThrone(
        [falseAlarm],
        hourlyRate: 20.0,
        now: now,
      );
      expect(paid.workVisitsTotal, 0);
      expect(paid.earnedThisMonth, 0.0);

      final gam = GamificationEngine.evaluate([falseAlarm]);
      expect(gam.totalXp, 0);
    });

    test('kReactionEmojis has 7 clean single-row emojis without exploding head', () {
      expect(kReactionEmojis, ['👑', '🔥', '💀', '👏', '😭', '😂', '🫡']);
      expect(kReactionEmojis, isNot(contains('🤯')));
    });

    testWidgets(
      'LogDetailSheet quickFollowUp shows Date/Time, editable -1m/+1m duration, and hides Rating for Home & Work',
      (tester) async {
        tester.view.physicalSize = const Size(412, 1600);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(() {
          tester.view.resetPhysicalSize();
          tester.view.resetDevicePixelRatio();
        });

        final now = DateTime(2026, 11, 30, 15, 0);
        final initial = BathroomLog(
          id: 'q1',
          type: BathroomType.poop,
          timestamp: now,
          locationKind: LocationKind.away,
          durationSeconds: 300, // 5m
          createdAt: now,
          updatedAt: now,
        );

        LogDetailSheetResult? result;
        await tester.pumpWidget(
          MaterialApp(
            locale: const Locale('en'),
            supportedLocales: const [Locale('en'), Locale('es')],
            localizationsDelegates: const [
              AppStrings.delegate,
              ...GlobalMaterialLocalizations.delegates,
            ],
            theme: AppTheme.light(),
            home: Scaffold(
              body: Builder(
                builder: (ctx) => Center(
                  child: ElevatedButton(
                    onPressed: () async {
                      result = await showLogDetailSheet(
                        ctx,
                        mode: LogSheetMode.quickFollowUp,
                        initialLog: initial,
                        defaultShareLevel: ShareLevel.full,
                      );
                    },
                    child: const Text('Open'),
                  ),
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        await tester.tap(find.text('Open'));
        await tester.pumpAndSettle();

        // 1. Date/Time is immediately visible in quickFollowUp mode
        expect(
          find.byKey(const ValueKey('log_sheet_datetime_btn')),
          findsOneWidget,
        );

        // 2. Duration stepper +1 min / -1 min works on current selection (5m -> 6m)
        final plusBtn = find.byKey(const ValueKey('duration_plus_1m'));
        expect(plusBtn, findsOneWidget);
        await tester.tap(plusBtn);
        await tester.pumpAndSettle();
        expect(
          find.descendant(
            of: find.byKey(const ValueKey('duration_value_pill')),
            matching: find.text('6m'),
          ),
          findsOneWidget,
        );

        // 3. Rating is visible when location is Away
        final ratingPicker = find.byKey(
          const ValueKey('log_sheet_rating_picker'),
        );
        expect(ratingPicker, findsOneWidget);

        // 4. Switching to Home hides Rating
        await tester.tap(find.textContaining('🏠'));
        await tester.pumpAndSettle();
        expect(ratingPicker, findsNothing);

        // 5. Switching to Work also hides Rating
        await tester.tap(find.textContaining('💼'));
        await tester.pumpAndSettle();
        expect(ratingPicker, findsNothing);

        // 6. Save preserves adjusted 6m (360s) duration and clears rating for Work
        await tester.tap(find.text('DONE'));
        await tester.pumpAndSettle();
        expect(result?.savedLog?.durationSeconds, 360);
        expect(result?.savedLog?.rating, isNull);
      },
    );

    testWidgets(
      'LogTile renders Location chip strictly before Earnings pill for Work visits',
      (tester) async {
        final now = DateTime(2026, 12, 1, 11, 0);
        final workLog = BathroomLog(
          id: 'w-order',
          type: BathroomType.poop,
          timestamp: now,
          locationKind: LocationKind.work,
          durationSeconds: 300,
          createdAt: now,
          updatedAt: now,
        );

        await tester.pumpWidget(
          MaterialApp(
            locale: const Locale('en'),
            supportedLocales: const [Locale('en'), Locale('es')],
            localizationsDelegates: const [
              AppStrings.delegate,
              ...GlobalMaterialLocalizations.delegates,
            ],
            theme: AppTheme.light(),
            home: Scaffold(
              body: LogTile(
                log: workLog,
                hourlyRate: 18.0,
                currencySymbol: '€',
                onTap: () {},
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        final locRect = tester.getRect(
          find.byKey(const ValueKey('log_tile_location_w-order')),
        );
        final earnRect = tester.getRect(
          find.byKey(const ValueKey('log_tile_earnings_w-order')),
        );
        expect(locRect.left, lessThan(earnRect.left));
      },
    );
  });
}
