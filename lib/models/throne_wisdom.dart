import 'dart:math';

import 'social_models.dart';

/// Curated bilingual inspirational/philosophical Throne quotes for the
/// `🎲 Oracle` generator & `💣 View once` editorial poster.
class ThroneWisdomOracle {
  static const List<String> _esQuotes = [
    'El verdadero éxito pertenece a quienes saben cuándo soltar.',
    'Grandes imperios se pensaron aquí en silencio.',
    'Nadie puede convocarte a una reunión mientras estás en el Trono.',
    'Lo que pesa en el alma también pesa en el cuerpo. Libérate.',
    'Cinco minutos de paz valen más que una hora de prisa.',
    'Hasta los reyes se sientan solos para tomar sus mejores decisiones.',
    'Si te pagan por pensar, piensa desde tu mejor asiento.',
    'No dejes para mañana lo que puedes soltar hoy.',
    'El Wi-Fi puede fallar, pero el Trono nunca abandona.',
    'Respira hondo: después de la tormenta siempre llega la calma.',
    'Aquí no hay jefes, ni correos, ni prisas. Solo tú y tu legado.',
    'Cada gran idea nació con la puerta cerrada con pestillo.',
    'El que madruga encuentra el baño libre.',
    'A veces el mayor progreso del día ocurre sin moverse del sitio.',
  ];

  static const List<String> _enQuotes = [
    'True mastery belongs to those who know when to let go.',
    'Great empires were planned right here in total silence.',
    'Nobody can pull you into a meeting while you hold the Throne.',
    'Five minutes of peace beat an hour of rushing.',
    'Even kings sit alone to make their wisest decisions.',
    'If they pay you to think, do it from the best seat in the building.',
    'Never put off until tomorrow what you can release today.',
    'Wi-Fi may drop, but the Throne never lets you down.',
    'Breathe deep: after every storm comes golden calm.',
    'No bosses, no emails, no deadlines. Just you and your legacy.',
    'Every breakthrough idea began behind a locked door.',
    'The early bird claims the cleanest throne.',
    'Sometimes the biggest progress of the day happens sitting still.',
    'Heavy is the head that wears the crown; light is the soul that leaves.',
  ];

  static List<String> quotesForLanguage(String languageCode) =>
      languageCode.toLowerCase().startsWith('es') ? _esQuotes : _enQuotes;

  /// Returns a random quote, avoiding [avoid] when possible so repeated taps
  /// always cycle to a fresh proverb.
  static String pickRandom(
    String languageCode, {
    String? avoid,
    Random? random,
  }) {
    final pool = quotesForLanguage(languageCode);
    final rng = random ?? Random();
    if (pool.length <= 1) return pool.first;
    final cleanAvoid = avoid?.trim();
    final candidates = cleanAvoid == null || cleanAvoid.isEmpty
        ? pool
        : pool.where((q) => q != cleanAvoid).toList();
    final list = candidates.isEmpty ? pool : candidates;
    return list[rng.nextInt(list.length)];
  }
}

class WeeklyRivalryEntry {
  const WeeklyRivalryEntry({
    required this.userId,
    required this.displayName,
    required this.avatarEmoji,
    required this.count,
    required this.isCurrentUser,
  });

  final String userId;
  final String displayName;
  final String avatarEmoji;
  final int count;
  final bool isCurrentUser;
}

/// Pure engine computing the Mon–Sun weekly scoreboard for the Friends Feed banner.
class WeeklyRivalryEngine {
  static List<WeeklyRivalryEntry> compute(
    List<SharedFeedItem> feed, {
    required String? currentUserId,
    DateTime? now,
    int maxEntries = 3,
  }) {
    final current = now ?? DateTime.now();
    final todayStart = DateTime(current.year, current.month, current.day);
    // Monday 00:00 of the current week (weekday: Mon=1 .. Sun=7)
    final weekStart = todayStart.subtract(Duration(days: current.weekday - 1));

    final counts = <String, int>{};
    final names = <String, String>{};
    final emojis = <String, String>{};

    for (final item in feed) {
      if (!item.type.includesPoop) continue;
      final localTs = item.timestamp.toLocal();
      if (localTs.isBefore(weekStart)) continue;
      counts[item.userId] = (counts[item.userId] ?? 0) + 1;
      names[item.userId] = item.displayName;
      emojis[item.userId] = item.avatarEmoji;
    }

    if (counts.isEmpty) return const [];

    final entries = counts.entries
        .map(
          (e) => WeeklyRivalryEntry(
            userId: e.key,
            displayName: names[e.key] ?? 'Trono',
            avatarEmoji: emojis[e.key] ?? '👑',
            count: e.value,
            isCurrentUser: e.key == currentUserId,
          ),
        )
        .toList()
      ..sort((a, b) {
        final cmp = b.count.compareTo(a.count);
        if (cmp != 0) return cmp;
        if (a.isCurrentUser != b.isCurrentUser) {
          return a.isCurrentUser ? -1 : 1;
        }
        return a.displayName.compareTo(b.displayName);
      });

    return entries.take(maxEntries).toList();
  }
}
