"""Round five: adversarial tests for the material-dose rule, the activity rules,
the digest, the overview and the app importer's skip and replace rules.
Every record here is made up."""

import json
from datetime import date, timedelta

from rehabit import db, digest, flags, ledger
from rehabit.importers import app, garmin_daily, hevy
from rehabit.mcp_server import Tools

DAY = date(2026, 6, 1)


# helpers ---------------------------------------------------------------------

def _steps(con, day, value, source="watch"):
    con.execute("INSERT INTO daily_metric(day, metric, value, unit, source) VALUES (?,?,?,?,?)",
                (day.isoformat(), "steps", value, "steps", source))


def _calf_raise(con, day, reps):
    ds = day.isoformat()
    sid = f"t:calf:{ds}"
    con.execute("INSERT OR IGNORE INTO session(id, start, day, kind, title, source, source_id, imported_at)"
                " VALUES (?,?,?,?,?,?,?,?)", (sid, f"{ds} 18:00", ds, "gym", "Legs", "test", sid, db.now()))
    con.execute(
        "INSERT INTO set_entry(id, session_id, day, position, exercise_id, source_exercise, granularity,"
        " side, kind, reps, source) VALUES (?,?,?,?,?,?,?,?,?,?,?)",
        (f"{sid}:{reps}", sid, ds, 0, "calf_raise", "Calf Raise (Bodyweight)", "set", "both", "reps",
         reps, "test"))


def _activity(con, day, activity_type, minutes, n=0, avg_hr=None, max_hr=None, counts_as=None):
    sid = f"t:{activity_type}:{day}:{n}"
    con.execute(
        "INSERT INTO session(id, start, day, kind, title, activity_type, minutes, avg_hr, max_hr, counts_as,"
        " source, source_id, imported_at) VALUES (?,?,?,?,?,?,?,?,?,?,?,?,?)",
        (sid, f"{day} 08:{n:02d}", day.isoformat(), "cardio", None, activity_type, minutes, avg_hr, max_hr,
         counts_as, "test", sid, db.now()))


def _run(con):
    ledger.compute(con)
    flags.compute(con)


def _flags(con, kind, scope=None, side="left"):
    sql, args = "SELECT day, value, detail, exercise_id FROM flag WHERE kind = ? AND side IS ?", [kind, side]
    if scope:
        sql += " AND scope = ?"
        args.append(scope)
    return [dict(r) for r in con.execute(sql + " ORDER BY day", args)]


def _db_path(con):
    return con.execute("PRAGMA database_list").fetchone()[2]


def _workout(wid, day, title, start_hour=17, activity=None):
    w = {"id": wid, "title": title, "start": f"{day}T{start_hour:02d}:00:00.000Z",
         "end": f"{day}T{start_hour:02d}:45:00.000Z", "startDay": day, "notes": "",
         "updatedAt": f"{day}T{start_hour:02d}:45:00.000Z"}
    if activity is not None:
        w["activity"] = activity
    return w


def _set(sid, wid, day, reps=10, kg=60.0, pattern="squat", exercise="Squat (Barbell)"):
    return {"id": sid, "workoutID": wid, "workoutDay": day, "position": 0, "exercise": exercise,
            "pattern": pattern, "side": "both", "kind": "reps", "reps": reps, "loadValue": kg,
            "loadUnit": "kg", "convention": "total"}


def _export(path, workouts=(), sets=(), metrics=(), profile=None):
    path.write_text(json.dumps({"schemaVersion": 1, "profile": profile or {}, "workouts": list(workouts),
                                "sets": list(sets), "injuries": [], "painChecks": [],
                                "dailyMetrics": list(metrics)}))
    return path


HEVY_HEADER = ('"title","start_time","end_time","description","exercise_title","superset_id",'
               '"exercise_notes","set_index","set_type","weight_lbs","reps","distance_miles",'
               '"duration_seconds","rpe"\n')


# 1. flags.py: the material rule ------------------------------------------------

def test_calf_trained_every_three_days_is_not_back_under_load_after_three_weeks_without(con):
    """8000 steps a day (40 effective reps on the calf). One 60-rep calf raise
    session, then 36 reps every third day for six weeks, then 60 again. The 36-rep
    sessions are below the calf's usual day, so `last_loaded` never moves and the
    60-rep session is a "re_entry" with a gap of 45 days. The digest then tells the
    reader the calf is "back under load after three weeks or more without" when it
    was trained fourteen times in those weeks."""
    for i in range(150):
        _steps(con, DAY - timedelta(days=i), 8000)
    _calf_raise(con, DAY - timedelta(days=45), 60)
    for k in range(14):
        _calf_raise(con, DAY - timedelta(days=42 - 3 * k), 36)
    _calf_raise(con, DAY, 60)
    _run(con)
    said = [s["statement"] for s in digest.statements(con, DAY.isoformat(), DAY.isoformat())
            if s["kind"] == "re_entry"]
    assert said == [], said


def test_weekly_pickleball_is_not_a_return_for_the_glute_med(con):
    """Pickleball every Saturday for eight weeks, by a person walking 8000 steps a
    day. The glute med walks (share 0.4: 16 a day) and its usual day is about 18;
    a game of 6000 steps puts 24 on it, one of 4000 puts 16. So the games of 4000
    steps do not count, and the first 6000-step game after six of them is a
    re_entry of 49 days: "Back under load after three weeks or more without: glute med",
    about a tissue loaded every day and played on every week. The 120-day volume
    check shows this on ordinary records (glute med and hip flexors re_entry at
    28 and 35 days)."""
    for i in range(120):
        _steps(con, DAY - timedelta(days=i), 8000)
    saturdays = [DAY - timedelta(days=7 * k) for k in range(8, -1, -1)]
    for n, d in enumerate(saturdays):
        game = 6000 if n in (0, 1, 8) else 4000
        con.execute(
            "INSERT INTO session(id, start, day, kind, title, activity_type, minutes, steps,"
            " source, source_id, imported_at) VALUES (?,?,?,?,?,?,?,?,?,?,?)",
            (f"p{n}", f"{d} 10:00", d.isoformat(), "sport", "Pickleball", "pickleball", 90, game,
             "test", f"p{n}", db.now()))
    _run(con)
    said = [s["statement"] for s in digest.statements(con, saturdays[0].isoformat(), DAY.isoformat(),
                                                      kind="re_entry", scope="glute_med")]
    assert said == [], said


def test_a_calf_raise_return_after_thirty_days_is_a_return(con):
    """Calf raises (3 x 12 = 36 reps) twice a week for eight weeks, 38 days off,
    then 36 again, by a person walking 9000 steps a day (45 effective reps on the
    calf). The calf's usual whole day (chronic, walking and training) is 44 to 54
    in those weeks and 48.6 the day before the return, so no session ever counts:
    the return raises no re_entry, and the earlier eight weeks were never "loaded"
    either. Under the old rule (any dose > 0) this was a re_entry."""
    for i in range(150):
        _steps(con, DAY - timedelta(days=i), 9000)
    for week in range(8):
        for off in (0, 3):
            _calf_raise(con, DAY - timedelta(days=90 - 7 * week - off), 36)
    _calf_raise(con, DAY, 36)
    last_before = max(r[0] for r in con.execute("SELECT day FROM set_entry WHERE day < ?", (DAY.isoformat(),)))
    assert (DAY - date.fromisoformat(last_before)).days >= 30
    _run(con)
    assert [f["day"] for f in _flags(con, "re_entry", "calf")] == [DAY.isoformat()]


def test_a_tissue_with_one_old_step_day_is_not_said_to_walk_daily(con):
    """One step reading 200 days ago fills 29 days of walking. Its walking_chronic
    then decays but stays above zero (rounded to 4 places) for about a year, so
    `walks` is true and a calf loaded after 60 days of nothing is "trained beyond
    its usual day for the first time in 60 days" instead of "loaded after 60 days
    with none"."""
    _steps(con, DAY - timedelta(days=200), 10000)
    _calf_raise(con, DAY - timedelta(days=60), 40)
    _calf_raise(con, DAY, 40)
    _run(con)
    hits = _flags(con, "re_entry", "calf")
    assert [h["day"] for h in hits] == [DAY.isoformat()]
    assert hits[0]["detail"] == "calf (left) loaded after 60 days with none", hits[0]["detail"]


# 2. flags.py: activity rules -----------------------------------------------------

def test_activity_jump_detail_reports_effective_reps_that_are_plain_reps(con):
    """Four earlier rides without a heart rate, today's with one (intensity about
    1.57). The jump is judged by length (plain reps), correctly, but the detail
    calls plain reps "effective reps": it says 30 while the ledger put 47 effective
    reps on the quads that day."""
    for i in range(30):
        con.execute("INSERT INTO daily_metric(day, metric, value, unit, source) VALUES (?,?,?,?,?)",
                    ((DAY - timedelta(days=i)).isoformat(), "resting_hr", 50, "bpm", "test"))
    for week in range(1, 5):
        _activity(con, DAY - timedelta(days=5 * week), "cycling", 60, max_hr=190)    # no average
    _activity(con, DAY - timedelta(days=200), "cycling", 60, max_hr=190)              # fifth max reading
    _activity(con, DAY, "cycling", 120, avg_hr=160, max_hr=185)
    _run(con)
    hits = _flags(con, "activity_jump", "quads")
    assert [h["day"] for h in hits] == [DAY.isoformat()]
    dose = con.execute("SELECT dose FROM tissue_load_day WHERE tissue_id = 'quads' AND side = 'left'"
                       " AND day = ?", (DAY.isoformat(),)).fetchone()[0]
    assert f"session of {dose:.0f} effective reps" in hits[0]["detail"], (dose, hits[0]["detail"])


def test_activity_jump_detail_numbers_agree_with_its_ratio(con):
    """Rides of 18.4 minutes (4.6 effective reps on the quads), then one of 29.6
    (7.4). The detail rounds each number on its own: "7 effective reps, 1.6 times
    the typical one ... (5)", and 7 is 1.4 times 5, under the 1.5 the rule needs."""
    for week in range(1, 4):
        _activity(con, DAY - timedelta(days=6 * week), "cycling", 18.4)
    _activity(con, DAY, "cycling", 29.6)
    _run(con)
    hits = _flags(con, "activity_jump", "quads")
    assert [h["day"] for h in hits] == [DAY.isoformat()]
    detail = hits[0]["detail"]
    session = float(detail.split("session of ")[1].split(" ")[0])
    typical = float(detail.rsplit("(", 1)[1].rstrip(")"))
    assert session / typical >= 1.5, detail


def test_a_recording_the_person_marked_as_running_with_no_type_raises_activity_flags(con):
    """The app stores a recording whose type is unknown but which the person said
    counts as running with activity_type NULL and counts_as 'running'. The ledger
    loads it as a run (`activity_doses` reads counts_as), but `_activity_flags`
    selects `activity_type IS NOT NULL` and never sees it: a run three times the
    longest of the last four weeks raises no session_jump. The same two runs with
    a type do."""
    _activity(con, DAY - timedelta(days=7), None, 20, counts_as="running")
    _activity(con, DAY, None, 60, counts_as="running")
    _run(con)
    loaded = con.execute("SELECT dose FROM tissue_load_day WHERE tissue_id = 'calf' AND side = 'left'"
                         " AND day = ?", (DAY.isoformat(),)).fetchone()[0]
    assert loaded > 0                       # the ledger counts it as a run
    jumps = con.execute("SELECT COUNT(*) FROM flag WHERE kind = 'session_jump'").fetchone()[0]
    assert jumps == 1


# 3. mcp_server.py: the overview's 14 days -----------------------------------------

def test_overview_shows_flags_raised_after_the_last_session(con):
    """The overview's 14 days end at the last *session*. A person who stops
    training (often because of the injury) keeps syncing steps and nights, and the
    flags those raise (here a resting heart rate rule and a step rule, five days
    after the last session) fall outside the window and are never shown."""
    con.execute("INSERT INTO session(id, start, day, kind, title, source, source_id, imported_at)"
                " VALUES ('s1', ?, ?, 'gym', 'Legs', 'test', 's1', ?)",
                (f"{DAY - timedelta(days=5)} 18:00", (DAY - timedelta(days=5)).isoformat(), db.now()))
    flags._insert(con, DAY, "rhr_elevated", "recovery", "resting_hr",
                  "7-day resting heart rate of 60 is 6.0 above the previous four weeks (54)", value=6)
    flags._insert(con, DAY, "step_day_jump", "steps", "steps", "20000 steps against a highest of 9000",
                  value=2.2)
    con.commit()
    recent = Tools(_db_path(con)).get_overview()["recent_flags"]
    assert recent["rows_per_rule"] == {"rhr_elevated": 1, "step_day_jump": 1}, recent


def test_overview_of_a_record_with_metrics_and_flags_but_no_session(con):
    """No session yet, steps and nights synced, flags raised: the overview says
    nothing was flagged because the window is anchored on MAX(session.day)."""
    flags._insert(con, DAY, "short_sleep", "recovery", "sleep_minutes", "4 of the last 7 nights under 6.5 hours",
                  value=4)
    con.commit()
    recent = Tools(_db_path(con)).get_overview()["recent_flags"]
    assert recent["statements"], recent


# 4. importers/app.py ----------------------------------------------------------------

def test_a_garmin_value_the_phone_stops_sending_is_kept_from_the_direct_import(con, profile, tmp_path):
    """Both the direct Garmin daily import and the phone hold steps for days 5-9
    under source "garmin". The app's INSERT OR REPLACE takes the rows over and
    records them in app_metric_row. On the next build the phone's export no longer
    holds days 8-9 (its window moved): garmin_daily re-inserts them, then the app
    import deletes every row app_metric_row names, including those two direct rows,
    and does not put them back. Steps the direct import holds are lost."""
    days = [(DAY + timedelta(days=i)).isoformat() for i in range(10)]
    daily = tmp_path / "garmin_daily.json"
    daily.write_text(json.dumps({"days": [{"date": d, "steps": 8000 + i} for i, d in enumerate(days)]}))
    first = _export(tmp_path / "a1.json", metrics=[
        {"day": d, "metric": "steps", "value": 8100, "source": "garmin"} for d in days[5:]])
    later = _export(tmp_path / "a2.json", metrics=[
        {"day": d, "metric": "steps", "value": 8100, "source": "garmin"} for d in days[5:8]])
    garmin_daily.import_files(con, [daily])
    app.import_export(con, first, profile)
    garmin_daily.import_files(con, [daily])
    app.import_export(con, later, profile)
    kept = {r[0] for r in con.execute("SELECT day FROM daily_metric WHERE metric = 'steps'")}
    assert kept == set(days), f"steps lost on {sorted(set(days) - kept)}"


def test_the_legacy_source_table_does_not_delete_this_builds_direct_import(con, profile, tmp_path):
    """A database from the previous version holds "garmin" in app_metric_source
    (the phone files Garmin values under that name). The first build after the
    upgrade runs garmin_daily, then the app import, whose legacy clean-up deletes
    every daily_metric row of source "garmin": all of what the direct import just
    wrote, which app_metric_row was added to protect."""
    con.execute("INSERT INTO app_metric_source(source) VALUES ('garmin')")
    days = [(DAY + timedelta(days=i)).isoformat() for i in range(5)]
    daily = tmp_path / "garmin_daily.json"
    daily.write_text(json.dumps({"days": [{"date": d, "steps": 8000, "heart_rate": {"resting": 52}}
                                          for d in days]}))
    garmin_daily.import_files(con, [daily])
    app.import_export(con, _export(tmp_path / "app.json"), profile)
    left = con.execute("SELECT COUNT(*) FROM daily_metric WHERE source = 'garmin'").fetchone()[0]
    assert left == 10


def test_a_second_hevy_session_of_the_same_title_on_one_day_is_not_lost(con, profile, tmp_path):
    """The service's Hevy CSV holds the morning "Rehab" of 3 March. The phone read
    a newer CSV and holds the morning and the evening "Rehab". Hevy copies are
    matched by (day, title) only, so both are skipped and the evening session is
    in neither source: its sets are gone."""
    csv_path = tmp_path / "hevy.csv"
    csv_path.write_text(HEVY_HEADER + '"Rehab","3 Mar 2026, 07:00","3 Mar 2026, 07:40","","Squat (Barbell)",,"",0,'
                        '"normal",135,5,,,\n')
    hevy.import_csv(con, csv_path, profile)
    morning, evening = "hevy:1a2b3c", "hevy:4d5e6f"
    phone = _export(tmp_path / "app.json",
                    workouts=[_workout(morning, "2026-03-03", "Rehab", 7), _workout(evening, "2026-03-03", "Rehab", 19)],
                    sets=[_set("m1", morning, "2026-03-03", 5, 61.2), _set("e1", evening, "2026-03-03", 8, 40)])
    counts = app.import_export(con, phone, profile)
    sessions = con.execute("SELECT COUNT(*) FROM session WHERE day = '2026-03-03'").fetchone()[0]
    assert (counts["skipped_sessions"], sessions) == (1, 2)


def test_an_untitled_hevy_workout_is_not_counted_twice(con, profile, tmp_path):
    """Hevy allows an empty workout title. The service stores it as "", the phone
    (`HevyImport.parse`) as "Workout". The (day, title) match then fails and the
    phone's copy of the same session is imported beside the CSV's: twice the load."""
    csv_path = tmp_path / "hevy.csv"
    csv_path.write_text(HEVY_HEADER + '"","3 Mar 2026, 07:00","3 Mar 2026, 07:40","","Squat (Barbell)",,"",0,'
                        '"normal",135,5,,,\n')
    hevy.import_csv(con, csv_path, profile)
    copy = "hevy:9a8b7c"
    phone = _export(tmp_path / "app.json", workouts=[_workout(copy, "2026-03-03", "Workout", 7)],
                    sets=[_set("c1", copy, "2026-03-03", 5, 61.2)])
    app.import_export(con, phone, profile)
    sessions = con.execute("SELECT id FROM session WHERE day = '2026-03-03'").fetchall()
    assert len(sessions) == 1, [r[0] for r in sessions]


def test_phone_step_readings_of_zero_do_not_stop_the_build(con, profile, tmp_path):
    """The app import accepts any step value from -1e9 to 1e9, so a phone that
    wrote 0 for days it was not carried stores zeros (garmin_daily drops them).
    The ledger ignores them, but `_step_flags` reads every value: with four weeks
    of zeros before a week of walking, the baseline is 0 and `recent / base`
    raises ZeroDivisionError, which stops flags.compute and the whole build."""
    metrics = [{"day": (DAY + timedelta(days=i)).isoformat(), "metric": "steps", "value": 0, "source": "iphone"}
               for i in range(28)]
    metrics += [{"day": (DAY + timedelta(days=28 + i)).isoformat(), "metric": "steps", "value": 8000,
                 "source": "iphone"} for i in range(7)]
    app.import_export(con, _export(tmp_path / "app.json", metrics=metrics), profile)
    ledger.compute(con)
    flags.compute(con)          # ZeroDivisionError: float division by zero
