"""Replay check: did the flags fire in the run-up to each known injury, and how
often do they fire anyway?

A flag that fires before an injury means little if it fires in most fortnights.
So every count is shown beside its base rate: the share of all windows of the
same length, across the whole record, that contain the same kind of flag for the
same tissues and activities.
"""

from __future__ import annotations

import json
import sqlite3
from datetime import date, timedelta

from .ledger import Settings, _d, record_stretches

SLACK_DAYS = {"day": 0, "week": 7, "month": 15}
MIN_SHARE = 0.25
# `re_entry_period` is left out: it is a state dated by its last day, not an event.
KINDS = ["re_entry", "first_time", "intensity_jump", "density", "density_cluster",
         "layoff_no_step_back", "session_jump", "freeze", "rep_jump", "heavy_pair", "activity_jump",
         "hrv_suppressed", "rhr_elevated", "short_sleep", "load_on_low_recovery",
         "step_spike", "step_day_jump"]
# Which daily metric each of these kinds needs. Their base rates only count
# windows that fall after that metric's record starts (plus its 35-day warm-up).
NEEDS = {"hrv_suppressed": ["hrv_ms"], "rhr_elevated": ["resting_hr"],
         "short_sleep": ["sleep_minutes"], "load_on_low_recovery": ["hrv_ms", "resting_hr"],
         "step_spike": ["steps"], "step_day_jump": ["steps"]}
WARM_UP_DAYS = 35
# These come from recorded activities, the rest (but for NEEDS) from any session.
FROM_ACTIVITIES = {"session_jump", "activity_jump"}
# Walking loads these; a step flag is only relevant to an injury in one of them.
STEP_REGIONS = {"hip", "thigh", "knee", "lower leg"}


def _walks(con: sqlite3.Connection, injury: sqlite3.Row) -> bool:
    """True if the injury is in a tissue that walking loads."""
    tissues = json.loads(injury["tissues"])
    if not tissues:
        return False
    regions = sorted(STEP_REGIONS)
    return con.execute(
        f"SELECT COUNT(*) FROM tissue WHERE id IN ({','.join('?' * len(tissues))})"
        f" AND region IN ({','.join('?' * len(regions))})", (*tissues, *regions)).fetchone()[0] > 0


def _relevant_flags(con: sqlite3.Connection, injury: sqlite3.Row) -> list[dict]:
    tissues = json.loads(injury["tissues"])
    activities = json.loads(injury["activity_types"])
    exercises = set()
    for tissue in tissues:
        for r in con.execute(
            "SELECT exercise_id FROM exercise_tissue WHERE tissue_id = ? AND share >= ?",
            (tissue, MIN_SHARE),
        ):
            exercises.add(r["exercise_id"])
    walks = _walks(con, injury)
    out = []
    for f in con.execute("SELECT * FROM flag WHERE kind NOT IN ('compensation', 're_entry_period') ORDER BY day"):
        if f["scope_type"] == "recovery":
            keep = True        # recovery is whole-body, so it bears on every injury
        elif f["scope_type"] == "steps":
            keep = walks
        elif f["scope_type"] == "tissue":
            keep = f["scope"] in tissues and f["side"] == injury["side"]
        elif f["scope_type"] == "exercise":
            keep = f["exercise_id"] in exercises and f["side"] in (injury["side"], "both")
        else:
            keep = f["scope"] in activities or f["exercise_id"] in exercises
        if keep:
            out.append(dict(f))
    return out


def _coverage(stretches: list[tuple[date, date]], start: date, end: date, settings: Settings) -> str:
    """How much of a window the record can speak for: "full" when the 28 days
    a load is compared with are on record too, "none" when nothing in it is."""
    for first, last in stretches:
        if start <= last and end >= first:
            return "full" if start >= first + timedelta(days=settings.reference_window_days) else "partial"
    return "none"


def replay(con: sqlite3.Connection, lookback_days: int = 14) -> list[dict]:
    span = con.execute("SELECT MIN(day), MAX(day) FROM session").fetchone()
    if not span[0]:
        return []
    data_start, data_end = _d(span[0]), _d(span[1])
    active_days = {_d(r[0]) for r in con.execute("SELECT DISTINCT day FROM session")}
    settings = Settings()
    sessions = record_stretches(active_days, settings.record_gap_days)
    recorded = {kind: sessions for kind in KINDS}
    activities = record_stretches((_d(r[0]) for r in con.execute(
        "SELECT DISTINCT day FROM session WHERE kind != 'gym'")), settings.record_gap_days)
    recorded.update({kind: activities for kind in FROM_ACTIVITIES})
    first = {r["metric"]: _d(r["d"]) for r in con.execute(
        "SELECT metric, MIN(day) AS d FROM daily_metric GROUP BY metric")}
    usable_from = {}
    for kind, metrics in NEEDS.items():
        starts = [first[m] for m in metrics if m in first]
        usable_from[kind] = (min(starts) + timedelta(days=WARM_UP_DAYS)) if starts else None
    results = []
    for injury in con.execute("SELECT * FROM injury ORDER BY onset"):
        onset = _d(injury["onset"])
        length = lookback_days + SLACK_DAYS.get(injury["onset_precision"], 0)
        start = onset - timedelta(days=length)
        flags = _relevant_flags(con, injury)
        walks = _walks(con, injury)
        by_day: dict[date, set[str]] = {}
        for f in flags:
            by_day.setdefault(_d(f["day"]), set()).add(f["kind"])

        # Comparison windows: every week of the record in which training happened.
        # Idle stretches are left out, or they would make every flag look rare.
        windows = []
        w_end = data_start + timedelta(days=35 + length)
        while w_end <= data_end:
            days = [w_end - timedelta(days=i) for i in range(length + 1)]
            if any(d in active_days for d in days):
                kinds = set()
                for d in days:
                    kinds |= by_day.get(d, set())
                windows.append((days[-1], kinds))
            w_end += timedelta(days=7)

        in_window = [f for f in flags if start <= _d(f["day"]) <= onset]
        kinds = {}
        for kind in KINDS:
            hits = [f for f in in_window if f["kind"] == kind]
            if kind in NEEDS:
                since = usable_from[kind]
                if since is None or (kind.startswith("step") and not walks):
                    continue
                pool = [k for w_start, k in windows if w_start >= since]
                measured = start >= since
            else:
                # A window the record cannot speak for is no quiet window.
                pool = [k for w_start, k in windows
                        if _coverage(recorded[kind], w_start, w_start + timedelta(days=length), settings) == "full"]
                measured = _coverage(recorded[kind], start, onset, settings) == "full"
            base = (sum(1 for k in pool if kind in k) / len(pool)) if pool else None
            # Nothing found where nothing was recorded is unknown, not zero.
            unknown = not hits and kind not in NEEDS and _coverage(recorded[kind], start, onset, settings) == "none"
            kinds[kind] = {"count": None if unknown else len(hits), "base_rate": base, "windows": len(pool),
                           "measured": measured}
        coverage = _coverage(sessions, start, onset, settings)
        windows = [(d, k) for d, k in windows if _coverage(sessions, d, d + timedelta(days=length), settings) == "full"]
        any_base = (sum(1 for _, k in windows if k) / len(windows)) if windows else None
        results.append({
            "comparison_windows": len(windows),
            "injury": injury["label"], "side": injury["side"], "onset": injury["onset"],
            "onset_precision": injury["onset_precision"],
            "window": [start.isoformat(), onset.isoformat()],
            "covered": coverage == "full", "coverage": coverage,
            "kinds": kinds, "any_flag_base_rate": any_base,
            "flags": [{"day": f["day"], "kind": f["kind"], "detail": f["detail"]} for f in in_window],
        })
    return results


def format_report(results: list[dict]) -> str:
    lines = []
    for r in results:
        lines.append(f"\n{r['injury']} ({r['side']}), onset {r['onset']} (to the {r['onset_precision']})")
        lines.append(f"  window {r['window'][0]} to {r['window'][1]}, compared with {r['comparison_windows']} training windows"
                     + {"full": "", "partial": "  [only part of it, or of the 28 days before it, is on record]",
                        "none": "  [no session on record in it]"}[r["coverage"]])
        fired = [(k, v) for k, v in r["kinds"].items() if v["count"]]
        if not fired:
            lines.append("  no relevant flag fired in the window")
        if r["any_flag_base_rate"] is not None:
            lines.append(f"  any relevant flag: base rate {r['any_flag_base_rate']:.0%} of windows")
        for kind, v in fired:
            base = "n/a" if v["base_rate"] is None else f"{v['base_rate']:.0%}"
            of = "windows" if v["windows"] == r["comparison_windows"] else f"{v['windows']} windows"
            lines.append(f"  {kind:<20} fired {v['count']:>2} times   base rate {base} of {of}")
        unmeasured = [k for k, v in r["kinds"].items() if not v["measured"]]
        if unmeasured:
            lines.append("  not measured yet in this window: " + ", ".join(unmeasured))
        quiet = [k for k, v in r["kinds"].items() if not v["count"] and v["measured"]]
        if fired and quiet:
            lines.append("  did not fire: " + ", ".join(quiet))
        for f in r["flags"][:12]:
            lines.append(f"    {f['day']}  {f['kind']}: {f['detail']}")
        if len(r["flags"]) > 12:
            lines.append(f"    ... and {len(r['flags']) - 12} more")
    return "\n".join(lines)
