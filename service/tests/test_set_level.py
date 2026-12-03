"""Sets read one by one: the watch's sets kept as sets, rows spread from totals
marked as estimates, and the exercise rules judged on the top set. Made-up data."""

from datetime import date, timedelta

from rehabit import db, flags, ledger
from rehabit.importers import app as app_export, garmin
from tests.conftest import garmin_activity
from tests.test_model import add_set
from tests.test_round5_attack import _export, _set, _workout

LB = 0.45359237


def _rows(con, where="1=1"):
    return [dict(r) for r in con.execute(f"SELECT * FROM set_entry WHERE {where} ORDER BY session_id, position")]


def _found(con, kind):
    return [dict(r) for r in con.execute("SELECT * FROM flag WHERE kind = ? ORDER BY day", (kind,))]


def _run(con):
    ledger.compute(con)
    flags.compute(con)


def _with_sets(activity_id, start, sets, exercises=()):
    act = garmin_activity(activity_id, start, exercises=list(exercises))
    act["strength"]["sets"] = sets
    return act


def _pull(reps, hr_max=None, rest="2:00"):
    return {"exercise": "pull up", "reps": reps, "duration_seconds": 30 + 5 * reps,
            "hr_avg": None if hr_max is None else hr_max - 10, "hr_max": hr_max, "rest_after": rest}


# The watch's sets ------------------------------------------------------------

def test_the_watchs_sets_are_kept_as_sets_with_their_own_weights(con, profile, garmin_file):
    rows = [{"exercise": "seated cable row", "reps": 12, "weight_kg": w * LB} for w in (30, 70, 100, 100, 100)]
    path = garmin_file([_with_sets(1, "2025-03-05 18:00", rows + [_pull(5, 120, "1:44")],
                                   exercises=[{"exercise": "seated cable row", "reps": 60, "sets": 5,
                                               "avg_weight_per_rep_kg": 80 * LB, "max_weight_kg": 100 * LB}])])
    counts = garmin.import_listing(con, [path], profile)
    assert counts["rows"] == 6 and counts["sessions_with_sets"] == 1
    row = _rows(con, "source_exercise = 'seated cable row'")
    assert [r["granularity"] for r in row] == ["set"] * 5
    assert [round(r["load_kg"] / LB) for r in row] == [30, 70, 100, 100, 100]
    assert round(max(r["load_max_kg"] for r in row) / LB) == 100        # the top weight, not the 80 lb average
    pull = _rows(con, "exercise_id = 'pull_up'")[0]
    assert pull["peak_hr"] == 120 and pull["avg_hr"] == 110
    assert pull["duration_seconds"] == 55 and pull["rest_after_seconds"] == 104
    assert pull["load_convention"] == "bodyweight"


def test_a_session_whose_sets_have_no_names_falls_back_to_its_totals(con, profile, garmin_file):
    path = garmin_file([_with_sets(1, "2025-03-05 18:00", [{"reps": 8, "weight_kg": 20}, {"exercise": "row", "reps": 8}],
                                   exercises=[{"exercise": "seated cable row", "reps": 16, "sets": 2,
                                               "avg_weight_per_rep_kg": 20, "max_weight_kg": 20}])])
    garmin.import_listing(con, [path], profile)
    assert [r["granularity"] for r in _rows(con)] == ["exercise_total"]


# Rows spread from totals -----------------------------------------------------

def test_rows_spread_from_watch_totals_arrive_as_estimates(con, profile, tmp_path):
    day = "2025-03-05"
    sets = [_set("s1", "w1", day), _set("s2", "w1", day), _set("s3", "w1", day)]
    sets[0]["estimated"] = True
    sets[1]["notes"] = "From Garmin totals: 3 sets, 30 reps, average weight."   # made before the phone marked them
    sets[2]["peakHeartRate"] = 131
    sets[2]["restAfterSeconds"] = 95
    app_export.import_export(con, _export(tmp_path / "x.json", [_workout("w1", day, "Legs")], sets), profile)
    rows = _rows(con)
    assert [r["granularity"] for r in rows] == ["estimated", "estimated", "set"]
    assert rows[2]["peak_hr"] == 131 and rows[2]["rest_after_seconds"] == 95


def test_an_estimate_is_no_load_to_jump_from_or_to(con):
    start = date(2025, 3, 3)
    for i in range(3):                                                   # averages of 70 lb, spread from totals
        add_set(con, start + timedelta(days=2 * i), name="Row", load_kg=70 * LB)
    con.execute("UPDATE set_entry SET granularity = 'estimated'")
    add_set(con, start + timedelta(days=8), name="Row", load_kg=100 * LB)  # a measured 100 lb top set
    add_set(con, start + timedelta(days=10), name="Row", load_kg=80 * LB, source="other")
    con.execute("UPDATE set_entry SET granularity = 'estimated' WHERE source = 'other'")
    _run(con)
    assert _found(con, "intensity_jump") == []                          # no measured load before it
    assert _found(con, "layoff_no_step_back") == []


# Reps as the intensity ---------------------------------------------------------

def _pull_session(con, day, reps, peaks=None):
    for k, n in enumerate(reps):
        add_set(con, day, exercise_id="pull_up", name="pull up", load_kg=72.0, reps=n)
        if peaks:
            con.execute("UPDATE set_entry SET peak_hr = ? WHERE session_id = ? AND position = ?",
                        (peaks[k], f"test:{day.isoformat()}", k))


def test_a_top_set_well_past_the_28_day_best_is_a_rep_jump(con):
    day = date(2025, 4, 1)
    for back, reps in [(20, [5, 6, 6]), (13, [6, 7, 6]), (6, [5, 6, 6])]:
        _pull_session(con, day - timedelta(days=back), reps)
    _pull_session(con, day, [4, 6, 6, 9], peaks=[104, 106, 116, 139])
    _run(con)
    jumps = _found(con, "rep_jump")
    assert [j["day"] for j in jumps] == [day.isoformat()]
    assert jumps[0]["value"] == round(9 / 7, 2) and jumps[0]["threshold"] == 1.2
    assert "top set of 9 reps against a 28-day best of 7" in jumps[0]["detail"]
    assert "peaked at 139 against 104 to 116" in jumps[0]["detail"]
    assert _found(con, "freeze") == []                                   # the load never moves, the reps do


def test_one_more_rep_is_not_a_rep_jump_and_a_lighter_load_is_not_compared(con):
    day = date(2025, 4, 1)
    for back in (14, 7):
        add_set(con, day - timedelta(days=back), name="Squat", exercise_id="squat", load_kg=100, reps=8)
    add_set(con, day, name="Squat", exercise_id="squat", load_kg=100, reps=9)           # 1.125 times
    add_set(con, day + timedelta(days=3), name="Squat", exercise_id="squat", load_kg=80, reps=14)  # lighter: no best at it
    _run(con)
    assert _found(con, "rep_jump") == []


def test_more_reps_at_a_heavier_load_than_the_best_is_a_rep_jump(con):
    day = date(2025, 4, 1)
    add_set(con, day - timedelta(days=10), name="Squat", exercise_id="squat", load_kg=100, reps=5)
    add_set(con, day, name="Squat", exercise_id="squat", load_kg=105, reps=8)
    _run(con)
    assert [j["day"] for j in _found(con, "rep_jump")] == [day.isoformat()]


def test_a_warm_up_and_an_estimate_are_not_top_sets(con):
    day = date(2025, 4, 1)
    add_set(con, day - timedelta(days=10), name="Squat", exercise_id="squat", load_kg=100, reps=5)
    add_set(con, day, name="Squat", exercise_id="squat", load_kg=100, reps=12)
    con.execute("UPDATE set_entry SET set_type = 'warmup' WHERE day = ?", (day.isoformat(),))
    add_set(con, day + timedelta(days=2), name="Squat", exercise_id="squat", load_kg=100, reps=12)
    con.execute("UPDATE set_entry SET granularity = 'estimated' WHERE day = ?", ((day + timedelta(days=2)).isoformat(),))
    _run(con)
    assert _found(con, "rep_jump") == []


# Unchanged -------------------------------------------------------------------

def test_unchanged_means_the_same_top_load_and_the_same_top_set(con):
    day = date(2025, 4, 1)
    for k in range(7):
        add_set(con, day + timedelta(days=5 * k), name="Leg Press", exercise_id="leg_press", load_kg=100, reps=10)
    _run(con)
    frozen = _found(con, "freeze")
    assert frozen and "10 reps in the top set" in frozen[-1]["detail"]


def test_body_weight_sets_whose_reps_move_are_not_unchanged(con):
    day = date(2025, 4, 1)
    for k, reps in enumerate([5, 6, 6, 7, 6, 7, 6, 7]):
        _pull_session(con, day + timedelta(days=5 * k), [reps])
    _run(con)
    assert _found(con, "freeze") == []


def test_totals_with_no_sets_are_not_known_to_be_unchanged(con):
    day = date(2025, 4, 1)
    for k in range(7):
        add_set(con, day + timedelta(days=5 * k), name="Leg Press", exercise_id="leg_press", load_kg=100, reps=30)
    con.execute("UPDATE set_entry SET granularity = 'exercise_total'")
    _run(con)
    assert _found(con, "freeze") == []
