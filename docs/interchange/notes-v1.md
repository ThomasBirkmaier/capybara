# Coach notebook: `capybara.notes` (version 2)

What Claude should remember about an athlete between planning conversations (issue #662):
current complaints, the usual work week, standing agreements, decisions from block reviews,
exercise preferences and, since version 2 (issue #1073), the coach's journal. One file per athlete:

    <exchange folder>/Coach/coach-notes.json                   own profile
    <exchange folder>/Athletes/<name>/Coach/coach-notes.json   a coached athlete

The Claude Desktop extension writes the file with its tools `coach_notes` and
`update_coach_notes` (`mcp-server.md`). The app only reads it and shows it as "Coach notes"
(a row on the Plan tab and on a coached athlete's screen); it keeps the last copy it read, so the
page still shows when the folder can't be reached. The notebook is not part of the app's backup:
it already lives in the folder the athlete picked. Nothing in the app asks the athlete to fill it
in: Claude writes it from the conversation.

The model is `CoachNotes` in `Packages/CapybaraTraining`, the rules are `CoachNotesValidator`, and
which entries still count is `CoachNotes+Currency`.

## Versions

- **1** (#662): complaints, week, agreements, decisions, preferences, with length and count
  limits per field and section.
- **2** (#1073): the `journal`, `recheckOn` on complaints, `until` on agreements and decisions; no
  length limits and no small count limits any more. A reader of version 1 refuses a version 2
  file instead of saving it again without the new fields. The app and the extension read both
  versions and always write version 2.

## Rules

- Texts have no length limit of their own: they say what they need to. Only a technical ceiling
  against a broken file remains (20,000 characters a text; 200 complaints, 200 agreements, 1,000
  decisions, 10,000 journal entries, 100 entries per preference list, 20 figures per journal
  entry). The real bound is the file size the app reads, 4 MB; the extension refuses a save
  beyond it and warns from 3 MB on. The page shows long texts shortened, with "More".
- Titles (of complaints and decisions) and preferences are one line; every other text may have
  line breaks. Texts are in English (the app's language).
- Calendar days are plain `yyyy-MM-dd` strings. Only `updatedAt` is a timestamp (ISO 8601 with
  offset); the app marks an entry "Changed" when its `updatedAt` is later than the last time the
  page was opened.
- `id` is a short stable key per entry (lowercase letters, digits, hyphens, at most 40
  characters), unique within its section. Edits address an entry by it. A journal entry's `kind`,
  `issueId` and figure names are keys of the same form.
- A resolved complaint stays in the file (`status: "resolved"` with `resolvedOn`), so the history
  is there when something comes back. It has no `recheckOn`.
- Reading is lenient: a missing section is empty, an unknown `status` reads as `watch`, an unknown
  day kind as `other`, journal figures that aren't numbers are dropped. A file with a version
  above 2 is not shown.

## What still counts

Old entries stop counting by themselves, so a complaint that is long gone can't make the
planning defensive. The app and the extension apply the same rules to the athlete's calendar day:

- An open complaint (`limited`, `watch`) is **current** until its recheck day: `recheckOn`, or,
  without one, 28 days after its last change. From the recheck day on it is **unconfirmed**: a
  question to ask, not a restriction; the app marks it "Check due" and Claude asks about it. 28
  days after the recheck day it is **lapsed**: it no longer counts, the app lists it with the past
  complaints and `coach_notes` leaves it out. A change to an open complaint confirms it, so the
  extension refuses one once its `recheckOn` has come unless the change sets a new one
  (tomorrow to 56 days ahead) or `null` for the default; touching an unconfirmed complaint at all
  confirms it.
- A resolved complaint stays in view for 28 days after `resolvedOn`.
- An agreement or decision with `until` stops counting the day after it (the app lists it last,
  marked "Ended").
- The journal's default view is its last 56 days.

Nothing is deleted: `coach_notes` with `archive: true` shows the whole file.

## Fields

| Field | Type | Meaning |
| --- | --- | --- |
| `format` | String | `"capybara.notes"` |
| `version` | Int | `2` (`1` still reads) |
| `athleteId` | String? | the athlete's `profile.id` |
| `updatedAt` | Date | last change to the file |
| `issues[]` | Array | complaints: `id`, `title`, `status` (`limited`, `watch`, `resolved`), `summary` (what is and isn't possible), `since`?, `helps`?, `check`? (how to check it, in words), `recheckOn`? (since v2: the day to ask again; default 28 days after the last change), `resolvedOn`? (required when resolved, otherwise absent), `updatedAt` |
| `week` | Object? | `days`: `mon` … `sun` → `office`, `home`, `free` or `other`; `note`?; `updatedAt` |
| `agreements[]` | Array | standing rules: `id`, `text`, `since`?, `until`? (since v2: the last day it holds), `updatedAt` |
| `decisions[]` | Array | `id`, `date`, `title`, `reason`?, `inPlan`? (since #1062: `false` while a decision that changes the plan is only noted, `true` once a saved plan carries it, missing for one that changes no plan), `until`? (since v2: the last day it holds, e.g. the planned block's end), `limit`? (since MCP 1.61.0, still version 2: what the extension checks plans and sessions against, `{templateId, maxWatts}` for a ride workout or `{exerciseId, maxKg?, maxRPE?}` for an exercise; an older reader skips it), `updatedAt`. The page shows the ones with `inPlan: false` first, marked "Not in plan yet", then the newest first, ended ones last |
| `preferences` | Object? | `likes[]`, `avoids[]`, `updatedAt` |
| `journal[]` | Array | since v2, the coach's journal: `id`, `date` (the day it is about), `kind`? (a key; suggested `session`, `week`, `wellbeing`, `pain`, `missed`, `moved`, `other`), `text`, `dayId`? (a training day's id from the export), `issueId`? (a complaint's `id`), `values`? (figures by name, e.g. `{"pain": 2, "sleep": 4}`), `updatedAt`. The page shows the newest first |

## Example

```json
{
  "format": "capybara.notes",
  "version": 2,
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
      "recheckOn": "2026-12-20",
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
  "preferences": { "likes": ["Pause bench"], "avoids": ["Dips"], "updatedAt": "2026-10-03T18:00:00.000+02:00" },
  "journal": [
    {
      "id": "2026-11-24-1",
      "date": "2026-11-24",
      "kind": "session",
      "text": "Squats at RPE 7 felt easy; the knee stayed quiet during and the day after.",
      "issueId": "left-knee",
      "values": { "pain": 1 },
      "updatedAt": "2026-11-25T19:40:00.000+01:00"
    }
  ]
}
```
