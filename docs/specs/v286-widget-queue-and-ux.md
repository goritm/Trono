# Spec: v2.8.6 — Durable Widget Queue, Informational False Alarms, Form Reorder & Expanded Reactions

- **Status:** In Progress
- **Target Version:** `v2.8.6` (`2.8.6+13`)
- **Branch:** `feat/v2.8.6-widget-queue-false-alarm-form-reactions`

## 1. Goal
Address 5 real-world multi-day UX & reliability issues:
1. **Bulletproof Android Home Widget Logging:** Never lose `+1` or widget timer logs even after days in Doze/Standby when Android blocks headless background Dart isolates.
2. **Instant Date/Time Editing on Claim Throne:** Show the Date & Time selector in `quickFollowUp` mode too, allowing users to backdate a visit right away and removing the redundant `+ Past` button from Home.
3. **Informational False Alarms:** Exclude `BathroomType.falseAlarm` from all Throne counts, stats, streaks, paid-on-the-throne earnings, XP, and Friends feeds/leaderboards.
4. **Ergonomic Log Detail Order & Contextual Rating:** Move Location and Duration near the top, move Bristol & Color lower, and hide Bathroom Rating ⭐ for Home/WFH/Work visits (show only for Away / unspecified).
5. **More Friend Reactions:** Expand `kReactionEmojis` and the Postgres `public.log_reactions` constraint to `['👑', '🔥', '💀', '👏', '😭', '😂', '🫡', '🤯']`.

## 2. Privacy & Data Contract
- Pending widget logs are stored locally in Android `SharedPreferences` (`pending_widget_logs`) and drained into local SQLite (`trono.db`) on app launch/resume.
- `false_alarm` logs remain 100% local/owner-only and are excluded from `public.shared_logs` at the Postgres trigger level (`private.sync_shared_log()`).
- Exact GPS coordinates and salary remain strictly device-only.

## 3. Acceptance Criteria (Given / When / Then)
1. **Given** a log queued in `pending_widget_logs` by native Android while the app was killed, **when** `TronoController.init()` or `reloadLogs()` runs, **then** the log is upserted idempotently into SQLite with its original `id`, `timestamp`, and `durationSeconds`, and removed from the pending queue.
2. **Given** a `BathroomType.falseAlarm` log, **when** `StatsCalculator.calculate`, `InsightsEngine.calculateLogEarnings`, and `GamificationEngine.evaluate` run, **then** the false alarm does NOT increment today/weekly/monthly/calendar counts, streaks, peak hours, earnings, or throne XP, and is excluded from `public.shared_logs`.
3. **Given** `LogDetailSheet` in `quickFollowUp` mode, **when** opened, **then** Date & Time is visible right below Visit Type, Location & Duration appear above Bristol, and Bathroom Rating ⭐ is hidden when Home, WFH, or Work is selected (and visible for Away).
4. **Given** `HomeScreen`, **when** rendered, **then** the redundant `+ Past` button is removed from the Today's visits header.
5. **Given** a shared log in Friends, **when** reacting, **then** `😭`, `😂`, `🫡`, and `🤯` are selectable alongside `👑`, `🔥`, `💀`, and `👏` and accepted by Postgres `public.log_reactions`.
