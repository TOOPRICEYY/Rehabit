"""Flag rules changed after they were run against a real record and fired on
ordinary days. Every record here is made up."""

from datetime import date, timedelta

import pytest

from rehabit import db, flags, ledger, library

DAY = date(2026, 3, 2)


def steps(con, day, count, weight=None):
    con.execute("INSERT INTO daily_metric(day, metric, value, unit, source) VALUES (?,?,?,?,?)",
                (day.isoformat(), "steps", count, "steps", "test"))
    if weight is not None:
        con.execute("INSERT INTO daily_metric(day, metric, value, unit, source) VALUES (?,?,?,?,?)",
                    (day.isoformat(), "step_hr_weight", weight, None, "test"))


def activity(con, day, activity_type, minutes, title=None, n=0, steps=None):
    sid = f"t:{activity_type}:{day}:{n}"
    con.execute(
        "INSERT INTO session(id, start, day, kind, title, activity_type, minutes, steps,"
        " source, source_id, imported_at) VALUES (?,?,?,?,?,?,?,?,?,?,?)",
        (sid, f"{day} 08:{n:02d}", day.isoformat(), "cardio", title, activity_type, minutes, steps,
         "test", sid, db.now()))


def found(con, kind, scope=None, side="right"):
    sql, params = "SELECT day, detail FROM flag WHERE kind = ? AND side = ?", [kind, side]
    if scope:
        sql += " AND scope = ?"
        params.append(scope)
    return [(r["day"], r["detail"]) for r in con.execute(sql + " ORDER BY day", params)]


def run(con):
    ledger.compute(con)
    flags.compute(con)


def test_days_before_the_step_record_are_not_days_of_rest(con):
    """A year of gym record, then steps start. The days with no steps counted
    used to enter the calf's history as zeros, so every ordinary walking day was
    a heavy day and nearly every day was one of a heavy pair."""
    activity(con, DAY - timedelta(days=365), "cycling", 30)
    for i in range(90):
        steps(con, DAY - timedelta(days=i), 7000 + 900 * (i % 5))
    run(con)
    assert found(con, "heavy_pair") == []


def test_two_truly_heavy_days_together_still_pair(con):
    for i in range(120):
        steps(con, DAY - timedelta(days=i), 7000 + 900 * (i % 5))
    con.execute("UPDATE daily_metric SET value = 16000 WHERE metric = 'steps' AND day IN (?, ?)",
                (DAY.isoformat(), (DAY - timedelta(days=1)).isoformat()))
    run(con)
    assert [d for d, _ in found(con, "heavy_pair", "calf")] == [DAY.isoformat()]


def test_a_short_run_is_not_a_return_for_a_calf_that_walks_every_day(con):
    for i in range(100):
        steps(con, DAY - timedelta(days=i), 8000)                 # the calf's usual day: 40
    activity(con, DAY - timedelta(days=60), "running", 60)        # a real run, long ago
    activity(con, DAY, "running", 5)                              # 12 effective reps today
    run(con)
    assert [d for d, _ in found(con, "re_entry", "calf")] == []
    assert found(con, "re_entry_period", "calf") == []
    assert found(con, "density", "calf") == []


def test_a_real_run_after_weeks_of_walking_is_a_return_and_says_what_it_is(con):
    for i in range(100):
        steps(con, DAY - timedelta(days=i), 8000)
    activity(con, DAY - timedelta(days=60), "running", 60)
    activity(con, DAY - timedelta(days=10), "running", 5)         # too small to reset the clock
    activity(con, DAY, "running", 45)
    run(con)
    hits = found(con, "re_entry", "calf")
    assert [d for d, _ in hits] == [DAY.isoformat()]
    assert hits[0][1] == "calf (right) trained beyond its usual day for the first time in 60 days"


def test_a_tissue_that_does_not_walk_keeps_the_plain_rule(con):
    activity(con, DAY - timedelta(days=40), "rowing", 30)
    activity(con, DAY, "rowing", 30)
    run(con)
    lats = found(con, "re_entry", "lats")
    assert lats and lats[0][1] == "lats (right) loaded after 40 days with none"


def test_an_activity_jump_needs_a_session_that_matters_to_the_tissue(con):
    """Two short rides: the second is twice the first, and adds eight effective
    reps to quads that walk more than that every day."""
    for i in range(60):
        steps(con, DAY - timedelta(days=i), 8000)
    activity(con, DAY - timedelta(days=7), "cycling", 15)
    activity(con, DAY, "cycling", 32)
    run(con)
    assert con.execute("SELECT COUNT(*) FROM flag WHERE kind = 'activity_jump'").fetchone()[0] == 0


def test_an_activity_jump_names_the_tissues_own_numbers(con):
    for i in range(60):
        steps(con, DAY - timedelta(days=i), 8000)
    activity(con, DAY - timedelta(days=7), "pickleball", 60, steps=2000)
    activity(con, DAY, "pickleball", 120, steps=5000)
    run(con)
    hits = found(con, "activity_jump", "calf")
    assert [d for d, _ in hits] == [DAY.isoformat()]
    assert hits[0][1] == ("calf (right): Pickleball session of 50 effective reps,"
                          " 2.5 times the one other in the 28 days before (20)")


def test_the_share_that_makes_a_return_is_a_threshold_the_replay_can_move(con):
    for i in range(100):
        steps(con, DAY - timedelta(days=i), 8000)
    activity(con, DAY - timedelta(days=60), "running", 60)
    activity(con, DAY, "running", 7)                              # 17 effective reps on a usual 40
    ledger.compute(con)
    flags.compute(con)
    assert found(con, "re_entry", "calf") == []
    flags.compute(con, flags.Thresholds(return_share=0.3))
    hits = found(con, "re_entry", "calf")
    assert [d for d, _ in hits] == [DAY.isoformat()]
    assert hits[0][1] == ("calf (right) trained for the first time in 60 days:"
                          " 17 effective reps on a usual day of 40")


def test_light_sessions_every_few_days_end_the_three_weeks(con):
    """Calf work under the usual day, twice a week, then a hard session: the calf
    was never three weeks without training, so nothing came back."""
    for i in range(120):
        steps(con, DAY - timedelta(days=i), 8000)
    activity(con, DAY - timedelta(days=70), "running", 60)
    for k in range(1, 20):
        activity(con, DAY - timedelta(days=70 - 3 * k), "running", 5, n=k)
    activity(con, DAY, "running", 60, n=30)
    run(con)
    assert found(con, "re_entry", "calf") == []


@pytest.mark.parametrize("name", ["Pickle", "pickle", "Pickle ball", "Pickleball", "Thursday pickle"])
def test_a_session_titled_pickle_is_pickleball(name):
    assert library.match_activity("indoor_cardio", name) == "pickleball"


def test_one_long_session_reads_as_one_statement_not_a_row_for_each_tissue(con, tmp_path):
    from rehabit import digest
    from rehabit.mcp_server import Tools
    for i in range(60):
        steps(con, DAY - timedelta(days=i), 8000)
    activity(con, DAY - timedelta(days=7), "pickleball", 60, steps=2000)
    activity(con, DAY, "pickleball", 120, steps=5000)
    run(con)
    rows = con.execute("SELECT COUNT(*) FROM flag WHERE kind = 'activity_jump'").fetchone()[0]
    said = digest.statements(con, DAY.isoformat(), DAY.isoformat(), kind="activity_jump")
    assert rows == 4 and len(said) == 1
    assert said[0]["statement"] == ("Pickleball session well above the typical one of the last 28 days:"
                                    " calf, achilles (both sides, 2.5x).")
    assert said[0]["flags"] == 4
    assert {t["tissue"]: t["sides"] for t in said[0]["tissues"]} == {
        "calf": ["left", "right"], "achilles": ["left", "right"]}
    db_path = con.execute("PRAGMA database_list").fetchone()[2]
    con.close()
    tools = Tools(db_path)
    recent = tools.get_overview()["recent_flags"]
    assert recent["rows_per_rule"]["activity_jump"] == 4
    assert sum(s["flags"] for s in recent["statements"]) == sum(recent["rows_per_rule"].values())
    assert len(tools.get_flags(DAY.isoformat(), DAY.isoformat(), kind="activity_jump")) == 1
    assert len(tools.get_flags(DAY.isoformat(), DAY.isoformat(), kind="activity_jump", grouped=False)) == 4


def test_a_standing_state_is_said_once_and_one_sided_rows_keep_their_side(con):
    from rehabit import digest
    for day, side, value in ((DAY - timedelta(days=2), "left", 10), (DAY - timedelta(days=2), "right", 10),
                             (DAY, "left", 12), (DAY, "right", 12)):
        flags._insert(con, day, "re_entry_period", "tissue", "lats", "x", side=side, value=value)
    flags._insert(con, DAY, "re_entry_period", "tissue", "biceps", "x", side="left", value=12)
    flags._insert(con, DAY, "density", "tissue", "quads", "x", side="right", value=1)
    flags._insert(con, DAY, "freeze", "exercise", "Leg Press", "Leg Press unchanged for 6 sessions over 30 days")
    said = digest.statements(con, (DAY - timedelta(days=13)).isoformat(), DAY.isoformat())
    by_kind = {s["kind"]: s for s in said}
    assert len(said) == 3
    assert by_kind["re_entry_period"]["statement"] == (
        "Within six weeks of a return to load: lats (both sides, 12 days in); biceps (left, 12 days in).")
    assert by_kind["re_entry_period"]["flags"] == 5 and by_kind["re_entry_period"]["day"] == DAY.isoformat()
    assert by_kind["density"]["statement"] == "Loaded again within 48 hours: quads (right)."
    assert by_kind["freeze"]["statement"] == "Leg Press unchanged for 6 sessions over 30 days"


def _rated(con, day, minutes, avg_hr, n=0):
    activity(con, day, "cycling", minutes, n=n)
    con.execute("UPDATE session SET avg_hr = ?, max_hr = 180 WHERE id = ?", (avg_hr, f"t:cycling:{day}:{n}"))


def test_a_watch_left_at_home_is_not_a_jump_and_does_not_hide_one(con):
    """Rides of the same length: the earlier ones easy by heart rate, today's with
    no heart rate (counted at a moderate 1). The length did not change, so nothing
    jumped. Then a ride three times as long with no heart rate: that did."""
    for i in range(6):
        con.execute("INSERT INTO daily_metric(day, metric, value, unit, source) VALUES (?,?,?,?,?)",
                    ((DAY - timedelta(days=30 - i)).isoformat(), "resting_hr", 50, "bpm", "test"))
    for week in range(1, 6):
        _rated(con, DAY - timedelta(days=4 * week), 60, 90)          # intensity about 0.6
    activity(con, DAY, "cycling", 60, n=7)                           # no heart rate: 1.0
    run(con)
    assert con.execute("SELECT COUNT(*) FROM flag WHERE kind = 'activity_jump'").fetchone()[0] == 0
    activity(con, DAY + timedelta(days=2), "cycling", 180, n=8)
    run(con)
    hits = found(con, "activity_jump", "quads")
    assert [d for d, _ in hits] == [(DAY + timedelta(days=2)).isoformat()]
    assert hits[0][1].endswith("3.0 times the typical one of the 6 in the 28 days before (15)")


def test_a_session_marked_as_no_load_raises_no_activity_flag(con):
    activity(con, DAY - timedelta(days=40), "indoor_cardio", 20, title="Sauna")
    activity(con, DAY, "indoor_cardio", 60, title="Sauna")
    con.execute("UPDATE session SET counts_as = 'none'")
    run(con)
    assert con.execute("SELECT COUNT(*) FROM flag WHERE scope_type = 'activity'").fetchone()[0] == 0


def test_a_step_count_the_activity_cannot_have_had_is_not_counted_from():
    """The same rule as the phone's `Ledger.countedSteps`."""
    s = ledger.Settings()
    by_length = ledger.activity_reps("pickleball", 25, 1.0, s)
    assert by_length > 5
    assert ledger.activity_reps("pickleball", 25, 1.0, s, 60) == by_length       # a watch that was not counting
    assert ledger.activity_reps("pickleball", 12, 1.0, s, 9000) == ledger.activity_reps("pickleball", 12, 1.0, s, 220 * 12)
    assert ledger.counted_steps(4000, 90, s) == 4000
    assert ledger.counted_steps(4000, None, s) == 4000
    assert ledger.counted_steps(0, 30, s) is None


def test_sides_that_came_back_after_different_gaps_are_each_said(con):
    """One side trained a month ago, the other years ago: not "31 to 2671 days"."""
    from rehabit import digest
    for tissue in ("calf", "achilles"):
        flags._insert(con, DAY, "re_entry", "tissue", tissue, "x", side="left", value=31)
        flags._insert(con, DAY, "re_entry", "tissue", tissue, "x", side="right", value=2671)
    flags._insert(con, DAY, "re_entry", "tissue", "lats", "x", side="left", value=40)
    flags._insert(con, DAY, "re_entry", "tissue", "lats", "x", side="right", value=40)
    said = digest.statements(con, DAY.isoformat(), DAY.isoformat(), kind="re_entry")
    assert [s["statement"] for s in said] == [
        "Trained again after three weeks or more with no training:"
        " calf, achilles (left 31 days, right about 7 years); lats (both sides, 40 days)."]
    assert said[0]["flags"] == 6
    assert flags._gap(2671) == "about 7 years" and flags._gap(60) == "60 days"
