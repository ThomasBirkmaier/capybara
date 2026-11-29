# Coach notebook: `capybara.notes` v1

What Claude should remember about an athlete between planning conversations (issue #662):
current complaints, the usual work week, standing agreements, decisions from block reviews and
exercise preferences. One file per athlete:

    <exchange folder>/Coach/coach-notes.json                   own profile
    <exchange folder>/Athletes/<name>/Coach/coach-notes.json   a coached athlete

The Claude Desktop extension writes the file with its tools `coach_notes` and
`update_coach_notes` (`mcp-server.md`). The app only reads it and shows it as "Coach notes"
(a row on the Plan tab and on a coached athlete's screen); it keeps the last copy it read, so the
page still shows when the folder can't be reached. The notebook is not part of the app's backup:
it already lives in the folder the athlete picked.

The model is `CoachNotes` in `Packages/CapybaraTraining`, the limits are `CoachNotesValidator`.

## Rules

- Entries are short, one line each, in English (the app's language).
- Calendar days are plain `yyyy-MM-dd` strings. Only `updatedAt` is a timestamp (ISO 8601 with
  offset); the app marks an entry "Changed" when its `updatedAt` is later than the last time the
  page was opened.
- `id` is a short stable key per entry (lowercase letters, digits, hyphens, at most 40
  characters), unique within its section. Edits address an entry by it.
- A resolved complaint stays in the file (`status: "resolved"` with `resolvedOn`), so the history
  is there when something comes back.
- Reading is lenient: a missing section is empty, an unknown `status` reads as `watch`, an unknown
  day kind as `other`. A file with a higher `version` is not shown.

## Fields

| Field | Type | Meaning |
| --- | --- | --- |
| `format` | String | `"capybara.notes"` |
| `version` | Int | `1` |
| `athleteId` | String? | the athlete's `profile.id` |
| `updatedAt` | Date | last change to the file |
| `issues[]` | Array | complaints: `id`, `title` (≤ 40), `status` (`limited`, `watch`, `resolved`), `summary` (≤ 200: what is and isn't possible), `since`?, `helps`? (≤ 120), `check`? (≤ 80: when to look again, in words), `resolvedOn`? (required when resolved, otherwise absent), `updatedAt`. At most 12, of which 5 open |
| `week` | Object? | `days`: `mon` … `sun` → `office`, `home`, `free` or `other`; `note`? (≤ 160); `updatedAt` |
| `agreements[]` | Array | standing rules: `id`, `text` (≤ 160), `since`?, `updatedAt`. At most 8 |
| `decisions[]` | Array | `id`, `date`, `title` (≤ 100), `reason`? (≤ 200), `updatedAt`. At most 40; the page shows the newest first |
| `preferences` | Object? | `likes[]`, `avoids[]` (each at most 8 entries of ≤ 40 characters), `updatedAt` |

## Example

```json
{
  "format": "capybara.notes",
  "version": 1,
  "athleteId": "7F3C0000-0000-0000-0000-000000000001",
  "updatedAt": "2026-11-25T19:40:00.000+01:00",
  "issues": [
    {
      "id": "left-knee",
      "title": "Left knee",
      "status": "limited",
      "summary": "Squats up to RPE 7, no pause squats. Leg press is pain-free.",
      "since": "2026-11-12",
      "helps": "Long warm-up, slower lowering",
      "check": "Again at the end of this block",
      "updatedAt": "2026-11-25T19:40:00.000+01:00"
    }
  ],
  "week": {
    "days": { "mon": "home", "tue": "office", "wed": "home", "thu": "office", "fri": "home", "sat": "free", "sun": "free" },
    "note": "Office days stay free or under 45 minutes.",
    "updatedAt": "2026-11-25T19:40:00.000+01:00"
  },
  "agreements": [
    { "id": "session-length", "text": "Strength sessions take 60 minutes at most.", "updatedAt": "2026-10-03T18:00:00.000+02:00" }
  ],
  "decisions": [
    {
      "id": "bike-focus",
      "date": "2026-11-25",
      "title": "Next block builds the bike, strength holds.",
      "reason": "Only 1.5 ride hours a week in the last block, bench still rising.",
      "updatedAt": "2026-11-25T19:40:00.000+01:00"
    }
  ],
  "preferences": { "likes": ["Pause bench"], "avoids": ["Dips"], "updatedAt": "2026-10-03T18:00:00.000+02:00" }
}
```
