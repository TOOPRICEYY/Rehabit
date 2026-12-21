"""Named load, recovery and step flags. Each is a plain rule with a visible reason.

The flags describe a change in load ("35 lb, 1.17 times the heaviest of the last
28 days"). They are not injury probabilities. Thresholds are starting values held
in Thresholds so the history replay can test them.

There is no rule on this week's load against the weeks before it (the acute to
chronic ratio). Tested on a real year of training, that ratio was above 1.5 for
some muscle group on 87 percent of days, and for a single group on 39 to 50
percent, so it told an ordinary day from a bad one no better than chance. What is
kept is the step an exercise takes: a first time in 28 days (`first_time`) and a
load above the 28-day heaviest (`intensity_jump`). Those are for choosing the next
load. They are common, so they are no warning that a bad day is coming, and
`digest.new_ground` gives how common beside them.
"""

from __future__ import annotations

import json
import sqlite3
from collections import defaultdict
from dataclasses import dataclass
from datetime import date, timedelta

from . import library
from .ledger import Settings, _d, _median, activity_doses, daily_steps, record_stretches, reference_key, set_doses


@dataclass(frozen=True)
class Thresholds:
    # Percentile rules. A value is unusual when it is beyond this share of the same
    # person's own values over the trailing year, not when it crosses a fixed line.
    # A fixed line (HRV under 0.92 of baseline) fired in most ordinary fortnights
    # of a real record.
    unusual_percentile: float = 0.95   # top (or bottom) 5 percent of own history
    history_days: int = 365            # how far back "own history" reaches
    history_min: int = 30              # values needed before a rule may fire
    history_lag_days: int = 14         # the last fortnight is left out, so a bad stretch
                                       # is not judged against its own first days
    re_entry_days: int = 21            # unloaded this long, then loaded
    re_entry_period_days: int = 42     # how long after a re-entry the load still counts as new
    intensity_jump: float = 1.10       # load against the 28-day heaviest, or the heaviest since a strain
    injury_share: float = 0.25         # an exercise loads an injury when it gives its tissue this share
    density_min_dose: float = 5.0      # effective reps that count as "loaded"
    cluster_days: int = 5              # loaded days ...
    cluster_window: int = 9            # ... within this many days
    freeze_sessions: int = 6           # sessions at one unchanged load ...
    freeze_span_days: int = 28         # ... spanning at least this long
    rep_jump: float = 1.2              # top-set reps against the 28-day best top set at no more load
    same_load: float = 0.025           # loads this close are one load: plate steps and a day's body weight
    layoff_days: int = 7               # gap after which the load should step back
    compensation_ratio: float = 1.3    # other side's chronic load against onset
    compensation_asymmetry: float = 1.25   # ... and against the injured side's own, on that day
    compensation_gap_days: int = 14    # one flag per stretch: quiet this long before another
    session_jump: float = 1.5          # one session's minutes against the 28-day longest
    # Recovery and steps: the last 7 days against the 28 days before them.
    baseline_min_days: int = 14        # values needed in those 28 days
    recent_min_days: int = 4           # values needed in the last 7
    hrv_suppressed: float = 0.95       # floor: HRV must also be this far under the baseline
    rhr_elevated_bpm: float = 1.0      # floor: resting heart rate at least this far above it
    short_sleep_minutes: float = 390   # a short night (6.5 hours) ...
    short_sleep_nights: int = 3        # ... this many times in 7
    step_spike: float = 1.2            # floor: 7-day mean steps against the baseline
    step_day_jump: float = 1.5         # one day's steps against the 28-day highest
    heavy_day_percentile: float = 0.90 # a tissue's heavy day: in the top 10 percent of its own days
    heavy_pair_days: int = 2           # two heavy days this close together
    activity_jump: float = 1.5         # one activity's load against its 28-day typical session
    material_share: float = 1.0        # a session counts on a tissue that walks daily when it adds
                                       # at least this share of the tissue's usual whole day
    return_share: float = 0.5          # ... and a return to training after three weeks with none
                                       # is said from this share: the gap already makes it rare


def _insert(con, day, kind, scope_type, scope, detail, side=None, value=None,
            threshold=None, exercise_id=None):
    con.execute(
        "INSERT INTO flag(day, kind, scope_type, scope, exercise_id, side, value, threshold, detail)"
        " VALUES (?,?,?,?,?,?,?,?,?)",
        (day.isoformat(), kind, scope_type, scope, exercise_id, side,
         None if value is None else round(value, 2), threshold, detail),
    )


def _days(n: int) -> str:
    return f"{n} day{'' if n == 1 else 's'}"


def _gap(days: int) -> str:
    """A gap in days, or in years once it is years: "2671 days" is a number nobody reads."""
    return f"about {round(days / 365.25)} years" if days >= 730 else f"{days} days"


class _Own:
    """A person's own trailing history of one quantity, for percentile rules."""

    def __init__(self, t: Thresholds, high: bool = True):
        self.t, self.high, self.values = t, high, []      # values: (day, value), in day order

    def cutoff(self, d: date) -> float | None:
        """The value that only the most extreme 5 percent of earlier days went beyond."""
        past = sorted(v for day, v in self.values
                      if self.t.history_lag_days <= (d - day).days <= self.t.history_days)
        if len(past) < self.t.history_min:
            return None
        share = self.t.unusual_percentile if self.high else 1 - self.t.unusual_percentile
        return past[min(len(past) - 1, int(share * len(past)))]

    def unusual(self, d: date, value: float) -> float | None:
        """The cutoff if value is beyond it, else None. Then value joins the history."""
        cut = self.cutoff(d)
        self.values.append((d, value))
        if cut is None:
            return None
        return cut if (value > cut if self.high else value < cut) else None


def _heavy_pairs(con, t: Thresholds, tissue: str, side: str, by_day: dict[date, float]) -> None:
    """Two of a tissue's own heavy days (its top 10 percent, walking included)
    within 48 hours of each other. Each day is judged against the loaded days of
    the trailing year before it, the last fortnight left out, as the other
    percentile rules are. `by_day` holds only days with a load that was observed:
    a day with none is, before a step record starts, a day nothing was counted
    and not a day of rest, and a day whose only load is steps the ledger filled
    in at the median is an estimate. Counting either made an ordinary walking
    day read as heavy."""
    heavy: dict[date, float] = {}
    history: list[tuple[date, float]] = []
    for d in sorted(by_day):
        past = sorted(v for x, v in history if t.history_lag_days <= (d - x).days <= t.history_days)
        history.append((d, by_day[d]))
        if len(past) < t.history_min:
            continue
        cut = past[min(len(past) - 1, int(t.heavy_day_percentile * len(past)))]
        if by_day[d] > cut:
            heavy[d] = cut
            before = [x for x in heavy if 0 < (d - x).days <= t.heavy_pair_days]
            if before:
                x = max(before)
                _insert(con, d, "heavy_pair", "tissue", tissue, side=side, value=round(by_day[d], 1),
                        threshold=round(cut, 1),
                        detail=f"{tissue} ({side}) heavy day of {by_day[d]:.0f} effective reps"
                               f" {(d - x).days} day{'s' if (d - x).days > 1 else ''} after another of"
                               f" {by_day[x]:.0f}; its own heavy day starts at {cut:.0f}")


def _usual_day(con) -> dict[tuple[str, str, date], tuple[float, float]]:
    """Each tissue and side's usual whole day (the 28-day weighted mean of its
    daily load) and the walking part of it, as they stood at the end of each day."""
    return {(r["tissue_id"], r["side"], _d(r["day"])): (r["chronic"], r["walking_chronic"])
            for r in con.execute("SELECT day, tissue_id, side, chronic, walking_chronic FROM tissue_load_day")}


def _walks(usual: tuple[float, float] | None, t: Thresholds) -> bool:
    """Whether walking is a real part of this tissue's usual day: at least the
    least that counts as loaded. One step count from last spring leaves a trace
    above zero for a year, and that is not a tissue that walks."""
    return (usual or (0.0, 0.0))[1] >= t.density_min_dose


def _material(dose: float, usual: tuple[float, float] | None, t: Thresholds, share: float | None = None) -> bool:
    """A dose worth a statement about a session: at least the least that counts
    as loaded, and, on a tissue that walking loads every day, at least a share
    of its usual whole day on top of that day (`material_share` unless another
    is given). Six effective reps from a short run on a calf that walks forty a
    day is not a return and not a jump. A tissue that does not walk is judged
    by the floor alone."""
    share = t.material_share if share is None else share
    return dose >= max(t.density_min_dose, (usual or (0.0, 0.0))[0] * share if _walks(usual, t) else 0.0)


def _n(reps: float) -> str:
    """Effective reps as said in a detail: small numbers keep a decimal, so that
    two of them still show the ratio they are quoted with."""
    return f"{reps:.0f}" if reps >= 10 else f"{reps:.1f}"


def _activity_jump_flags(con, t: Thresholds, settings: Settings) -> None:
    """One activity's load against the typical (median) session of the same kind
    in the 28 days before, flagged on the tissues it loads most, both sides, when
    the session is material for that tissue (`_material`). Sessions are compared
    only with sessions counted the same way: from steps or from minutes, and by
    length alone unless every one of them has a heart rate. A watch left at home
    must not read as a jump or hide one."""
    by_pattern: dict[str, list[dict]] = defaultdict(list)
    for rec in activity_doses(con, settings):
        by_pattern[rec["row"]["exercise_id"]].append(rec)
    usual = _usual_day(con)
    for pattern, sessions in by_pattern.items():
        links = library.EXERCISES[pattern][2]
        primes = [(tissue, share) for tissue, (share, role) in links.items() if role == "prime"]
        if not primes and links:
            # An activity with no prime mover (yoga): the tissues it loads most.
            most = max(share for share, _ in links.values())
            primes = [(tissue, share) for tissue, (share, _) in links.items() if share == most]
        name = library.EXERCISES[pattern][0].split(" (")[0]
        for i, rec in enumerate(sessions):
            d = rec["day"]
            alike = [x for x in sessions[:i] if 0 < (d - x["day"]).days <= 28 and x["basis"] == rec["basis"]]
            if not alike:
                continue
            rated = rec["rated"] and all(x["rated"] for x in alike)
            value = "effective_reps" if rated else "plain_reps"
            reps, typical = rec[value], _median([x[value] for x in alike])
            if reps <= 0 or typical <= 0 or reps / typical < t.activity_jump:
                continue
            against = (f"the typical one of the {len(alike)} in the 28 days before" if len(alike) > 1
                       else "the one other in the 28 days before")
            for tissue, share in primes:
                for side in ("left", "right"):
                    if not _material(rec["effective_reps"] * share, usual.get((tissue, side, d - timedelta(days=1))), t):
                        continue
                    # The session is said in the effective reps the ledger gave it. Where
                    # it was compared by length alone, the lengths compared are said too.
                    said = f"{tissue} ({side}): {name} session of {_n(rec['effective_reps'] * share)} effective reps"
                    if rated or not rec["rated"]:
                        said += f", {reps / typical:.1f} times {against} ({_n(typical * share)})"
                    else:
                        said += (f"; by length alone, as not all have a heart rate, {reps / typical:.1f} times"
                                 f" {against} ({_n(reps * share)} against {_n(typical * share)})")
                    _insert(con, d, "activity_jump", "tissue", tissue, side=side, exercise_id=pattern,
                            value=round(reps / typical, 2), threshold=t.activity_jump, detail=said)


def _re_entry_period(con, t: Thresholds, scope_type: str, scope: str, side: str | None,
                     standing: tuple[date, date] | None) -> None:
    """The weeks after a return, as one row on the last day trained in them."""
    if not standing:
        return
    back, last = standing
    name = f"{scope} ({side})" if side else scope
    _insert(con, last, "re_entry_period", scope_type, scope, side=side, value=(last - back).days,
            threshold=t.re_entry_period_days, detail=f"{name} is {_days((last - back).days)} into a return from a layoff")


def _tissue_flags(con, t: Thresholds) -> None:
    # The flags about sessions (density, re-entry) read training alone, since
    # walking happens daily, and on a tissue that walks only training that is
    # material (`_material`).
    series: dict[tuple[str, str], dict[date, float]] = defaultdict(dict)
    trained: dict[tuple[str, str], dict[date, float]] = defaultdict(dict)
    sessions: dict[tuple[str, str], dict[date, float]] = defaultdict(dict)
    observed: dict[tuple[str, str], dict[date, float]] = defaultdict(dict)
    usual = _usual_day(con)
    counted = set(daily_steps(con))        # days with a step reading; the ledger fills the rest
    for r in con.execute("SELECT day, tissue_id, side, dose, walking_dose FROM tissue_load_day"):
        key, d = (r["tissue_id"], r["side"]), _d(r["day"])
        series[key][d] = r["dose"]
        dose = max(0.0, r["dose"] - r["walking_dose"])
        if dose > 0 or (r["walking_dose"] > 0 and d in counted):
            observed[key][d] = r["dose"]
        trained[key][d] = dose if _material(dose, usual.get((*key, d - timedelta(days=1))), t) else 0.0
        sessions[key][d] = dose
    for (tissue, side), by_day in series.items():
        _heavy_pairs(con, t, tissue, side, observed[(tissue, side)])
        training, any_training = trained[(tissue, side)], sessions[(tissue, side)]
        days = sorted(by_day)
        loaded_set = {d for d in days if training[d] > 0}
        any_load = [d for d in days if by_day[d] > 0]
        last_trained = returning = re_entered = None
        standing: tuple[date, date] | None = None      # (the return, the last day trained since)
        for d in any_load:
            dose = training[d]
            # Re-entry: no training for three weeks, then training. Any session of
            # at least the floor ends the three weeks, so a tissue trained lightly
            # every few days is never "back". The return is said on the first
            # session worth saying it about (`return_share` on a tissue that
            # walks), which may come a few sessions in. The weeks after it are a
            # state, not an event, because tissue adapts more slowly than a routine
            # settles: one row for each return, on the last day trained in it.
            some = any_training[d]
            if some >= t.density_min_dose:
                before = usual.get((tissue, side, d - timedelta(days=1)))
                if last_trained and (d - last_trained).days >= t.re_entry_days:
                    returning = (d, last_trained)
                if returning and (d - returning[0]).days > t.re_entry_period_days:
                    returning = None
                if returning and _material(some, before, t, t.return_share):
                    _re_entry_period(con, t, "tissue", tissue, side, standing)
                    standing = None
                    re_entered, gap, returning = d, (d - returning[1]).days, None
                    if not _walks(before, t):
                        what = f"loaded after {_gap(gap)} with none"
                    elif some >= before[0]:
                        what = f"trained beyond its usual day for the first time in {_gap(gap)}"
                    else:
                        what = (f"trained for the first time in {_gap(gap)}: {_n(some)} effective reps"
                                f" on a usual day of {_n(before[0])}")
                    _insert(con, d, "re_entry", "tissue", tissue, side=side,
                            value=gap, threshold=t.re_entry_days, detail=f"{tissue} ({side}) {what}")
                elif dose > 0 and re_entered and (d - re_entered).days <= t.re_entry_period_days:
                    standing = (re_entered, d)
                last_trained = d
            # Density: loaded on consecutive days, or many days in a short window.
            if dose > 0:
                if (d - timedelta(days=1)) in loaded_set:
                    _insert(con, d, "density", "tissue", tissue, side=side, value=1, threshold=2,
                            detail=f"{tissue} ({side}) loaded again within 48 hours")
                in_window = sum(1 for i in range(t.cluster_window)
                                if (d - timedelta(days=i)) in loaded_set)
                if in_window >= t.cluster_days:
                    _insert(con, d, "density_cluster", "tissue", tissue, side=side,
                            value=in_window, threshold=t.cluster_days,
                            detail=f"{tissue} ({side}) loaded on {in_window} of the last {t.cluster_window} days")
        _re_entry_period(con, t, "tissue", tissue, side, standing)


def _session_tops(con, settings: Settings) -> dict[tuple[str, str], list[dict]]:
    """Each exercise's sessions with a load, oldest first: the heaviest load, and
    where the source gave sets, the sets themselves. A row spread evenly from
    totals ("estimated") carries averages. Its reps are no set, but its load is a
    floor: the heaviest set was at least the average. `average` says the heaviest
    load is such a floor, `measured` that some row was more than one."""
    by_key: dict[tuple[str, str], list[dict]] = defaultdict(list)
    for rec in set_doses(con, settings):
        row = rec["row"]
        top = row["load_max_kg"] or row["load_kg"]
        if not top or top <= 0:
            continue
        key = reference_key(row)
        sessions = by_key[key]
        if not sessions or sessions[-1]["day"] != rec["day"]:
            sessions.append({"day": rec["day"], "top": 0.0, "sets": [], "per_set": True, "average": False,
                             "measured": False, "per_hand": row["load_convention"] == "per_hand",
                             "name": row["source_exercise"], "exercise_id": row["exercise_id"],
                             "side": row["side"]})
        s = sessions[-1]
        estimated = row["granularity"] == "estimated"
        if top > s["top"] or (top == s["top"] and not estimated):
            s["top"], s["average"] = top, estimated
        if estimated:
            continue
        s["measured"] = True
        if row["granularity"] != "set":
            s["per_set"] = False
        elif row["kind"] == "reps" and (row["reps"] or 0) > 0 and row["set_type"] != "warmup":
            keys = row.keys()
            s["sets"].append({"load": row["load_kg"] or top, "reps": row["reps"],
                              "peak_hr": row["peak_hr"] if "peak_hr" in keys else None})
    return by_key


def _top_set(session: dict, t: Thresholds) -> dict | None:
    """The heaviest set, and among sets at that load the one with the most reps.
    For a body-weight exercise every set is at one load, so it is the most reps."""
    if not session["per_set"] or not session["sets"]:
        return None
    heaviest = max(x["load"] for x in session["sets"])
    at_top = [x for x in session["sets"] if x["load"] >= heaviest * (1 - t.same_load)]
    return max(at_top, key=lambda x: x["reps"])


def _exercise_name(row) -> str:
    return library.name_key(row["source_exercise"])


def _overlap(a: str, b: str) -> bool:
    """Whether two sides share one: "both" shares each of them."""
    return a == b or "both" in (a, b)


def _days_done(con, settings: Settings) -> dict[str, list[dict]]:
    """The days each exercise was done, oldest first, by any row: a set, a total,
    or an average spread from a total. An estimate gives no load to compare with,
    but the exercise was done that day, whichever source says so."""
    out: dict[str, list[dict]] = defaultdict(list)
    for rec in set_doses(con, settings):
        row = rec["row"]
        days = out[_exercise_name(row)]
        if not any(x["day"] == rec["day"] and x["side"] == row["side"] for x in days[-3:]):
            days.append({"day": rec["day"], "side": row["side"], "name": row["source_exercise"],
                         "exercise_id": row["exercise_id"]})
    return out


def _strains(con) -> list[dict]:
    return [{"onset": _d(r["onset"]), "label": r["label"], "side": r["side"], "tissues": set(json.loads(r["tissues"]))}
            for r in con.execute("SELECT label, side, onset, tissues FROM injury")]


def _last_strain(strains: list[dict], d: date, exercise_id: str, side: str, t: Thresholds, window: int) -> dict | None:
    """The latest injury, in the window before this day, of a tissue and side the
    exercise loads. What the site took before it is no guide to what it takes now,
    so loads are compared with those since. The day of the injury itself is not
    since: the load it happened under is the one load known not to be tolerated."""
    links = library.EXERCISES.get(exercise_id, (None, None, {}))[2]
    loaded = {tissue for tissue, (share, _) in links.items() if share >= t.injury_share}
    hits = [x for x in strains if 0 < (d - x["onset"]).days <= window and x["tissues"] & loaded
            and _overlap(x["side"], side)]
    return max(hits, key=lambda x: x["onset"], default=None)


def _on(side: str) -> str:
    return "" if side == "both" else f" ({side})"


def _said_day(d: date) -> str:
    return f"{d:%b} {d.day}"


def _set_record(con, settings: Settings) -> list[tuple[date, date]]:
    return record_stretches((_d(r[0]) for r in con.execute("SELECT DISTINCT day FROM set_entry")), settings.record_gap_days)


def _record_start(record: list[tuple[date, date]], d: date) -> date:
    return max(first for first, _ in record if first <= d)


def _pounds(session: dict, at: str = "") -> str:
    return f"{'at least ' if session['average'] else at}{session['top'] / 0.45359237:.0f} lb"


def _first_time_flags(con, t: Thresholds, settings: Settings, strains: list[dict]) -> set[tuple[str, str, date]]:
    """An exercise done on a side for the first time in more than 28 days, or for
    the first time since that side of a tissue it loads was injured. Returns the
    exercise, side and day of each, so a layoff is not said on top."""
    window = settings.reference_window_days
    record = _set_record(con, settings)
    said = set()
    for name, days in _days_done(con, settings).items():
        for i, x in enumerate(days):
            d = x["day"]
            before = [y["day"] for y in days[:i] if y["day"] < d and _overlap(y["side"], x["side"])]
            last = max(before, default=None)
            strain = _last_strain(strains, d, x["exercise_id"], x["side"], t, window)
            start = _record_start(record, d)
            if last is None or last < start:
                if (d - start).days <= window:
                    continue           # the record has only begun, or begun again: everything in it is a first
                what = "first time on record" if last is None else f"first time on record since {_said_day(last)}, {last.year}"
            elif (d - last).days > window:
                what = f"first time in {_gap((d - last).days)}"
            elif strain and last <= strain["onset"]:
                what = f"first time since {strain['label']} on {_said_day(strain['onset'])}"
            else:
                continue
            said.add((name, x["side"], d))
            _insert(con, d, "first_time", "exercise", x["name"], side=x["side"], exercise_id=x["exercise_id"],
                    value=None if last is None else (d - last).days, threshold=window, detail=f"{x['name']}{_on(x['side'])}: {what}")
    return said


def _exercise_flags(con, t: Thresholds, settings: Settings) -> None:
    window = settings.reference_window_days
    strains = _strains(con)
    first_times = _first_time_flags(con, t, settings, strains)
    done = _days_done(con, settings)
    record = _set_record(con, settings)
    tops = _session_tops(con, settings)
    for (key, side), sessions in tops.items():
        # A dumbbell in each hand is that load on each arm, so it counts for one arm.
        paired = [x for x in tops.get((key, "both"), []) if x["per_hand"]] if side != "both" else []
        name = key.split("|", 1)[1]
        for i, s in enumerate(sessions):
            common = dict(scope_type="exercise", scope=s["name"], side=s["side"],
                          exercise_id=s["exercise_id"])
            strain = _last_strain(strains, s["day"], s["exercise_id"], s["side"], t, window)
            prior = [x for x in sessions[:i] if 0 < (s["day"] - x["day"]).days <= window
                     and not (strain and x["day"] <= strain["onset"])]
            since = f"since {strain['label']} on {_said_day(strain['onset'])}" if strain else "of the 28 days before"
            loads = prior + [x for x in paired if s["per_hand"] and 0 < (s["day"] - x["day"]).days <= window
                             and not (strain and x["day"] <= strain["onset"])]
            # Intensity: the heaviest load against the heaviest of the last 28 days,
            # or since a strain of what it loads. An average can show that a load is
            # not new. It cannot be what a load is a step from: that day's heaviest
            # set may have been heavier.
            best = max(loads, key=lambda x: (x["top"], not x["average"]), default=None)
            if best and not best["average"] and s["top"] > best["top"] * t.intensity_jump:
                ratio = s["top"] / best["top"]
                _insert(con, s["day"], "intensity_jump", value=ratio, threshold=t.intensity_jump,
                        detail=f"{s['name']}{_on(s['side'])} {_pounds(s, 'at ')}, {ratio:.2f} times the heaviest {since}"
                               f" ({_pounds(best)})",
                        **common)
            # Reps: the top set against the best top set of the last 28 days at the
            # same or a lighter load. For a body-weight exercise reps are the intensity.
            top = _top_set(s, t)
            earlier = [x for x in (_top_set(p, t) for p in prior) if x and x["load"] <= top["load"] * (1 + t.same_load)] if top else []
            most = max((x["reps"] for x in earlier), default=None)
            if top and most and top["reps"] > most * t.rep_jump:
                ratio = top["reps"] / most
                detail = (f"{s['name']}{_on(s['side'])} top set of {top['reps']:g} reps against a 28-day best of {most:g}"
                          f" at the same or a lighter load, {ratio:.2f} times")
                others = [x["peak_hr"] for x in s["sets"] if x is not top and x["peak_hr"]]
                if top["peak_hr"] and others:
                    detail += (f"; its heart rate peaked at {top['peak_hr']:.0f} against"
                               f" {min(others):.0f} to {max(others):.0f} in the other sets")
                _insert(con, s["day"], "rep_jump", value=ratio, threshold=t.rep_jump, detail=detail, **common)
            # From here on a load is held against one measured load: an average is
            # no less than it proves, but nothing is known to be no more than it.
            prev = next((x for x in reversed(sessions[:i]) if x["measured"] and not x["average"]), None)
            if prev is None:
                continue
            # The gap runs from the last day it was done at all, with or without a
            # load the source could give.
            last = max(x["day"] for x in done[name] if x["day"] < s["day"] and _overlap(x["side"], s["side"]))
            gap = (s["day"] - last).days
            if (gap >= t.layoff_days and last >= _record_start(record, s["day"]) and s["top"] >= prev["top"] * 0.999
                    and (name, s["side"], s["day"]) not in first_times):
                _insert(con, s["day"], "layoff_no_step_back", value=gap, threshold=t.layoff_days,
                        detail=f"{s['name']}{_on(s['side'])} resumed after {gap} days at the same or a heavier load",
                        **common)
            # Unchanged: the same top load and the same reps in the top set. A
            # session with no sets to read is not known to be unchanged, and ends the run.
            if top is None:
                continue
            run = []
            for x in reversed([x for x in sessions[: i + 1] if x["measured"] and (s["day"] - x["day"]).days <= 42]):
                xt = _top_set(x, t)
                if xt and abs(x["top"] - s["top"]) <= 0.01 * s["top"] and xt["reps"] == top["reps"]:
                    run.append(x)
                else:
                    break
            if (len(run) >= t.freeze_sessions
                    and (run[0]["day"] - run[-1]["day"]).days >= t.freeze_span_days):
                _insert(con, s["day"], "freeze", value=len(run), threshold=t.freeze_sessions,
                        detail=f"{s['name']}{_on(s['side'])} unchanged for {len(run)} sessions over {(run[0]['day'] - run[-1]['day']).days} days"
                               f" ({top['reps']:g} reps in the top set at {s['top'] / 0.45359237:.0f} lb)",
                        **common)


def _activity_flags(con, t: Thresholds) -> None:
    by_type: dict[str, list[tuple[date, float]]] = defaultdict(list)
    loads: dict[tuple[str, date, float], str | None] = {}
    for r in con.execute(
        # What the person said a recording was stands for its type where the
        # watch gave none: the ledger loads it as that, so the rules see it too.
        "SELECT day, COALESCE(activity_type, counts_as) AS activity, minutes, title, activity_type, counts_as FROM session"
        " WHERE kind != 'gym' AND COALESCE(activity_type, counts_as) IS NOT NULL"
        # A recording the person marked as no load (a sauna filed as cardio) is no activity.
        " AND (counts_as IS NULL OR counts_as != 'none') ORDER BY start"
    ):
        by_type[r["activity"]].append((_d(r["day"]), r["minutes"] or 0.0))
        # What it loads, so a session can be set beside an injury of that tissue.
        # None where nobody has said what a "Cardio" recording was.
        loads[(r["activity"], _d(r["day"]), r["minutes"] or 0.0)] = (
            r["counts_as"] or library.match_activity(r["activity_type"], r["title"]))
    # The record of activities starts with the first one of any type, which may be
    # years after the first gym log.
    span = con.execute("SELECT MIN(day) FROM session WHERE kind != 'gym'").fetchone()[0]
    data_start = _d(span) if span else None
    for activity, sessions in by_type.items():
        re_entered = standing = None
        for i, (d, minutes) in enumerate(sessions):
            earlier = sessions[:i]
            last = earlier[-1][0] if earlier else None
            gap = (d - last).days if last else (d - data_start).days
            if gap >= t.re_entry_days:
                _re_entry_period(con, t, "activity", activity, None, standing)
                re_entered, standing = d, None
                what = f"after {gap} days with none" if last else f"with none in the {gap} days of record before it"
                _insert(con, d, "re_entry", "activity", activity, value=gap, exercise_id=loads[(activity, d, minutes)],
                        threshold=t.re_entry_days, detail=f"{activity} {what}")
            elif re_entered and 0 < (d - re_entered).days <= t.re_entry_period_days:
                standing = (re_entered, d)
            longest = max((m for x, m in earlier if 0 < (d - x).days <= 28), default=0.0)
            if longest > 0 and minutes > longest * t.session_jump:
                _insert(con, d, "session_jump", "activity", activity, value=minutes / longest,
                        exercise_id=loads[(activity, d, minutes)],
                        threshold=t.session_jump,
                        detail=f"{activity} session of {minutes:.0f} min against a 28-day longest of {longest:.0f}")
        _re_entry_period(con, t, "activity", activity, None, standing)


def _compensation_flags(con, t: Thresholds) -> None:
    """The side opposite a one-sided injury carrying more than it did at onset,
    and more than the injured side does now. Both sides rising together is
    training going up, not one side taking over, and is not flagged. One flag
    marks the start of a stretch, not every loaded day in it."""
    opposite = {"left": "right", "right": "left"}
    for inj in con.execute("SELECT * FROM injury"):
        if inj["side"] not in opposite:
            continue
        other = opposite[inj["side"]]
        onset = _d(inj["onset"])
        for tissue in json.loads(inj["tissues"]):
            # Training alone: walking loads both legs alike, so it says nothing
            # about one side taking over from the other.
            query = ("SELECT day, dose - walking_dose AS dose, chronic - walking_chronic AS chronic"
                     " FROM tissue_load_day WHERE tissue_id = ? AND side = ? AND day >= ? ORDER BY day")
            rows = con.execute(query, (tissue, other, onset.isoformat())).fetchall()
            if not rows or rows[0]["chronic"] <= 0:
                continue
            injured = {r["day"]: r["chronic"] for r in con.execute(query, (tissue, inj["side"], onset.isoformat()))}
            base = rows[0]["chronic"]
            last: date | None = None
            for r in rows:
                if not (r["dose"] > 0 and r["chronic"] > base * t.compensation_ratio
                        and r["chronic"] > injured.get(r["day"], 0.0) * t.compensation_asymmetry):
                    continue
                day = _d(r["day"])
                quiet = last is None or (day - last).days > t.compensation_gap_days
                last = day
                if quiet:
                    _insert(con, day, "compensation", "tissue", tissue, side=other,
                            value=r["chronic"] / base, threshold=t.compensation_ratio,
                            detail=f"{tissue} ({other}) carries {r['chronic'] / base:.2f} times its load at the onset"
                                   f" of {inj['label']}, and more than the {inj['side']} side")


def _metric(con, metric: str, largest: bool = False) -> dict[date, float]:
    # One value per day. If two sources report the same day: the mean, or for a
    # count such as steps the largest (a phone and a watch count the same walking,
    # and the ledger takes the largest too).
    how = "MAX" if largest else "AVG"
    return {_d(r["day"]): r["v"] for r in con.execute(
        f"SELECT day, {how}(value) AS v FROM daily_metric WHERE metric = ? GROUP BY day", (metric,))}


def _recent_and_baseline(series: dict[date, float], d: date, t: Thresholds):
    """Mean of the last 7 days and of the 28 before them, or None if too sparse.

    The baseline excludes the current week, so a bad week is compared with what
    came before it and not partly with itself. It also moves with the season, a
    change of medication or a new watch, which a fixed all-time mean would not.
    """
    recent = [series[x] for i in range(7) if (x := d - timedelta(days=i)) in series]
    prior = [series[x] for i in range(7, 35) if (x := d - timedelta(days=i)) in series]
    if len(recent) < t.recent_min_days or len(prior) < t.baseline_min_days:
        return None
    return sum(recent) / len(recent), sum(prior) / len(prior), prior


def _recovery_flags(con, t: Thresholds) -> None:
    hrv, rhr, sleep = _metric(con, "hrv_ms"), _metric(con, "resting_hr"), _metric(con, "sleep_minutes")
    low_days: dict[date, str] = {}
    own = _Own(t, high=False)
    for d in sorted(hrv):
        got = _recent_and_baseline(hrv, d, t)
        if not got or got[1] <= 0:
            continue
        ratio = got[0] / got[1]
        cut = own.unusual(d, ratio)
        if cut is not None and ratio < t.hrv_suppressed:
            detail = (f"7-day HRV of {got[0]:.0f} ms is {ratio:.2f} of the previous four weeks"
                      f" ({got[1]:.0f} ms); its own usual floor is {cut:.2f}")
            _insert(con, d, "hrv_suppressed", "recovery", "hrv_ms", detail,
                    value=ratio, threshold=round(cut, 2))
            low_days[d] = detail
    own = _Own(t)
    for d in sorted(rhr):
        got = _recent_and_baseline(rhr, d, t)
        if not got:
            continue
        diff = got[0] - got[1]
        cut = own.unusual(d, diff)
        if cut is not None and diff >= t.rhr_elevated_bpm:
            detail = (f"7-day resting heart rate of {got[0]:.0f} is {diff:.1f} above the previous"
                      f" four weeks ({got[1]:.0f}); its own usual ceiling is +{cut:.1f}")
            _insert(con, d, "rhr_elevated", "recovery", "resting_hr", detail,
                    value=diff, threshold=round(cut, 1))
            low_days.setdefault(d, detail)
    for d in sorted(sleep):
        nights = [sleep[x] for i in range(7) if (x := d - timedelta(days=i)) in sleep]
        short = sum(1 for n in nights if n < t.short_sleep_minutes)
        if len(nights) >= t.recent_min_days and short >= t.short_sleep_nights:
            _insert(con, d, "short_sleep", "recovery", "sleep_minutes",
                    f"{short} of the last {len(nights)} nights under {t.short_sleep_minutes / 60:.1f} hours",
                    value=short, threshold=t.short_sleep_nights)
    # Training on a day when recovery was already down: the two together are the
    # claim worth testing, since either alone is common.
    for r in con.execute("SELECT day, COUNT(*) AS n FROM session GROUP BY day"):
        d = _d(r["day"])
        if d in low_days:
            _insert(con, d, "load_on_low_recovery", "recovery", "session",
                    f"trained while {low_days[d]}", value=r["n"])


def _step_flags(con, t: Thresholds) -> None:
    # A count of nothing is a phone left at home or a watch not worn, not a day of rest.
    steps = {d: v for d, v in _metric(con, "steps", largest=True).items() if v > 0}
    own = _Own(t)
    for d in sorted(steps):
        got = _recent_and_baseline(steps, d, t)
        if not got:
            continue
        recent, base, prior = got
        cut = own.unusual(d, recent / base)
        if cut is not None and recent / base > t.step_spike:
            _insert(con, d, "step_spike", "steps", "steps", value=recent / base, threshold=round(cut, 2),
                    detail=f"7-day steps of {recent:.0f} a day are {recent / base:.2f} times the previous"
                           f" four weeks ({base:.0f}); their own usual ceiling is {cut:.2f}")
        highest = max(prior + [steps[x] for i in range(1, 7) if (x := d - timedelta(days=i)) in steps])
        if steps[d] > highest * t.step_day_jump:
            _insert(con, d, "step_day_jump", "steps", "steps", value=steps[d] / highest,
                    threshold=t.step_day_jump,
                    detail=f"{steps[d]:.0f} steps against a highest of {highest:.0f} in the five weeks before")


def compute(con: sqlite3.Connection, thresholds: Thresholds = Thresholds(),
            settings: Settings = Settings()) -> dict:
    """Rebuild the flag table. Run ledger.compute first."""
    con.execute("DELETE FROM flag")
    _tissue_flags(con, thresholds)
    _exercise_flags(con, thresholds, settings)
    _activity_flags(con, thresholds)
    _activity_jump_flags(con, thresholds, settings)
    _compensation_flags(con, thresholds)
    _recovery_flags(con, thresholds)
    _step_flags(con, thresholds)
    con.commit()
    return {r["kind"]: r["n"] for r in con.execute(
        "SELECT kind, COUNT(*) AS n FROM flag GROUP BY kind ORDER BY kind")}
