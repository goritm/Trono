import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:trono/l10n/app_strings.dart';
import 'package:trono/models/bathroom_log.dart';
import 'package:trono/models/social_models.dart';
import 'package:trono/models/throne_wisdom.dart';
import 'package:trono/services/location_service.dart';
import 'package:trono/services/settings_service.dart';
import 'package:trono/theme/app_theme.dart';
import 'package:trono/widgets/log_detail_sheet.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('v2.9.0 Work Base GPS, Weekly Rivalry & View-Once Throne Wisdom', () {
    test('LocationService.classifyAgainstBases detects Home, Work, and Away accurately', () {
      const homeLat = 40.4168;
      const homeLng = -3.7038;
      const workLat = 40.4530;
      const workLng = -3.6883;

      // Within 150m of Home
      expect(
        LocationService.classifyAgainstBases(
          40.4170,
          -3.7037,
          homeLat: homeLat,
          homeLng: homeLng,
          workLat: workLat,
          workLng: workLng,
        ),
        LocationKind.home,
      );

      // Within 150m of Work
      expect(
        LocationService.classifyAgainstBases(
          40.4532,
          -3.6882,
          homeLat: homeLat,
          homeLng: homeLng,
          workLat: workLat,
          workLng: workLng,
        ),
        LocationKind.work,
      );

      // Far from both -> Away
      expect(
        LocationService.classifyAgainstBases(
          41.3874,
          2.1686,
          homeLat: homeLat,
          homeLng: homeLng,
          workLat: workLat,
          workLng: workLng,
        ),
        LocationKind.away,
      );

      // Works even when ONLY work base is configured
      expect(
        LocationService.classifyAgainstBases(
          40.4531,
          -3.6884,
          workLat: workLat,
          workLng: workLng,
        ),
        LocationKind.work,
      );
    });

    test('SettingsService persists local-only workLat/workLng and viewedWisdomLogIds', () async {
      SharedPreferences.setMockInitialValues({});
      final settings = SettingsService();
      await settings.init();

      expect(settings.hasWorkLocation, isFalse);
      await settings.setWorkLocation(40.4530, -3.6883);
      expect(settings.hasWorkLocation, isTrue);
      expect(settings.workLat, closeTo(40.4530, 0.0001));
      await settings.setWorkLocation(null, null);
      expect(settings.hasWorkLocation, isFalse);

      expect(settings.viewedWisdomLogIds, isEmpty);
      await settings.markWisdomLogViewed('log-w1');
      expect(settings.viewedWisdomLogIds, contains('log-w1'));
    });

    test('WeeklyRivalryEngine ranks current-week contenders and ignores false alarms & older weeks', () {
      // Tuesday Dec 1, 2026
      final now = DateTime(2026, 12, 1, 14, 0);
      SharedFeedItem item(
        String id,
        String uid,
        String name,
        DateTime ts, {
        BathroomType type = BathroomType.poop,
      }) {
        return SharedFeedItem(
          logId: id,
          userId: uid,
          displayName: name,
          avatarEmoji: '👑',
          rankLevel: 2,
          type: type,
          timestamp: ts,
          shareLevel: ShareLevel.full,
        );
      }

      final feed = [
        item('1', 'u1', 'José', DateTime(2026, 11, 30, 10, 0)), // Mon (this week)
        item('2', 'u1', 'José', DateTime(2026, 12, 1, 9, 0)), // Tue (this week)
        item('3', 'u2', 'Ana', DateTime(2026, 12, 1, 11, 0)), // Tue (this week)
        item(
          '4',
          'u2',
          'Ana',
          DateTime(2026, 12, 1, 12, 0),
          type: BathroomType.falseAlarm, // ignored!
        ),
        item('5', 'u2', 'Ana', DateTime(2026, 11, 29, 22, 0)), // Sun last week (ignored!)
      ];

      final rivalry = WeeklyRivalryEngine.compute(
        feed,
        currentUserId: 'u1',
        now: now,
      );
      expect(rivalry.length, 2);
      expect(rivalry.first.displayName, 'José');
      expect(rivalry.first.count, 2);
      expect(rivalry.last.displayName, 'Ana');
      expect(rivalry.last.count, 1);
    });

    test('ThroneWisdomOracle returns non-empty bilingual quotes and cycles away from current text', () {
      final es1 = ThroneWisdomOracle.pickRandom('es');
      final es2 = ThroneWisdomOracle.pickRandom('es', avoid: es1);
      expect(es1, isNotEmpty);
      expect(es2, isNot(es1));

      final en1 = ThroneWisdomOracle.pickRandom('en');
      expect(en1, isNotEmpty);
    });

    testWidgets(
      'LogDetailSheet Oracle button fills a quote and View-Once chip saves _view_once tag',
      (tester) async {
        tester.view.physicalSize = const Size(412, 1800);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(() {
          tester.view.resetPhysicalSize();
          tester.view.resetDevicePixelRatio();
        });

        final now = DateTime(2026, 12, 1, 13, 0);
        LogDetailSheetResult? result;

        await tester.pumpWidget(
          MaterialApp(
            locale: const Locale('es'),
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
                        initialLog: BathroomLog(
                          id: 'wis-1',
                          type: BathroomType.poop,
                          timestamp: now,
                          createdAt: now,
                          updatedAt: now,
                        ),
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

        final oracleBtn = find.byKey(const ValueKey('log_sheet_oracle_btn'));
        await tester.scrollUntilVisible(
          oracleBtn,
          200,
          scrollable: find.byType(Scrollable).first,
        );
        await tester.tap(oracleBtn);
        await tester.pumpAndSettle();

        final viewOnceChip = find.byKey(
          const ValueKey('log_sheet_view_once_chip'),
        );
        await tester.tap(viewOnceChip);
        await tester.pumpAndSettle();

        await tester.tap(find.text('LISTO'));
        await tester.pumpAndSettle();

        expect(result?.savedLog, isNotNull);
        expect(result!.savedLog!.isViewOnceWisdom, isTrue);
        expect(result!.savedLog!.tags, contains(BathroomLog.viewOnceTag));
        expect(result!.savedLog!.note, isNotNull);
        expect(result!.savedLog!.note!.trim(), isNotEmpty);
      },
    );
  });
}
