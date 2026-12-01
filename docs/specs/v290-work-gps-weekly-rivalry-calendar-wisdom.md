# Spec: v2.9.0 — Work Base GPS, Weekly Rivalry Banner, Interactive Calendar Day Sheet & View-Once Throne Wisdom

- **Status:** In Progress
- **Target Version:** `v2.9.0` (`2.9.0+14`)
- **Branch:** `fix/v2.8.7-reactions-row-and-timeline-order`

## 1. Goal
Deliver 4 high-delight daily features alongside the v2.8.7 UX fixes (7 single-row reactions + location-first LogTile):
1. **Work Base GPS (`workLat` / `workLng`):** Local-only office GPS base (150 m radius) so `Auto` GPS logging (in-app and from Android Widget) automatically classifies visits at the office as `LocationKind.work` and credits Paid on the Throne.
2. **Weekly Rivalry Banner in Friends Feed:** Compact Mon–Sun scoreboard at the top of the Friends Feed tab (`⚔️ This week: You 9 👑 vs Ana 7` or top-3 podium).
3. **Interactive Calendar Day Sheet:** Day summary pills (thrones count, total duration, paid earnings for that day) + `+ Add` button to log a visit directly on the selected calendar day.
4. **View-Once Throne Wisdom (`💣 1 vistazo`) + `🎲 Oracle` Quote Generator:** Users can tap `🎲` in `LogDetailSheet` to insert a curated bilingual inspirational/philosophical throne quote (or write their own) and toggle `💣 View once` (`_view_once` tag). Friends see a sealed golden card that opens a full-screen Obsidian + Warm Gold editorial poster once, then permanently marks it as viewed locally.

## 2. Privacy & Data Contract
- `workLat` / `workLng` and `viewedWisdomLogIds` stay **100% local** in `SharedPreferences` (never synced to Supabase).
- `_view_once` uses the existing `tags` column on `shared_logs` (no destructive DDL or image uploads).
- Exact GPS coordinates and salary remain strictly device-only.

## 3. Acceptance Criteria (Given / When / Then)
1. **Given** `workLat/workLng` configured locally, **when** `LocationService.classifyAgainstBases` runs within 150 m of work, **then** it returns `LocationKind.work` (and `home` within 150 m of home, `away` otherwise).
2. **Given** `SharedFeedItem`s in the current week, **when** `SocialPlusEngine.computeWeeklyRivalry` runs, **then** it returns sorted weekly contenders (excluding `falseAlarm`) with accurate counts.
3. **Given** a day tapped in `CalendarStatsScreen`, **when** the day sheet opens, **then** it shows total time & paid earnings for that day and a `+ Add` button that opens `LogDetailSheet` pre-populated with that date.
4. **Given** a log with `BathroomLog.viewOnceTag` and a note, **when** rendered in Friends Feed before viewing, **then** the raw text is hidden behind a sealed card; tapping opens the editorial poster and marks `logId` as viewed so it cannot be reopened.
