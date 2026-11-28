"""Flags grouped into statements a person can read.

The flag table holds one row for each tissue, side and day a rule fired on. One
long walk is then fourteen rows (seven tissues, two sides) that say one thing. A
statement is one sentence for one rule on one day, naming every tissue it covers.
Nothing is dropped or re-judged here: each statement says how many rows it stands
for, and the rows stay available.
"""

from __future__ import annotations

import sqlite3
from collections import defaultdict

# What each tissue rule says, without the tissue. `{activity}` is the activity a
# rule was about, where there is one.
_TISSUE_RULES = {
    "spike": "Week well above the mean of the previous four",
    "re_entry": "Trained again after three weeks or more with no training",
    "re_entry_period": "Within six weeks of a return to load",
    "density": "Loaded again within 48 hours",
    "density_cluster": "Loaded on most of the last nine days",
    "heavy_pair": "Two of its own heavy days within 48 hours",
    "activity_jump": "{activity} session well above the typical one of the last 28 days",
    "compensation": "Carrying more than at the onset of an injury on the other side",
}
# Rules that describe a standing state, not an event: one statement for the
# range, dated at the last day the state was seen, not one for every day. Three
# gym days and a game each week are "most of the last nine days" every week.
_STATES = {"re_entry_period", "density_cluster"}
_UNITS = {"spike": "x", "re_entry": " days", "re_entry_period": " days in", "activity_jump": "x"}


def _name(tissue: str) -> str:
    return tissue.replace("_", " ")


def _sides(sides: set[str]) -> str:
    return "both sides" if {"left", "right"} <= sides else next(iter(sorted(sides)), "")


def _amount(kind: str, value: float) -> str:
    """One value with its unit. A gap of years is said in years: "2671 days" is
    a number nobody reads."""
    if kind == "re_entry" and value >= 730:
        return f"about {round(value / 365.25)} years"
    return f"{value:g}{_UNITS[kind]}"


def _note(kind: str, by_side: dict[str, list[float]]) -> str:
    """The sides a tissue's rows cover and their value: "both sides, 60 days".
    Where the two sides differ, each is said with its own: a calf back after a
    month on one side and after years on the other is not "31 to 2671 days"."""
    sides = _sides(set(by_side))
    if kind not in _UNITS:
        return sides
    values = {side: max(v) for side, v in by_side.items() if v}
    if not values:
        return sides
    if len(set(values.values())) == 1:
        return ", ".join(x for x in (sides, _amount(kind, next(iter(values.values())))) if x)
    return ", ".join(f"{side} {_amount(kind, values[side])}".strip() for side in sorted(values))


def _tissue_statement(kind: str, day: str, rows: list[sqlite3.Row]) -> dict:
    by_tissue: dict[str, dict] = {}
    for r in rows:
        entry = by_tissue.setdefault(r["scope"], {"tissue": r["scope"], "sides": set(), "values": [],
                                                  "by_side": defaultdict(list)})
        entry["sides"].add(r["side"] or "")
        entry["by_side"][r["side"] or ""]       # a side with no value is still a side
        if r["value"] is not None:
            entry["values"].append(r["value"])
            entry["by_side"][r["side"] or ""].append(r["value"])
    # Tissues that share a side and a value read as one group: "calf, achilles (both sides, 60 days)".
    groups: dict[str, list[str]] = defaultdict(list)
    for entry in by_tissue.values():
        groups[_note(kind, entry["by_side"])].append(_name(entry["tissue"]))
    parts = [", ".join(names) + (f" ({note})" if note else "") for note, names in groups.items()]
    activity = next((r["exercise_id"] for r in rows if r["exercise_id"]), None)
    rule = _TISSUE_RULES[kind].format(activity=_name(activity).capitalize() if activity else "Activity")
    return {
        "day": day, "kind": kind, "statement": f"{rule}: {'; '.join(parts)}.", "flags": len(rows),
        "tissues": [{"tissue": e["tissue"], "sides": sorted(e["sides"]),
                     "value": max(e["values"]) if e["values"] else None} for e in by_tissue.values()],
    }


def statements(con: sqlite3.Connection, start_day: str, end_day: str,
               kind: str | None = None, scope: str | None = None) -> list[dict]:
    """The flags of a day range as statements, newest day first."""
    sql = ("SELECT day, kind, scope_type, scope, exercise_id, side, value, detail FROM flag"
           " WHERE day BETWEEN ? AND ?")
    params: list = [start_day, end_day]
    if kind:
        sql += " AND kind = ?"
        params.append(kind)
    if scope:
        sql += " AND scope = ?"
        params.append(scope)
    grouped: dict[tuple, list[sqlite3.Row]] = defaultdict(list)
    out: list[dict] = []
    for r in con.execute(sql + " ORDER BY day, id", params):
        if r["scope_type"] != "tissue" or r["kind"] not in _TISSUE_RULES:
            # Exercise, activity, recovery and step rules already say one thing each.
            out.append({"day": r["day"], "kind": r["kind"], "statement": r["detail"], "flags": 1})
        elif r["kind"] in _STATES:
            grouped[(r["kind"], "", "")].append(r)
        else:
            grouped[(r["kind"], r["day"], r["exercise_id"] or "")].append(r)
    for (rule, day, _), rows in grouped.items():
        if rule in _STATES:
            # The latest reading of each tissue and side stands for the state.
            latest: dict[tuple, sqlite3.Row] = {}
            for r in rows:
                latest[(r["scope"], r["side"])] = r
            statement = _tissue_statement(rule, max(r["day"] for r in rows), list(latest.values()))
            statement["flags"] = len(rows)
            out.append(statement)
        else:
            out.append(_tissue_statement(rule, day, rows))
    return sorted(out, key=lambda s: (s["day"], s["kind"]), reverse=True)


def counts(con: sqlite3.Connection, start_day: str, end_day: str) -> dict[str, int]:
    """Raw flag rows per rule in a day range."""
    return {r["kind"]: r["n"] for r in con.execute(
        "SELECT kind, COUNT(*) AS n FROM flag WHERE day BETWEEN ? AND ? GROUP BY kind ORDER BY kind",
        (start_day, end_day))}
