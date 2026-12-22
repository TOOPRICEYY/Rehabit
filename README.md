# Rehabit

A workout tracker with rehab tooling layered on top. Two parts live here:

- `service/`: the data model and the load model in Python, run over exported history so
  the rules can be judged against what actually happened. It also serves the MCP tools.
- `app/`: the iPhone app. `app/RehabitCore` is a Swift package with everything that is
  not a screen and nothing from Apple beyond Foundation; `app/Rehabit` is the SwiftUI app.

Nothing here is clinical advice. The numbers are starting values, labelled as settings.

## The app

`RehabitCore` holds the records and every rule that is not a screen. The model the screens
read is one class in three files: `AppModel.swift` (workouts, injuries, pain), `Load.swift`
(sets, steps and activities as tissue load, kept between questions until a set, a stored
record or the day changes) and `Records.swift` (health values, body weight, records in and
out). The other files extend it one subject at a time.

- **Logging.** Workouts, sets for each side, isometric holds timed from the clock, warm-ups,
  drop sets and sets to failure, tempo, pain and its kind on a set, rest timers that wait
  for both sides of a round, supersets, plate loading, units for each exercise.
- **Starting points.** Routines (with a prescribed count and tempo where a therapist set
  one), repeating a finished workout, loads prefilled from the same set last time. An
  exercise done before is added with as many rounds as its last session had. Rows laid
  out and never touched are not load yet and are asked about at the end: someone who
  marks sets done never keeps them, and someone who marks nothing keeps them or leaves
  them out as they say (rows they typed into are not asked about). A session with a
  routine's exercises in its order counts as a session of that routine however it was
  begun. Search reads short forms ("ohp", "rdl", "db
  bench"), ranks a whole word above letters inside one, and among equal matches puts
  the exercise logged most first. A session never named is named for what was done.
- **Injuries.** An injury names tissues and a side. Sessions that load it are followed by
  pain questions (right after, that evening, next morning, 24 and 48 hours) and one daily
  check. A game, a run or a ride that loads it is such a session too: it is asked about,
  it marks the day in the injury's timeline, and the report names it. An unanswered question stays missing; it is never stored as zero. An injury can
  carry a plan: pain limits, milestones, the next visit. Sessions are counted against the
  limits as within, over or unknown.
- **Load.** The tissue ledger turns sets, daily steps and recorded activities (minutes x a
  rate for the type x a heart-rate intensity) into effective reps for each tissue and side,
  against that side's own usual weight. It is a port of `service/rehabit/
  ledger.py`, and a fixture written by the service holds the two to the same numbers.
- **Reading it back.** Exercise history, records, left against right, a week's summary,
  session effort, a calendar, an injury timeline and a report in Markdown for a therapist,
  recovery readings (heart-rate variability, resting heart rate, sleep, steps) against the
  person's own last four weeks. These describe; none of them scores or advises.
  One summary for the first screen (`AppModel.today()`): the routine done longest ago,
  questions due, each plan at a glance (limits, the last session against them, the next
  milestone as numbers), and tissue weeks worth a line. A tissue's week is called above
  or below usual only against its own weeks: beyond 19 in 20 of the weekly ratios of its
  last year, and at least a fifth from usual, once it has thirty such weeks. A fixed band
  around 1 fired in most ordinary fortnights. Before thirty weeks, only a week of twice
  the usual is said, and as that, with no range claimed. An injured tissue is always
  listed. A game or a run has no sets, so a plan's limit on pain during sets is not
  held against it; its time to settle still is.
  A usual week that cannot be worked out yet is unknown, never shown as zero.
- **Data.** SQLite storage, a JSON snapshot two devices can merge (the newer change wins,
  deletions included), Hevy and Garmin import, a spreadsheet export, deleted workouts kept
  for 30 days, and inbox files prepared on the Mac that the person imports with a tap.
  A strength session a watch and the phone both recorded can be merged: the logged sets
  stay as entered, the watch's session is folded in (hidden, counted once), and its heart
  rate is kept for every second and read for each set. What becomes of each exercise the
  watch recorded is shown first, and the two can be separated again. Where two
  workouts were logged during one recording, both stay, each takes the heart rate of its
  own time, and an exercise either holds is not added again. It is asked about each time, unless the person turns on merging for sessions where the watch adds no
  exercise or side. A set's heart rate comes from the set the watch timed nearest its
  done mark, or from the 45 seconds before the mark when there is none; sets ticked off
  together get none. Two records of one activity with no sets (a game the watch recorded and
  the person also logged by hand, sharing most of their time) stay two records, but their
  load is counted once, from the fuller record, until the person says they were two
  sessions. A daily value two devices hold differently is settled by which changed last
  (a step count, which only grows, by the larger), and a deleted activity is kept for 30
  days like any workout.

    cd app/RehabitCore && swift test          # macOS or Linux (needs libsqlite3-dev)

    brew install xcodegen                     # the app itself needs a Mac with Xcode 15+
    cd app/Rehabit && xcodegen && open Rehabit.xcodeproj

To send a build to TestFlight from a Mac: copy `app/Rehabit/Config/Local.example.xcconfig`
to `Local.xcconfig`, fill in the team (that file is not committed),
then run `app/Rehabit/scripts/testflight.sh`.

After changing the exercise library or the ledger in the service, run
`python3 -m rehabit.cli export-shared` from `service/` to rewrite the app's copy.

Not built yet: a rest timer on the lock screen, load flags on the phone (the service computes them), and Health Connect for
Android.

## What the service does

1. **Schema** (`service/rehabit/schema.sql`). One SQLite file: sessions, sets (with side,
   load convention, reps or isometric hold, pain), injuries, daily metrics, dose events,
   and the derived tables.
2. **Importers** (`service/rehabit/importers/`). Hevy CSV export, Garmin activity
   listings, and a DoesTrack backup. Every imported row names its source, and anything
   inferred (a side, a hold) is marked as inferred.
3. **Tissue ledger** (`ledger.py`). Each set is turned into a dose per tissue and side:

       dose = share x n x (load / reference load) ^ k

   `share` is how much of the exercise that tissue carries (1.0 for a prime mover, see
   `library.py`). `n` is reps, or hold seconds divided by 5. The reference load is the
   heaviest load for that exercise and side in the previous 28 days. `k` is 2, so a
   heavier load costs more than the same percentage of extra reps. At the usual weight a
   dose reads as "effective reps".
4. **Named flags** (`flags.py`). Plain rules with a visible reason: load after 21 days
   with none, back-to-back days, five loaded days in nine, a load frozen for six sessions,
   a session 1.5 times the 28-day longest, and so on.
   Steps in load are two rules, for every exercise and side: `first_time` (none in the
   last 28 days) and `intensity_jump` (more than 10 percent above the 28-day heaviest).
   When a tissue the exercise loads was strained inside those 28 days, both start again
   the day after: the heaviest load since the strain is the reference, not the one it
   happened under. The app shows that reference and the size of the step while a set is
   entered, before it is lifted. A step is for choosing the next load. It is no alarm:
   on a real year of training 59 of 123 training days had one, so `get_overview` gives
   the person's own rate (`new_ground`) beside the flags.
   There is no rule on this week's load against the weeks before (the acute to chronic
   ratio). On the same year it was above 1.5 for some muscle group on 87 percent of days
   and for a single group on 39 to 50 percent. The app still shows a week against a usual
   one as a description.
   A gap (first time, layoff) is counted from the last day the exercise was done at all.
   A session spread from a watch's totals gives no load to compare with and ends a gap
   all the same.
5. **Recovery and steps** (`importers/garmin_daily.py`, `flags.py`). Overnight heart rate
   variability, resting heart rate, sleep and daily steps are stored per day, and missing
   days stay missing. Each is judged as the last 7 days against the 28 days before them,
   so the baseline is the person's own and moves with season or medication. Flags: HRV
   ratio in its own bottom 5 percent, resting heart rate rise or step ratio in its own
   top 5 percent, three short nights in seven, and training while HRV or heart rate is
   flagged. Percentile rules stay silent until there are 30 earlier values.
   Recovery flags apply to every injury; step flags only to hip, thigh, knee and lower leg.
   Steps are weighted by the heart rate they were taken at (the phone's
   `StepWeighting`, stored as the daily `step_hr_weight`): (HR - resting) / (walking HR -
   resting), kept between 0.3 and 4, with steps inside a recorded workout and steps with
   no heart rate at 1. Two flags follow sessions on foot: `activity_jump` (a session's
   load 1.5 times the typical one of its kind in 28 days, on its main tissues) and
   `heavy_pair` (two of a tissue's top-10-percent days within 48 hours; the days it is
   judged against are days with an observed load, so days before the step record and
   days whose steps the ledger filled in at the median are left out).
   A session is material to a tissue that walks every day only when it adds at least a
   usual whole day of that tissue's load (`material_share`, 1.0). A five-minute run on a
   calf that walks 8,000 steps a day is not a loaded-again day and not a jump. Tissues
   that do not walk keep the plain floor of 5 effective reps. A tissue walks when
   walking is a real part of its usual day (at least that floor), not when one old step
   count left a trace.
   A return (`re_entry`) is three weeks with no training and then training. Any session
   of at least the floor ends the three weeks, so a tissue trained lightly every few
   days is never "back". The return is said on the first session worth saying it about:
   on a tissue that walks, one of at least half its usual day (`return_share`, 0.5; the
   gap already makes a return rare, so the bar is lower than for a loaded-again day).
   A return smaller than the usual day says its numbers. Both shares are thresholds
   the replay can move, and neither has been tuned to one event.
   Run on a real record, the rules as first written raised 342 rows in a fortnight, most
   of them one event said once for each tissue and side. `digest.py` turns rows into
   statements: one sentence for each rule and day, naming every tissue it covers, with a
   standing state (the weeks after a return, loaded on most of the last nine days) said
   once. The MCP tools return statements by default and the rows on request. The
   overview's fortnight ends on the last day anything was recorded (`through`), not the
   last session: steps and nights keep coming after training stops.
   `activity_jump` compares a session only with sessions counted the same way (from
   steps or from minutes, and by length alone unless all have a heart rate), and a
   session marked as no load raises no activity flag.
   The app export importer leaves out a workout the phone copied from Garmin or Hevy
   only when the database already holds that session from the log's own import, and
   replaces only the daily values it brought in itself. A daily value a log's own import
   already holds stays that import's (for steps the larger number is kept). Of two Hevy
   sessions of one title on one day, only as many as the CSV holds are left out. A count
   of zero steps, or a body weight no body has, is not stored. A body weight the phone
   does not hold is not guessed: the load stays unknown, as on the phone.
   An activity on foot is counted from its steps only when it could have had them: under
   10 steps a minute the count is not the activity's and its length is used, and over
   220 a minute the count is held to 220 (`counted_steps`, the same on the phone).
   Steps also count as tissue dose (`ledger.py`, "walking"): each leg takes half the day's
   steps and every 100 steps on a leg count as one effective rep, mostly on the calf and
   Achilles with small shares for the thigh and hip. The flags about sessions (density,
   re-entry, compensation) see training only, since walking happens every day.
   Recorded activities (a ride, a row, a run, yoga) count as dose too:

       effective reps = minutes x rate(type) x intensity

   The rate (`library.ACTIVITIES`, with how each was worked out) is effective reps a
   minute at a moderate effort, measured in the same unit as walking. For running,
   hiking, stairs and sports it is only what they add beyond their steps, which the
   step count already holds. Intensity is the heart-rate reserve used against that of a
   moderate effort (half), kept between 0.5 and 2, and 1 when a heart rate is unknown.
   Activities on foot with a step count (running, pickleball, court sports, hiking,
   stairs) are counted from their steps instead: each step is 2 to 4 walking steps on
   their main tissues (`library.PER_STEP`), less the one the step count already holds.
   A type with no rate adds nothing: an "indoor cardio" recording is often a sauna. What
   the person says a recording was (`counts_as`, "none" for no load) wins over its type.
6. **Replay** (`replay.py`). For each injury with a known onset, lists the flags that
   fired in the two weeks before it, next to the base rate: the share of all comparable
   two-week windows in which the same flag fired. A flag that fires before an injury but
   also fires in most ordinary fortnights tells you nothing.
7. **Read-only MCP server** (`mcp_server.py`). Eleven tools an agent can use to read the
   history, loads and flags. It opens the database read-only and `run_query` accepts a
   single SELECT only.

## Running it

    cd service
    python3 -m rehabit.cli build --db ../data/rehabit.db --profile ../data/profile.json \
        --hevy ../data/hevy.csv --garmin ../data/garmin/*.txt \
        --garmin-daily ../data/garmin_daily/*.json --doestrack ../data/doestrack.json
    python3 -m rehabit.cli replay --db ../data/rehabit.db
    python3 -m rehabit.cli replay --db ../data/rehabit.db --lookback 28 --json

    pip install "mcp>=2"            # only needed for the server
    python3 -m rehabit.cli mcp --db ../data/rehabit.db

    python3 -m pytest               # tests use synthetic data only

The build and replay need nothing beyond the Python standard library (3.10 or later).
`service/profile.example.json` shows the profile format: body weight, which session
titles are rehab sessions, which side each rehab exercise is on, and the injuries.

## Personal data

Exports, the profile and the database live in `data/`, which is ignored by git. No
training or health data belongs in this repository's history, and the tests use made-up
fixtures.

## Known limits

- Garmin sets are read one by one where the source gives them (reps, weight, duration,
  heart rate, rest after each set). Where only per-exercise totals exist, the service keeps
  one total row (its heaviest load is known) and the phone's evenly spread rows are marked
  `estimated`. Exercise rules (intensity jump, rep jump, unchanged) read loads from
  measured rows only: an average is not a set. Rows named "unknown" carry no tissue load.
- Rep jump: the top set (heaviest, then most reps) against the best top set of the last
  28 days at the same or a lighter load (within 2.5%), above 1.2 times. For a body-weight
  exercise reps are the intensity. Unchanged needs the same top load and the same reps in
  the top set; a session with no sets to read ends the run.
- Tissue shares are estimates, stored with `estimate_source = 'default'`.
- Sides for older rehab sessions are inferred from notes and the profile's rules.
- Recovery does not yet change the dose. In the replay it did not separate the run-up to
  an injury from an ordinary fortnight, so it is reported, not acted on.
- A percentile rule cannot fire for a tissue that is loaded too rarely to build a history.
- Step counts include steps taken during runs, so steps and run minutes overlap, and a
  running step is counted like a walking step though it loads the calf far harder.
- 100 steps per effective rep is a starting value, not a measurement.
- Activity rates are worked out from cadence and rough force ratios, not measured. Heart
  rate measures the whole body's work: heat, a poor night or a medicine raise it with no
  extra load on any tissue, and the maximum is the highest one recorded, not tested.
- The replay checks rules against a handful of injuries. That is enough to reject a rule
  that fires all the time, and not enough to tune thresholds without fitting noise.
