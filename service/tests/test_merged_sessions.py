"""A watch's strength session merged into a workout logged on the phone: counted
once, with its heart rate under the logged workout. Made-up data."""

import base64
import json

from rehabit import db
from rehabit.importers import app as app_export
from tests.test_set_level import _export, _set, _workout


def _raw(tmp_path, change=lambda raw: None):
    day = "2025-03-05"
    path = _export(tmp_path / "x.json", [_workout("w1", day, "Push"), _workout("garmin:a", day, "Strength")],
                   [_set("s1", "w1", day), _set("s2", "garmin:a", day)])
    raw = json.loads(path.read_text())
    raw["workouts"][1]["mergedInto"] = "w1"
    raw["heartTraces"] = [{"id": "garmin:a:heart", "workoutID": "garmin:a", "workoutDay": day, "sets": [],
                           "start": "2025-03-05T22:00:05.000Z", "bpm": base64.b64encode(bytes([100, 0, 110, 120])).decode()}]
    change(raw)
    path.write_text(json.dumps(raw))
    return path


def test_a_merged_session_counts_once_and_its_heart_rate_is_the_workouts(con, profile, tmp_path):
    for _ in range(2):                                                     # reading it again changes nothing
        counts = app_export.import_export(con, _raw(tmp_path), profile)
    assert counts["sessions"] == 1 and counts["merged_sessions"] == 1 and counts["sets"] == 1
    session = db.rows(con, "SELECT id, avg_hr, max_hr, merged_from FROM session")
    assert session == [{"id": "app:w1", "avg_hr": 110, "max_hr": 120, "merged_from": "garmin:a"}]
    assert db.rows(con, "SELECT session_id, started, second, bpm FROM heart_rate") == [
        {"session_id": "app:w1", "started": "2025-03-05 22:00:05", "second": s, "bpm": b} for s, b in ((0, 100), (2, 110), (3, 120))]


def test_one_whose_workout_is_gone_stands_by_itself(con, profile, tmp_path):
    app_export.import_export(con, _raw(tmp_path, lambda raw: raw["workouts"].pop(0)), profile)
    assert [r["id"] for r in db.rows(con, "SELECT id FROM session")] == ["app:garmin:a"]
    assert db.rows(con, "SELECT COUNT(*) n FROM heart_rate")[0]["n"] == 3


def test_a_trace_that_cannot_be_read_is_left_out(con, profile, tmp_path):
    def spoil(raw):
        raw["heartTraces"] = [{"workoutID": "garmin:a", "start": "2025-03-05T22:00:05.000Z", "bpm": "not base64!"}, {"bpm": 3}]
    app_export.import_export(con, _raw(tmp_path, spoil), profile)
    assert db.rows(con, "SELECT avg_hr FROM session") == [{"avg_hr": None}]


def test_a_recording_through_two_workouts_gives_each_its_own_part(con, profile, tmp_path):
    def two(raw):
        first, watch = raw["workouts"]
        second = dict(first, id="w2", title="Arms")
        first.update(start="2025-03-05T22:00:00.000Z", end="2025-03-05T22:10:00.000Z")
        second.update(start="2025-03-05T22:20:00.000Z", end="2025-03-05T22:30:00.000Z")
        watch["mergedAlso"] = ["w2", "gone"]
        raw["workouts"].append(second)
        raw["heartTraces"][0].update(start="2025-03-05T22:00:00.000Z",
                                     bpm=base64.b64encode(bytes([100] * 900 + [140] * 900)).decode())
    app_export.import_export(con, _raw(tmp_path, two), profile)
    assert db.rows(con, "SELECT id, avg_hr, merged_from FROM session ORDER BY id") == [
        {"id": "app:w1", "avg_hr": 100, "merged_from": "garmin:a"}, {"id": "app:w2", "avg_hr": 140, "merged_from": None}]
    assert db.rows(con, "SELECT session_id, started, COUNT(*) n FROM heart_rate GROUP BY 1, 2 ORDER BY 1") == [
        {"session_id": "app:w1", "started": "2025-03-05 22:00:00", "n": 660},
        {"session_id": "app:w2", "started": "2025-03-05 22:19:00", "n": 660}]
