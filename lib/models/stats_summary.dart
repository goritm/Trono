import 'package:material_ui/material_ui.dart';

import '../services/location_service.dart';
import 'bathroom_log.dart';

enum StatsPeriod { week, month, allTime }

class PeriodAverage {
  const PeriodAverage({
    required this.totalVisits,
    required this.poopVisits,
    required this.daysSpan,
  });

  final int totalVisits;
  final int poopVisits;
  final int daysSpan;

  double get avgTotalPerDay => daysSpan <= 0 ? 0 : totalVisits / daysSpan;
  double get avgPoopPerDay => daysSpan <= 0 ? 0 : poopVisits / daysSpan;
}

class StatsSummary {
  const StatsSummary({
    required this.todayTotal,
    required this.todayPoop,
    required this.weeklyAvg,
    required this.monthlyAvg,
    required this.allTimeAvg,
    required this.dailyCounts,
    required this.hourlyCounts,
    required this.peakHour,
    required this.currentStreak,
    required this.longestStreak,
    required this.recordDayCount,
    required this.recordDayDate,
    required this.longestSessionSeconds,
    required this.longestSessionDate,
    required this.totalBathroomSeconds,
    required this.homePoopCount,
    required this.awayPoopCount,
    required this.distinctSpotsCount,
    required this.geotaggedCount,
    required this.maxDistanceFromHomeKm,
  });

  final int todayTotal;
  final int todayPoop;
  final PeriodAverage weeklyAvg;
  final PeriodAverage monthlyAvg;
  final PeriodAverage allTimeAvg;
  final Map<DateTime, int> dailyCounts;
  final List<int> hourlyCounts; // length 24
  final int? peakHour;
  final int currentStreak;
  final int longestStreak;
  final int recordDayCount;
  final DateTime? recordDayDate;
  final int longestSessionSeconds;
  final DateTime? longestSessionDate;
  final int totalBathroomSeconds;

  // V1.5 Home vs Away & Territory stats
  final int homePoopCount;
  final int awayPoopCount;
  final int distinctSpotsCount;
  final int geotaggedCount;
  final double maxDistanceFromHomeKm;

  int get classifiedLocationCount => homePoopCount + awayPoopCount;
  double get homePercent => classifiedLocationCount == 0
      ? 0
      : (homePoopCount / classifiedLocationCount) * 100;
  double get awayPercent => classifiedLocationCount == 0
      ? 0
      : (awayPoopCount / classifiedLocationCount) * 100;

  PeriodAverage averageFor(StatsPeriod period) => switch (period) {
    StatsPeriod.week => weeklyAvg,
    StatsPeriod.month => monthlyAvg,
    StatsPeriod.allTime => allTimeAvg,
  };
}

class StatsCalculator {
  static int _estimatedSeconds(BathroomLog log) {
    if (log.durationSeconds != null && log.durationSeconds! > 0) {
      return log.durationSeconds!;
    }
    return switch (log.type) {
      BathroomType.poop => 300,
      BathroomType.falseAlarm => 120,
    };
  }

  static StatsSummary calculate(
    List<BathroomLog> logs, {
    DateTime? now,
    double? homeLat,
    double? homeLng,
  }) {
    final current = now ?? DateTime.now();
    final today = DateUtils.dateOnly(current);

    // False alarms are strictly informational and never count toward Throne stats.
    final throneLogs = logs.where((l) => l.type.includesPoop).toList();

    final dailyCounts = <DateTime, int>{};
    final hourlyCounts = List<int>.filled(24, 0);

    int todayTotal = 0;
    int todayPoop = 0;

    final weekStart = today.subtract(const Duration(days: 6));
    final monthStart = today.subtract(const Duration(days: 29));

    int weekTotal = 0;
    int weekPoop = 0;
    int monthTotal = 0;
    int monthPoop = 0;
    int allTotal = throneLogs.length;
    int allPoop = 0;

    int homePoopCount = 0;
    int awayPoopCount = 0;
    int geotaggedCount = 0;
    double maxDistMeters = 0;

    DateTime? firstDay;
    int longestSessionSeconds = 0;
    DateTime? longestSessionDate;
    int totalBathroomSeconds = 0;

    for (final log in throneLogs) {
      final day = DateUtils.dateOnly(log.timestamp);
      dailyCounts[day] = (dailyCounts[day] ?? 0) + 1;
      hourlyCounts[log.timestamp.hour]++;

      if (firstDay == null || day.isBefore(firstDay)) {
        firstDay = day;
      }

      final isPoop = log.type.includesPoop;
      if (isPoop) {
        allPoop++;
        final loc = log.effectiveLocationKind ??
            (log.hasCoordinates
                ? LocationService.classifyAgainstHome(
                    log.latitude!,
                    log.longitude!,
                    homeLat: homeLat,
                    homeLng: homeLng,
                  )
                : null);
        if (loc == LocationKind.home) {
          homePoopCount++;
        } else if (loc != null && loc.isAwayFromHome) {
          awayPoopCount++;
        }
      }

      if (log.hasCoordinates) {
        geotaggedCount++;
        if (homeLat != null && homeLng != null) {
          final d = LocationService.distanceMeters(
            homeLat,
            homeLng,
            log.latitude!,
            log.longitude!,
          );
          if (d > maxDistMeters) maxDistMeters = d;
        }
      }

      if (day == today) {
        todayTotal++;
        if (isPoop) todayPoop++;
      }

      if (!day.isBefore(weekStart) && !day.isAfter(today)) {
        weekTotal++;
        if (isPoop) weekPoop++;
      }

      if (!day.isBefore(monthStart) && !day.isAfter(today)) {
        monthTotal++;
        if (isPoop) monthPoop++;
      }

      final dur = log.durationSeconds ?? 0;
      if (dur > longestSessionSeconds) {
        longestSessionSeconds = dur;
        longestSessionDate = log.timestamp;
      }
      totalBathroomSeconds += _estimatedSeconds(log);
    }

    final daysSinceFirst = firstDay == null
        ? 0
        : today.difference(firstDay).inDays + 1;
    final weekSpan = daysSinceFirst == 0 ? 0 : daysSinceFirst.clamp(1, 7);
    final monthSpan = daysSinceFirst == 0 ? 0 : daysSinceFirst.clamp(1, 30);

    int recordDayCount = 0;
    DateTime? recordDayDate;
    dailyCounts.forEach((date, count) {
      if (count > recordDayCount ||
          (count == recordDayCount &&
              (recordDayDate == null || date.isAfter(recordDayDate!)))) {
        recordDayCount = count;
        recordDayDate = date;
      }
    });

    int? peakHour;
    int maxHourCount = 0;
    for (int h = 0; h < 24; h++) {
      if (hourlyCounts[h] > maxHourCount) {
        maxHourCount = hourlyCounts[h];
        peakHour = h;
      }
    }

    final sortedDays = dailyCounts.keys.toList()..sort();
    int longestStreak = 0;
    int run = 0;
    for (int i = 0; i < sortedDays.length; i++) {
      if (i == 0 || sortedDays[i].difference(sortedDays[i - 1]).inDays == 1) {
        run++;
      } else {
        run = 1;
      }
      if (run > longestStreak) longestStreak = run;
    }

    int currentStreak = 0;
    DateTime cursor = dailyCounts.containsKey(today)
        ? today
        : today.subtract(const Duration(days: 1));
    while (dailyCounts.containsKey(cursor)) {
      currentStreak++;
      cursor = cursor.subtract(const Duration(days: 1));
    }

    final distinctSpots = LocationService.countDistinctSpots(throneLogs);

    return StatsSummary(
      todayTotal: todayTotal,
      todayPoop: todayPoop,
      weeklyAvg: PeriodAverage(
        totalVisits: weekTotal,
        poopVisits: weekPoop,
        daysSpan: weekSpan,
      ),
      monthlyAvg: PeriodAverage(
        totalVisits: monthTotal,
        poopVisits: monthPoop,
        daysSpan: monthSpan,
      ),
      allTimeAvg: PeriodAverage(
        totalVisits: allTotal,
        poopVisits: allPoop,
        daysSpan: daysSinceFirst,
      ),
      dailyCounts: dailyCounts,
      hourlyCounts: hourlyCounts,
      peakHour: peakHour,
      currentStreak: currentStreak,
      longestStreak: longestStreak,
      recordDayCount: recordDayCount,
      recordDayDate: recordDayDate,
      longestSessionSeconds: longestSessionSeconds,
      longestSessionDate: longestSessionDate,
      totalBathroomSeconds: totalBathroomSeconds,
      homePoopCount: homePoopCount,
      awayPoopCount: awayPoopCount,
      distinctSpotsCount: distinctSpots,
      geotaggedCount: geotaggedCount,
      maxDistanceFromHomeKm: maxDistMeters / 1000.0,
    );
  }
}
