"""Round four: adversarial tests for the newest flags, the ledger's inputs, the app
importer and the build's skip rules. Synthetic data only."""

import json
from datetime import date, timedelta

from rehabit import cli, db, flags, ledger
from rehabit.importers import app, garmin_daily

START = date(2026, 1, 5)


def _steps(con, day, value, source="watch"):
    con.execute("INSERT INTO daily_metric(day, metric, value, unit, source) VALUES (?,?,?,?,?)",
                (day.isoformat(), "steps", value, "steps", source))


def _curl(con, day, reps, kg):
    ds = day.isoformat()
    sid = f"t:{ds}"
    con.execute("INSERT OR IGNORE INTO session(id, start, day, kind, title, source, source_id, imported_at)"
                " VALUES (?,?,?,?,?,?,?,?)", (sid, f"{ds} 18:00", ds, "gym", "Arms", "test", sid, db.now()))
    con.execute(
        "INSERT INTO set_entry(id, session_id, day, position, exercise_id, source_exercise, granularity,"
        " side, kind, reps, load_kg, load_max_kg, source) VALUES (?,?,?,?,?,?,?,?,?,?,?,?,?)",
        (f"{sid}:{reps}:{kg}", sid, ds, 0, "curl", "Biceps Curl (Dumbbell)", "set", "both", "reps",
         reps, kg, kg, "test"))


def _flags(con, kind, scope=None):
    sql = "SELECT day, scope, side, value, threshold, detail FROM flag WHERE kind = ?"
    args = [kind]
    if scope:
        sql += " AND scope = ?"
        args.append(scope)
    return [dict(r) for r in con.execute(sql + " ORDER BY day", args)]


# 1. flags.py: heavy_pair and activity_jump ------------------------------------

def test_heavy_pair_does_not_call_a_light_day_heavy_because_most_days_were_zero(con):
    """Biceps trained every few weeks with 12 good reps; then two days of 3 light
    reps. On fewer than one day in ten the tissue had any load, so the "top 10
    percent" cutoff is 0 and any load at all is a "heavy day"."""
    for i in range(90):
        _steps(con, START + timedelta(days=i), 8000)
    for i in (10, 30, 50):
        _curl(con, START + timedelta(days=i), 12, 12.0)
    _curl(con, START + timedelta(days=80), 3, 8.0)
    _curl(con, START + timedelta(days=81), 3, 8.0)
    ledger.compute(con)
    flags.compute(con)
    assert _flags(con, "heavy_pair", "biceps") == []


def test_heavy_pair_stays_silent_until_thirty_real_days(con):
    """A step record only 25 days long. The ledger fills the 28 days before the
    first reading with the median, and the rule counts those filled days as its
    30 earlier values, so it fires within the first three weeks of the record."""
    for i in range(25):
        _steps(con, START + timedelta(days=i), 6000 + (i * 2731) % 5000)
    ledger.compute(con)
    flags.compute(con)
    fired = _flags(con, "heavy_pair")
    assert fired == [], f"{len(fired)} heavy_pair flags in a 25-day record, first: {fired[:1]}"


def test_activity_jump_can_fire_for_yoga(con):
    """Weekly 30-minute yoga, then a 120-minute session: four times the typical
    load. Yoga has no tissue with role 'prime', so the rule has nowhere to put the
    flag and stays silent for this kind forever."""
    for week in range(8):
        d = (START + timedelta(days=7 * week)).isoformat()
        con.execute(
            "INSERT INTO session(id, start, day, kind, title, activity_type, minutes, source, source_id,"
            " imported_at) VALUES (?,?,?,?,?,?,?,?,?,?)",
            (f"y{week}", f"{d} 08:00", d, "cardio", "Yoga", "yoga", 30 if week < 7 else 120,
             "test", f"y{week}", db.now()))
    ledger.compute(con)
    flags.compute(con)
    jumps = _flags(con, "activity_jump")
    assert jumps, "a yoga session four times the usual one raised no activity_jump"


# 3. importers/app.py and cli.py ------------------------------------------------

def _workout(wid, day, title="Workout", activity=None, minutes=60):
    w = {"id": wid, "title": title, "start": f"{day}T17:00:00.000Z",
         "end": f"{day}T17:{minutes:02d}:00.000Z" if minutes < 60 else f"{day}T18:00:00.000Z",
         "startDay": day, "notes": "", "updatedAt": f"{day}T18:00:00.000Z"}
    if activity is not None:
        w["activity"] = activity
    return w


def _export(path, workouts=(), sets=(), metrics=()):
    path.write_text(json.dumps({"schemaVersion": 1, "profile": {}, "workouts": list(workouts),
                                "sets": list(sets), "injuries": [], "painChecks": [],
                                "dailyMetrics": list(metrics)}))
    return path


def test_a_daily_metric_that_is_not_a_number_does_not_crash_the_ledger(con, profile, tmp_path):
    """The importer checks every number in a workout's activity but stores a daily
    metric's value as it comes. A step count of "n/a" is kept as text in the REAL
    column, passes `value > 0` in SQLite, and walking_reps then compares text with 0."""
    metrics = [{"day": (START + timedelta(days=i)).isoformat(), "metric": "steps", "value": 7000,
                "source": "iphone"} for i in range(5)]
    metrics.append({"day": (START + timedelta(days=5)).isoformat(), "metric": "steps", "value": "n/a",
                    "source": "iphone"})
    app.import_export(con, _export(tmp_path / "app.json", metrics=metrics), profile)
    ledger.compute(con)          # TypeError: '>' not supported between 'str' and 'int'
    assert con.execute("SELECT COUNT(*) FROM tissue_load_day WHERE tissue_id = 'calf'").fetchone()[0] > 0


def test_rebuilding_keeps_garmin_daily_days_the_app_export_does_not_hold(con, profile, tmp_path):
    """The phone files metrics it read from Garmin under the source "garmin", the
    same name the direct Garmin daily importer uses. The app import remembers
    "garmin" as one of its sources, and on the next build deletes every "garmin"
    row, including the days that only the direct import had."""
    days = [(START + timedelta(days=i)).isoformat() for i in range(10)]
    daily = tmp_path / "garmin_daily.json"
    daily.write_text(json.dumps({"days": [{"date": d, "steps": 8000 + i, "heart_rate": {"resting": 52}}
                                          for i, d in enumerate(days)]}))
    phone = _export(tmp_path / "app.json", metrics=[
        {"day": d, "metric": "steps", "value": 8100, "source": "garmin"} for d in days[5:]])
    for _ in range(2):           # the same build, run on two syncs
        garmin_daily.import_files(con, [daily])
        app.import_export(con, phone, profile)
    kept = {r[0] for r in con.execute("SELECT day FROM daily_metric WHERE metric = 'steps'")}
    assert set(days[:5]) <= kept, f"steps lost on {sorted(set(days[:5]) - kept)}"
    rhr = {r[0] for r in con.execute("SELECT day FROM daily_metric WHERE metric = 'resting_hr'")}
    assert rhr == set(days), f"resting heart rate lost on {sorted(set(days) - rhr)}"


def _garmin_listing(path, activities):
    path.write_text(json.dumps({"activities": activities}))
    return str(path)


def _build(tmp_path, *extra):
    cli.main(["build", "--db", str(tmp_path / "r.db"), *extra])
    con = db.connect(tmp_path / "r.db")
    return con


def test_garmin_skip_does_not_drop_activities_the_listing_does_not_hold(tmp_path, capsys):
    """With --garmin, every app workout whose id starts with "garmin:" is skipped,
    whether or not the listing holds it. A run the phone read from Garmin after the
    listing was saved is then in neither source and is lost."""
    listing = _garmin_listing(tmp_path / "g.json", [
        {"activity_id": 111, "start": "2026-03-02 08:00:00", "type_key": "running", "name": "Run",
         "duration_minutes": 30}])
    run = _workout("garmin:9f3a1c", "2026-03-20", "Evening Run", minutes=45,
                   activity={"type": "running", "averageHeartRate": 150})
    phone = _export(tmp_path / "app.json", workouts=[run])
    con = _build(tmp_path, "--garmin", listing, "--app-export", str(phone))
    days = {r[0] for r in con.execute("SELECT day FROM session WHERE activity_type = 'running'")}
    assert "2026-03-20" in days, f"running sessions kept: {sorted(days)}"


def test_a_build_without_garmin_does_not_count_a_garmin_session_twice(tmp_path, capsys):
    """Build once with --garmin (the app's copy is skipped), then again with the app
    export only: the Garmin importer does not run, so its rows stay in the database,
    and the app's copy of the same session is no longer skipped. One strength
    session is now two."""
    listing = _garmin_listing(tmp_path / "g.json", [
        {"activity_id": 111, "start": "2026-03-02 17:00:00", "type_key": "strength_training",
         "name": "Strength", "duration_minutes": 60,
         "strength": {"exercises": [{"exercise": "Lat Pulldown", "sets": 3, "reps": 30,
                                     "avg_weight_per_rep_kg": 50, "max_weight_kg": 50}]}}])
    same = _workout(app.import_id("garmin", "111"), "2026-03-02", "Strength")   # the id the phone gives activity 111
    sets = [{"id": f"s{i}", "workoutID": app.import_id("garmin", "111"), "workoutDay": "2026-03-02", "position": i,
             "exercise": "Lat Pulldown", "pattern": "pulldown", "side": "both", "kind": "reps",
             "reps": 10, "loadValue": 50, "loadUnit": "kg", "convention": "total"} for i in range(3)]
    phone = _export(tmp_path / "app.json", workouts=[same], sets=sets)
    _build(tmp_path, "--garmin", listing, "--app-export", str(phone)).close()
    con = _build(tmp_path, "--app-export", str(phone))
    lats = con.execute("SELECT dose FROM tissue_load_day WHERE tissue_id = 'lats' AND side = 'left'"
                       " AND day = '2026-03-02'").fetchone()[0]
    sessions = con.execute("SELECT id FROM session WHERE day = '2026-03-02'").fetchall()
    assert lats == 30, f"lats dose {lats} from sessions {[r[0] for r in sessions]}"
