"""Import the Rehabit app's export file (the JSON it writes for backup and sync).

The app stores one record per set with a movement pattern, which is this
service's exercise id, so nothing has to be guessed here: side, kind and what
the load means are as the person logged them. Workouts the app itself brought
in from another log carry that log's prefix in their id ("hevy:", "garmin:").
One of those is left out when the database already holds the same session from
that log's own import, so nothing is counted twice; one the direct import does
not hold is kept, so nothing is lost either.
"""

from __future__ import annotations

import base64
import binascii
import datetime as dt
import json
import math
import sqlite3
from pathlib import Path

from .. import db, library
from ..profile import LB_TO_KG, Profile

SOURCE = "rehabit_app"
SUPPORTED_SCHEMA = 1


def _local(text: str | None) -> str | None:
    """'2026-11-16T21:58:00.000Z' as '2026-11-16 21:58'. Kept in UTC: the day the
    session belongs to is stored separately by the app and is used for all sums."""
    return text[:16].replace("T", " ") if text else None


def _instant(text: str) -> dt.datetime:
    return dt.datetime.fromisoformat(text.replace("Z", "+00:00"))


def _minutes(start: str | None, end: str | None) -> float | None:
    if not start or not end:
        return None
    try:
        a, b = _instant(start), _instant(end)
    except ValueError:
        return None
    return max(0.0, (b - a).total_seconds() / 60)


def _load_kg(s: dict, bodyweight_kg: float | None) -> float | None:
    value, unit = _number(s.get("loadValue"), 0, 10_000), s.get("loadUnit") or "lb"
    kg = None if value is None else value * (LB_TO_KG if unit == "lb" else 1.0)
    pattern = s.get("pattern")
    share = library.EXERCISES[pattern][1] if pattern in library.EXERCISES else 0.0
    convention = s.get("convention")
    if convention in ("bodyweight", "bodyweight_plus", "bodyweight_minus") and bodyweight_kg is None:
        # No body weight on the phone: the load is unknown, as the phone has it.
        # A guessed weight would make a +20 kg dip read as a jump from +10.
        return None
    if convention == "bodyweight":
        return bodyweight_kg * share if share > 0 else None
    if convention == "bodyweight_plus":
        return bodyweight_kg * share + (kg or 0.0)
    if convention == "bodyweight_minus":
        # The number is the help an assisted machine gives; what is left is lifted.
        return max(0.0, bodyweight_kg * share - (kg or 0.0)) if share > 0 else None
    return kg


def _bodyweight_by_day(raw: dict) -> list[tuple[str, float]]:
    """Body weight readings in the export, one a day, oldest first: the value
    typed in if there is one, else the mean of what devices reported."""
    typed: dict[str, float] = {}
    measured: dict[str, list[float]] = {}
    for m in raw.get("dailyMetrics", []):
        # A weight is a weight between a small child's and half a tonne, as on the phone.
        if m.get("metric") != "body_mass_kg" or _number(m.get("value"), 1e-9, 499.999) is None:
            continue
        if m.get("source") == "manual":
            typed[m["day"]] = float(m["value"])
        else:
            measured.setdefault(m["day"], []).append(float(m["value"]))
    by_day = {day: sum(v) / len(v) for day, v in measured.items()}
    by_day.update(typed)
    return sorted(by_day.items())


def _number(value, low: float, high: float) -> float | None:
    """A number inside its range, else nothing: a typed-in value from a file is not trusted."""
    if isinstance(value, bool) or not isinstance(value, (int, float)) or value != value:
        return None
    return float(value) if low <= value <= high else None


def _bodyweight_on(series: list[tuple[str, float]], day: str, fallback: float | None) -> float | None:
    """The latest reading on or before the day; before the first, the first;
    with none, the weight in the phone's profile, which may be unknown. The
    phone applies the same rule."""
    if not series:
        return fallback
    found = series[0][1]
    for d, kg in series:
        if d > day:
            break
        found = kg
    return found


def import_id(source: str, source_id: str) -> str:
    """The id the phone gives a workout it brought in from another log
    (`AppModel.importID`): the log's name and the FNV-1a hash of the log's own id."""
    value = 0xcbf29ce484222325
    for byte in source_id.encode():
        value = ((value ^ byte) * 0x100000001b3) & 0xFFFFFFFFFFFFFFFF
    return f"{source}:{value:x}"


def _hevy_key(day: str | None, title: str | None) -> tuple[str | None, str]:
    """A Hevy session as both sides can name it: its day and title. An empty
    title is "Workout" on the phone and "" in the CSV; they are the same."""
    return day, (title or "").strip().lower() or "workout"


def _held_elsewhere(con: sqlite3.Connection, workouts: list[dict]) -> set[str]:
    """The phone's workouts the database already holds from a log's own import.
    Garmin's are known by the id the phone would give them. Hevy's by day and
    title (the two sides build a Hevy id from different text), and only as many
    as the CSV holds: of two sessions of one title on one day, where the CSV has
    one, the phone's earlier one is taken to be it and the later one is kept."""
    garmin = {import_id("garmin", r[0]) for r in con.execute(
        "SELECT source_id FROM session WHERE source = 'garmin_bridge'")}
    held = {w["id"] for w in workouts if w["id"] in garmin}
    hevy: dict[tuple, int] = {}
    for r in con.execute("SELECT day, title FROM session WHERE source = 'hevy_csv'"):
        hevy[_hevy_key(r[0], r[1])] = hevy.get(_hevy_key(r[0], r[1]), 0) + 1
    copies = sorted((w for w in workouts if w["id"].startswith("hevy:")), key=lambda w: (str(w.get("start")), w["id"]))
    for w in copies:
        key = _hevy_key(w.get("startDay"), w.get("title"))
        if hevy.get(key, 0) > 0:
            hevy[key] -= 1
            held.add(w["id"])
    return held


def _heart_rates(raw: dict, merged: dict[str, str], here: set[str]) -> dict[str, list[tuple[str, bytes]]]:
    """Each session's heart rate, one byte a second with 0 for none, under the
    workout it was merged into if it was. Of a recording that ran through more
    than one logged workout, each gets the part from a minute before it to a
    minute after. One that cannot be read is left out."""
    workouts = {w["id"]: w for w in raw.get("workouts", [])}
    out: dict[str, list[tuple[str, bytes]]] = {}
    for trace in raw.get("heartTraces", []):
        started, text, owner = trace.get("start"), trace.get("bpm"), trace.get("workoutID")
        if not isinstance(started, str) or not isinstance(text, str) or not isinstance(owner, str):
            continue
        try:
            values = base64.b64decode(text, validate=True)
        except (binascii.Error, ValueError):
            continue
        also = [i for i in workouts.get(owner, {}).get("mergedAlso") or [] if i in here and i in workouts]
        if values and owner in merged and also:
            try:
                begun = _instant(started)
            except ValueError:
                continue
            for i in [merged[owner], *also]:
                w = workouts[i]
                first = max(0, math.floor((_instant(w["start"]) - begun).total_seconds()) - 60)
                last = math.ceil((_instant(w.get("end") or w["start"]) - begun).total_seconds()) + 60
                if values[first:max(first, last)]:
                    at = (begun + dt.timedelta(seconds=first)).strftime("%Y-%m-%d %H:%M:%S")
                    out.setdefault(i, []).append((at, values[first:last]))
        elif values:
            out.setdefault(merged.get(owner, owner), []).append((started[:19].replace("T", " "), values))
    return out


# Daily values that are a measurement only above zero: a count of nothing is a
# phone left at home or a watch not worn.
_POSITIVE = {"steps": 200_000, "step_hr_weight": 100, "resting_hr": 260, "hrv_ms": 1000, "hrv_sdnn_ms": 1000,
             "sleep_minutes": 1440, "body_mass_kg": 499.999}


def import_export(con: sqlite3.Connection, path: str | Path, profile: Profile) -> dict:
    raw = json.loads(Path(path).read_text())
    if raw.get("schemaVersion", 1) > SUPPORTED_SCHEMA:
        raise ValueError("this export was written by a newer version of the app")
    for table in ("set_entry", "session", "pain_check", "pain_expected", "heart_rate"):
        con.execute(f"DELETE FROM {table} WHERE source = ?", (SOURCE,))
    # The phone's own daily values are taken out and read again. They are the
    # rows with no unit: a log's own import (Garmin's daily file) writes one,
    # and its rows are that import's, though the phone files the same watch's
    # values under the same source name.
    con.execute("DELETE FROM daily_metric WHERE unit IS NULL"
                " AND source IN (SELECT DISTINCT source FROM app_metric_source)")
    con.execute("DELETE FROM app_metric_source")
    con.execute("DELETE FROM daily_metric WHERE unit IS NULL"
                " AND EXISTS (SELECT 1 FROM app_metric_row r WHERE r.day = daily_metric.day"
                " AND r.metric = daily_metric.metric AND r.source = daily_metric.source)")
    con.execute("DELETE FROM app_metric_row")
    con.execute("DELETE FROM injury WHERE id LIKE 'app:%'")
    held = _held_elsewhere(con, [w for w in raw.get("workouts", []) if isinstance(w.get("id"), str)])

    # The phone's own body weight, or none. The service profile's weight is for
    # logs that carry none of their own; the phone's record says what it knows.
    bodyweight_kg = _number((raw.get("profile") or {}).get("bodyweightKg"), 20, 500)
    weights = _bodyweight_by_day(raw)
    counts = {"sessions": 0, "sets": 0, "unmapped": 0, "skipped_sessions": 0, "in_progress": 0,
              "injuries": 0, "pain_checks": 0, "daily_metrics": 0}
    kept: set[str] = set()
    # A watch session merged into a workout logged on the phone is counted there.
    # Where that workout is not in the export, it stands by itself, as on the phone.
    here = {w["id"] for w in raw.get("workouts", []) if not w.get("mergedInto") and w["id"] not in held}
    merged = {w["id"]: w["mergedInto"] for w in raw.get("workouts", []) if w.get("mergedInto") in here}
    parts: dict[str, list[str]] = {}
    for part, whole in merged.items():
        parts.setdefault(whole, []).append(part)
    counts["merged_sessions"] = len(merged)
    heart = _heart_rates(raw, merged, here)
    for w in raw.get("workouts", []):
        if w["id"] in merged:
            continue
        if w["id"] in held:
            counts["skipped_sessions"] += 1
            continue
        if not w.get("end"):          # still being logged on the phone
            counts["in_progress"] += 1
            continue
        kept.add(w["id"])
        # A recorded activity (a ride, a row, a run) from a watch: the ledger
        # counts it by type, minutes and heart rate (ledger.activity_doses).
        activity = w.get("activity") if isinstance(w.get("activity"), dict) else {}
        activity_type = activity.get("type") if isinstance(activity.get("type"), str) else None
        # The person's own answer to what a recording was: an activity pattern, or
        # "none" for a recording that is no load. It wins over the type and name.
        counts_as = activity.get("countsAs") if isinstance(activity.get("countsAs"), str) else None
        counts_as = counts_as if counts_as in library.ACTIVITIES else ("none" if counts_as else None)
        cardio = (bool(activity_type) and activity_type != "strength_training") or counts_as in library.ACTIVITIES
        distance = _number(activity.get("distanceMeters"), 0, 1_000_000)
        traces = heart.get(w["id"], [])
        beats = [bpm for _, values in traces for bpm in values if 20 <= bpm <= 255]
        con.execute(
            "INSERT INTO session(id, start, end, day, kind, title, minutes, notes, source,"
            " source_id, imported_at, effort, activity_type, distance_km, avg_hr, max_hr, counts_as, steps, merged_from)"
            " VALUES (?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?)",
            ("app:" + w["id"], _local(w["start"]), _local(w.get("end")), w["startDay"],
             "cardio" if cardio else "gym",
             w.get("title"), _minutes(w["start"], w.get("end")), w.get("notes") or None,
             SOURCE, w["id"], db.now(), _number(w.get("effort"), 0, 10),
             activity_type if cardio else None, distance / 1000 if distance is not None else None,
             _number(activity.get("averageHeartRate"), 20, 260) or (round(sum(beats) / len(beats)) if beats else None),
             _number(activity.get("maxHeartRate"), 20, 260) or max(beats, default=None), counts_as,
             _number(activity.get("steps"), 0, 200_000), ",".join(sorted(parts.get(w["id"], []))) or None))
        for started, values in traces:
            con.executemany("INSERT OR REPLACE INTO heart_rate(session_id, started, second, bpm, source) VALUES (?,?,?,?,?)",
                            (("app:" + w["id"], started, i, bpm, SOURCE) for i, bpm in enumerate(values) if 20 <= bpm <= 255))
        counts["sessions"] += 1
        expected = w.get("expectedPain") if isinstance(w.get("expectedPain"), dict) else {}
        for injury, pain in expected.items():
            if _number(pain, 0, 10) is not None:
                con.execute("INSERT INTO pain_expected(session_id, injury_id, pain, source) VALUES (?,?,?,?)",
                            ("app:" + w["id"], "app:" + injury, _number(pain, 0, 10), SOURCE))

    for s in raw.get("sets", []):
        if s["workoutID"] not in kept:
            continue
        pattern = s.get("pattern") if s.get("pattern") in library.EXERCISES else None
        if pattern is None:
            counts["unmapped"] += 1
        kg = _load_kg(s, _bodyweight_on(weights, s["workoutDay"], bodyweight_kg))
        # Spread evenly from a watch's per-exercise totals: an average, not a set.
        # Rows made before the phone marked them say so in their notes.
        estimated = s.get("estimated") is True or str(s.get("notes") or "").startswith("From Garmin totals")
        rir = _number(s.get("repsInReserve"), 0, 10)
        load_value = _number(s.get("loadValue"), 0, 10_000)
        con.execute(
            "INSERT INTO set_entry(id, session_id, day, position, exercise_id, source_exercise,"
            " granularity, side, side_inferred, kind, set_count, reps, hold_seconds, load_value, load_unit,"
            " load_convention, load_kg, load_max_kg, set_type, rpe, pain, notes, source, tempo,"
            " peak_hr, avg_hr, duration_seconds, rest_after_seconds, pain_injury_id)"
            " VALUES (?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?)",
            ("app:" + s["id"], "app:" + s["workoutID"], s["workoutDay"], s.get("position", 0),
             pattern, s["exercise"], "estimated" if estimated else "set", s.get("side", "both"), 1 if s.get("sideInferred") else 0,
             s.get("kind", "reps"), 1,
             _number(s.get("reps"), 0, 100_000), _number(s.get("holdSeconds"), 0, 86_400), load_value,
             s.get("loadUnit") if load_value is not None else None, s.get("convention"),
             kg, kg, "warmup" if s.get("isWarmup") else (s.get("tag") or "normal"),
             None if rir is None else 10 - rir, _number(s.get("pain"), 0, 10), s.get("notes") or None, SOURCE,
             s.get("tempo") if isinstance(s.get("tempo"), str) else None,
             _number(s.get("peakHeartRate"), 20, 260), _number(s.get("averageHeartRate"), 20, 260),
             _number(s.get("durationSeconds"), 0, 86_400), _number(s.get("restAfterSeconds"), 0, 86_400),
             "app:" + s["painInjuryID"] if isinstance(s.get("painInjuryID"), str) else None))
        counts["sets"] += 1
        if estimated:
            counts["estimated_sets"] = counts.get("estimated_sets", 0) + 1

    for inj in raw.get("injuries", []):
        con.execute(
            "INSERT OR REPLACE INTO injury(id, label, side, onset, onset_precision, onset_recalled,"
            " mechanism, stage, tissues, activity_types, notes, plan) VALUES (?,?,?,?,?,?,?,?,?,?,?,?)",
            ("app:" + inj["id"], inj["label"], inj["side"], inj["onset"],
             inj.get("onsetPrecision", "day"), 1, inj.get("mechanism") or None,
             "resolved" if inj.get("resolvedOn") else None, json.dumps(inj.get("tissues", [])),
             "[]", inj.get("notes") or None,
             json.dumps(inj["plan"]) if isinstance(inj.get("plan"), dict) else None))
        counts["injuries"] += 1

    for c in raw.get("painChecks", []):
        con.execute(
            "INSERT OR REPLACE INTO pain_check(id, injury_id, session_id, moment, due_at, day,"
            " answered_at, pain, pain_type, notes, source, tissue, side) VALUES (?,?,?,?,?,?,?,?,?,?,?,?,?)",
            ("app:" + c["id"], "app:" + c["injuryID"],
             "app:" + c["workoutID"] if c.get("workoutID") else None, c["moment"],
             _local(c["dueAt"]), c["dueDay"], _local(c.get("answeredAt")), _number(c.get("pain"), 0, 10),
             c.get("painType"), c.get("notes") or None, SOURCE,
             c.get("tissue") if isinstance(c.get("tissue"), str) else None,
             c.get("side") if c.get("side") in ("left", "right", "both") else None))
        counts["pain_checks"] += 1

    for m in raw.get("dailyMetrics", []):
        # A value that is not a number is not stored: text in this column would
        # pass SQLite's `value > 0` and stop the whole build in the ledger.
        value = _number(m.get("value"), -1e9, 1e9)
        if value is None or not all(isinstance(m.get(k), str) and m.get(k) for k in ("day", "metric", "source")):
            counts["unreadable_metrics"] = counts.get("unreadable_metrics", 0) + 1
            continue
        most = _POSITIVE.get(m["metric"])
        if most is not None and not 0 < value <= most:
            counts["unreadable_metrics"] = counts.get("unreadable_metrics", 0) + 1
            continue
        # Values the phone read from a watch keep the watch's own source name,
        # so the same night from two routes is one row, not two. Where a log's
        # own import already holds that row it stays that import's: taken over,
        # it would be removed at the next build if the phone no longer sent the
        # day. A step count only grows through a day, so the larger is kept.
        theirs = con.execute("SELECT value FROM daily_metric WHERE day = ? AND metric = ? AND source = ?"
                             " AND unit IS NOT NULL", (m["day"], m["metric"], m["source"])).fetchone()
        if theirs is not None:
            if m["metric"] == "steps" and value > theirs[0]:
                con.execute("UPDATE daily_metric SET value = ? WHERE day = ? AND metric = ? AND source = ?",
                            (value, m["day"], m["metric"], m["source"]))
        else:
            con.execute("INSERT OR REPLACE INTO daily_metric(day, metric, value, unit, source)"
                        " VALUES (?,?,?,?,?)", (m["day"], m["metric"], value, None, m["source"]))
            con.execute("INSERT OR IGNORE INTO app_metric_row(day, metric, source) VALUES (?,?,?)",
                        (m["day"], m["metric"], m["source"]))
        counts["daily_metrics"] += 1
    con.commit()
    return counts
