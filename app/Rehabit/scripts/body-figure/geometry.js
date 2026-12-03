// Small geometry helpers for the body figure tools: a smooth spline through
// hand-placed points, and SVG path strings.
'use strict';

const r2 = (v) => (Math.round(v * 100) / 100).toString();
const sub = (a, b) => [a[0] - b[0], a[1] - b[1]];
const len = (a) => Math.hypot(a[0], a[1]);
const norm = (a) => { const l = len(a) || 1; return [a[0] / l, a[1] / l]; };

/// A smooth curve through `pts`, as cubic segments [[p0, c1, c2, p1], ...].
/// A point is [x, y] or [x, y, opts]: opts.c makes a corner, opts.t fixes the
/// tangent. Handles are a fraction `k` of the chord, so the curve never overshoots.
function spline(pts, closed, k = 0.36) {
  const n = pts.length;
  const at = (i) => pts[((i % n) + n) % n];
  const tangent = (i) => {
    const o = pts[i][2] || {};
    if (o.c) return null;
    if (o.t) return norm(o.t);
    if (!closed && i === 0) return norm(sub(pts[1], pts[0]));
    if (!closed && i === n - 1) return norm(sub(pts[n - 1], pts[n - 2]));
    return norm(sub(at(i + 1), at(i - 1)));
  };
  const segs = [];
  const count = closed ? n : n - 1;
  for (let i = 0; i < count; i++) {
    const p0 = at(i), p1 = at(i + 1);
    const d = len(sub(p1, p0));
    const t0 = tangent(i) || norm(sub(p1, p0));
    const t1 = tangent((i + 1) % n) || norm(sub(p1, p0));
    segs.push([[p0[0], p0[1]], [p0[0] + t0[0] * d * k, p0[1] + t0[1] * d * k],
               [p1[0] - t1[0] * d * k, p1[1] - t1[1] * d * k], [p1[0], p1[1]]]);
  }
  return segs;
}

/// Cubic segments as an SVG path string of absolute M, C and Z.
function toD(segs, closed) {
  if (!segs.length) return '';
  let d = `M${r2(segs[0][0][0])},${r2(segs[0][0][1])}`;
  for (const s of segs) d += `C${r2(s[1][0])},${r2(s[1][1])} ${r2(s[2][0])},${r2(s[2][1])} ${r2(s[3][0])},${r2(s[3][1])}`;
  return closed ? d + 'Z' : d;
}

const mirrorSegs = (segs, width) => segs.map((s) => s.map((p) => [width - p[0], p[1]]));
const reverseSegs = (segs) => segs.slice().reverse().map((s) => [s[3], s[2], s[1], s[0]]);

/// Parses the absolute M/C/L/Z strings these tools write back into cubic segments, per subpath.
function parseD(d) {
  const out = [];
  let cur = null, pos = null;
  const re = /([MLCZ])([^MLCZ]*)/g;
  let m;
  while ((m = re.exec(d))) {
    const nums = (m[2].match(/-?\d*\.?\d+(?:e-?\d+)?/g) || []).map(Number);
    if (m[1] === 'M') { cur = { segs: [], closed: false, start: [nums[0], nums[1]] }; out.push(cur); pos = [nums[0], nums[1]]; }
    else if (m[1] === 'L') for (let i = 0; i < nums.length; i += 2) { const p = [nums[i], nums[i + 1]]; cur.segs.push([pos, pos, p, p]); pos = p; }
    else if (m[1] === 'C') for (let i = 0; i < nums.length; i += 6) {
      const p = [nums[i + 4], nums[i + 5]];
      cur.segs.push([pos, [nums[i], nums[i + 1]], [nums[i + 2], nums[i + 3]], p]); pos = p;
    } else if (m[1] === 'Z') cur.closed = true;
  }
  return out;
}

module.exports = { spline, toD, mirrorSegs, reverseSegs, parseD, r2 };
