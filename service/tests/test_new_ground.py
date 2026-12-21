"""Steps in load: a first time in 28 days, a load above the 28-day heaviest, what a
strain does to both, and gaps read from every day an exercise was done. Made-up data."""

import json
from datetime import date, timedelta

from rehabit import digest, flags, ledger, library, replay
from tests.test_model import add_set

LB = 0.45359237
DAY = date(2025, 5, 1)


def _found(con, kind):
    return [(r["day"], r["side"], r["detail"]) for r in con.execute(
        "SELECT * FROM flag WHERE kind = ? ORDER BY day, id", (kind,))]


def _run(con):
    ledger.compute(con)
    return flags.compute(con)


def _at(days):
    return DAY + timedelta(days=days)


def _press(con, days, lb, side="right", name="Dumbbell Press", **kw):
    add_set(con, _at(days), name=name, load_kg=None if lb is None else lb * LB, side=side, **kw)


def _strain(con, days, side="right", tissues=("pec_major",), label="Right pec strain"):
    con.execute("INSERT INTO injury(id, label, side, onset, onset_precision, tissues) VALUES (?,?,?,?,?,?)",
                (label, label, side, _at(days).isoformat(), "day", json.dumps(list(tissues))))


def _estimated(con, days, name="Dumbbell Press", side="right", source="watch"):
    add_set(con, _at(days), name=name, load_kg=10.0, side=side, source=source)
    con.execute("UPDATE set_entry SET granularity = 'estimated' WHERE source = ?", (source,))


# A strain resets what a load is compared with --------------------------------

def test_after_a_strain_loads_are_compared_with_those_since(con):
    for days, lb in ((-20, 30), (-9, 35), (-5, 35), (0, 35)):
        _press(con, days, lb)
    _strain(con, 0)
    _press(con, 7, 15)
    _press(con, 10, 20)
    _run(con)
    # Against the 35 lb that hurt it, neither 15 nor 20 would be a step.
    assert _found(con, "first_time") == [
        (_at(7).isoformat(), "right", "Dumbbell Press (right): first time since Right pec strain on May 1")]
    jumps = [x for x in _found(con, "intensity_jump") if x[0] > DAY.isoformat()]
    assert jumps == [(_at(10).isoformat(), "right",
                      "Dumbbell Press (right) at 20 lb, 1.33 times the heaviest since Right pec strain on May 1 (15 lb)")]


def test_a_strain_resets_only_its_own_side_and_what_loads_it(con):
    _press(con, -3, 30)                                                   # so the record is not empty before
    for name, side, pattern in (("Dumbbell Press", "left", "press_horizontal"), ("Leg Press", "both", "leg_press"),
                                ("Bench Press", "both", "press_horizontal")):
        _press(con, -3, 35, side=side, name=name, exercise_id=pattern)
        _press(con, 4, 35, side=side, name=name, exercise_id=pattern)
    _strain(con, 0)
    _run(con)
    # The bench press works both arms, so the injured one is in it.
    assert [d for _, _, d in _found(con, "first_time")] == ["Bench Press: first time since Right pec strain on May 1"]


def test_a_strain_older_than_the_window_changes_nothing(con):
    _strain(con, 0)
    for days, lb in ((30, 35), (36, 36)):
        _press(con, days, lb)
    _run(con)
    assert _found(con, "first_time") == [] and _found(con, "intensity_jump") == []


# Every limb, first times, and the start of a record ------------------------------

def test_a_step_is_said_for_a_leg_as_for_an_arm(con):
    for days, lb in ((-10, 118), (-5, 118), (0, 167)):
        _press(con, days, lb, side="both", name="Leg Press", exercise_id="leg_press")
    _run(con)
    assert [d for _, _, d in _found(con, "intensity_jump")] == [
        "Leg Press at 167 lb, 1.42 times the heaviest of the 28 days before (118 lb)"]


def test_first_time_needs_more_than_28_days_and_a_record_that_long(con):
    _press(con, 0, 30)
    _press(con, 10, 30, name="Fly")                                         # the record is ten days old
    _press(con, 28, 30)                                                     # 28 days is a layoff, not a first
    _press(con, 57, 30)
    _press(con, 57, 20, name="Push Press")
    _run(con)
    assert _found(con, "first_time") == [
        (_at(57).isoformat(), "right", "Dumbbell Press (right): first time in 29 days"),
        (_at(57).isoformat(), "right", "Push Press (right): first time on record")]
    assert [x[0] for x in _found(con, "layoff_no_step_back")] == [_at(28).isoformat()]   # and not said twice on day 57


# A gap is read from every day the exercise was done ---------------------------------

def test_an_estimated_session_ends_a_gap_though_it_gives_no_load(con):
    _press(con, 0, 30)
    _estimated(con, 20, name="dumbbell press")                              # another source, spread from totals
    _press(con, 26, 30)
    _press(con, 60, 30)
    _estimated(con, 50, name="dumbbell press")
    _run(con)
    gaps = {r["day"]: r["value"] for r in con.execute("SELECT day, value FROM flag WHERE kind = 'layoff_no_step_back'")}
    assert gaps == {_at(60).isoformat(): 10}                                # not 34; and day 26 is 6 days on, not 26
    assert all(x[0] != _at(60).isoformat() for x in _found(con, "first_time"))


# The weeks after a return are one row, and steps come with how common they are ------

def test_the_weeks_after_a_return_are_one_row(con):
    add_set(con, DAY)
    for days in (30, 33, 40, 47, 80, 120, 125):
        add_set(con, _at(days))
    _run(con)
    rows = [(r["day"], r["value"]) for r in con.execute(
        "SELECT * FROM flag WHERE kind = 're_entry_period' AND scope = 'pec_major' AND side = 'left' ORDER BY day")]
    assert rows == [(_at(47).isoformat(), 17), (_at(125).isoformat(), 5)]    # one for each return with a session after it


def test_new_ground_says_how_many_training_days_had_a_step(con):
    for days, lb in ((0, 30), (5, 30), (10, 40), (15, 40), (60, 40)):
        _press(con, days, lb)
    _run(con)
    said = digest.new_ground(con, _at(60).isoformat())
    assert (said["training_days"], said["days_with_a_step"]) == (5, 2)
    firsts = digest.statements(con, _at(60).isoformat(), _at(60).isoformat(), kind="first_time")
    assert [s["statement"] for s in firsts] == ["Dumbbell Press (right): first time in 45 days."]
    assert "spike" not in replay.KINDS and "first_time" in replay.KINDS


def test_expected_pain_and_the_site_of_a_sets_pain_come_in_beside_the_readings(con, profile, tmp_path):
    from rehabit.importers import app
    from tests.test_round5_attack import _export, _set, _workout
    workout = _workout("w1", "2025-03-05", "Push")
    workout["expectedPain"] = {"pec": 3, "bad": "x"}
    sets = [_set("s1", "w1", "2025-03-05"), _set("s2", "w1", "2025-03-05")]
    sets[0]["pain"], sets[0]["painInjuryID"] = 2, "pec"
    for _ in range(2):                                                       # a second export replaces the first
        app.import_export(con, _export(tmp_path / "x.json", [workout], sets), profile)
    assert [tuple(r) for r in con.execute("SELECT session_id, injury_id, pain FROM pain_expected")] == [("app:w1", "app:pec", 3)]
    assert [r[0] for r in con.execute("SELECT pain_injury_id FROM set_entry ORDER BY id")] == ["app:pec", None]
    assert con.execute("SELECT COUNT(*) FROM pain_check").fetchone()[0] == 0


# One exercise under two names --------------------------------------------------

SAME = [("Dumbbell Bench Press", "Bench Press (Dumbbell)"), ("Barbell Biceps Curl", "Bicep Curl (Barbell)"),
        ("Dumbbell Lateral Raise", "Lateral Raise (Dumbbell)"), ("Leg Press", "Leg Press (Machine)"),
        ("Dumbbell Flye", "Chest Fly (Dumbbell)"), ("Pullups", "Pull-Up"), ("Seated Cable Row", "Seated Row (Cable)"),
        ("Lat Pulldown", "lat pulldown (cable) "), ("One Arm Cable Lateral Raise", "Single-Arm Lateral Raise (Cable)"),
        ("Slow Crunches", "Slow crunch"), ("Triceps Pushdown", "Triceps Pushdown (Cable)")]
APART = [("Bench Press", "Bench Press (Barbell)"), ("Curl", "Bicep Curl (Barbell)"), ("Pull Up", "Weighted Pull Up"),
         ("Bicep Curl (Barbell)", "Close Grip Barbell Curl"), ("Bench Press (Dumbbell)", "Incline Bench Press (Dumbbell)"),
         ("Bench Press (Dumbbell)", "Single-Arm Bench Press (Dumbbell)"), ("Row", "Barbell Row")]


def test_names_of_one_exercise_share_a_key_and_others_do_not():
    for a, b in SAME:
        assert library.name_key(a) == library.name_key(b), (a, b)
    for a, b in APART:
        assert library.name_key(a) != library.name_key(b), (a, b)
    names = [c["name"] for c in library.export()["catalogue"]]
    assert len({library.name_key(n) for n in names}) == len(names)


def test_another_name_for_an_exercise_is_not_a_first_time_and_its_loads_count(con):
    _press(con, -400, 30, name="Bench Press (Dumbbell)")
    _press(con, 0, 20, name="Dumbbell Bench Press")
    _press(con, 9, 30, name="Dumbbell Bench Press")
    _press(con, 16, 35, name="Bench Press (Dumbbell)")
    _run(con)
    assert _found(con, "first_time") == []
    assert _found(con, "intensity_jump")[-1] == (
        _at(16).isoformat(), "right", "Bench Press (Dumbbell) (right) at 35 lb, 1.17 times the heaviest of the 28 days before (30 lb)")


# What the record cannot say ------------------------------------------------------

def test_an_average_shows_a_load_is_not_new_but_is_nothing_to_step_from(con):
    _press(con, -8, 30)
    _press(con, 0, 35)
    con.execute("UPDATE set_entry SET granularity = 'estimated' WHERE day = ?", (DAY.isoformat(),))
    _press(con, 9, 35)
    _press(con, 12, 45)
    _run(con)
    # The step was on the day of the average, not the next time 35 lb was lifted.
    # 45 lb is a step from the measured 35 lb.
    assert _found(con, "intensity_jump") == [
        (_at(0).isoformat(), "right", "Dumbbell Press (right) at least 35 lb, 1.17 times the heaviest of the 28 days before (30 lb)"),
        (_at(12).isoformat(), "right", "Dumbbell Press (right) at 45 lb, 1.29 times the heaviest of the 28 days before (35 lb)")]


def test_a_dumbbell_in_each_hand_counts_for_one_arm(con):
    _press(con, -8, 30)
    _press(con, 0, 35, side="both")
    _press(con, 5, 35)
    con.execute("UPDATE set_entry SET load_convention = 'per_hand'")
    _run(con)
    assert [x for x in _found(con, "intensity_jump") if x[1] == "right"] == []
    con.execute("UPDATE set_entry SET load_convention = 'total'")          # a bar in two hands is not that load on one
    _run(con)
    assert [x[0] for x in _found(con, "intensity_jump") if x[1] == "right"] == [_at(5).isoformat()]


def test_the_first_weeks_after_a_gap_in_the_record_are_no_first_times(con):
    _press(con, -900, 60)
    _press(con, 0, 20)
    _press(con, 10, 20, side="left")
    _press(con, 40, 20, name="Dumbbell Press")
    _press(con, 41, 20, name="Leg Press", side="both")
    _press(con, -899, 100, name="Leg Press", side="both")
    _run(con)
    assert _found(con, "first_time") == [
        (_at(40).isoformat(), "right", "Dumbbell Press (right): first time in 40 days"),
        (_at(41).isoformat(), "both", f"Leg Press: first time on record since {_at(-899):%b} {_at(-899).day}, {_at(-899).year}")]
    assert [x for x in _found(con, "layoff_no_step_back") if x[0] == DAY.isoformat()] == []


def test_replay_does_not_read_an_unrecorded_stretch_as_quiet(con):
    for days in (-900, -893, -886):
        _press(con, days, 40)
    for days in range(0, 120, 7):
        _press(con, days, 20)
    _strain(con, -300, label="Unrecorded")
    _strain(con, 10, label="Partly")
    _strain(con, 100, label="Recorded")
    _run(con)
    by = {r["injury"]: r for r in replay.replay(con)}
    none, partly, full = by["Unrecorded"], by["Partly"], by["Recorded"]
    assert (none["coverage"], partly["coverage"], full["coverage"]) == ("none", "partial", "full")
    assert none["kinds"]["intensity_jump"]["count"] is None and not none["kinds"]["intensity_jump"]["measured"]
    assert not partly["kinds"]["first_time"]["measured"]
    assert full["kinds"]["intensity_jump"] == {**full["kinds"]["intensity_jump"], "count": 0, "measured": True}
    # Chance is counted in recorded stretches only: 120 days less the first 28.
    assert 0 < full["comparison_windows"] <= 13
    assert "no session on record in it" in replay.format_report(list(by.values()))


def test_a_long_session_is_set_beside_an_injury_of_what_it_loads(con):
    def session(days, minutes, title, counts_as=None):
        con.execute("INSERT INTO session(id, start, day, kind, title, activity_type, minutes, source, source_id, imported_at, counts_as)"
                    " VALUES (?,?,?,?,?,?,?,?,?,?,?)", (f"a{days}", f"{_at(days)} 18:00", _at(days).isoformat(), "cardio", title,
                                                      "indoor_cardio", minutes, "test", f"a{days}", "now", counts_as))
    for days in range(0, 70, 7):
        session(days, 13, "Cardio")
    session(71, 67, "Cardio", "pickleball")
    _strain(con, 71, tissues=("calf",), label="Right calf strain")
    _run(con)
    assert replay.replay(con)[0]["kinds"]["session_jump"]["count"] == 1
    con.execute("UPDATE session SET counts_as = NULL")                     # nobody has said what it was
    _run(con)
    assert replay.replay(con)[0]["kinds"]["session_jump"]["count"] == 0
