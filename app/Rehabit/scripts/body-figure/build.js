#!/usr/bin/env node
// Turns the drawing in shapes.js into RehabitCore/BodyFigure.swift.
//
//   node app/Rehabit/scripts/body-figure/build.js
//
// Each muscle is clipped to the silhouette (less a margin) and to the muscles
// drawn before it (less a gap), its corners are rounded, and the result is
// traced back into cubic curves. The clipping is done on a canvas in headless
// Chromium (Playwright), at 10 pixels to a figure unit.
'use strict';
const fs = require('fs');
const path = require('path');
const { spline, toD, mirrorSegs, reverseSegs } = require('./geometry');
const shapes = require('./shapes');

const OUT = path.resolve(__dirname, '../../../RehabitCore/Sources/RehabitCore/BodyFigure.swift');

/// Runs in the page. Returns, per view, each region's outline (and tap target for tendons).
async function carve(input) {
  const S = 10, W = Math.ceil((input.size.width / 2 + 6) * S), H = input.size.height * S;
  const canvas = () => { const c = document.createElement('canvas'); c.width = W; c.height = H; return c; };
  const draw = (c) => { const x = c.getContext('2d', { willReadFrequently: true }); x.setTransform(S, 0, 0, S, 0, 0); x.lineJoin = 'round'; x.lineCap = 'round'; return x; };

  // The body less the margin.
  const body = canvas();
  { const x = draw(body); const p = new Path2D(input.silhouette);
    x.fill(p); x.globalCompositeOperation = 'destination-out'; x.lineWidth = input.inset * 2; x.stroke(p); }

  /// Outlines where alpha crosses one half, in figure units, largest first.
  function trace(c, box) {
    const x0 = Math.max(0, Math.floor(box.x * S) - 2), y0 = Math.max(0, Math.floor(box.y * S) - 2);
    const w = Math.min(W, Math.ceil((box.x + box.w) * S) + 2) - x0, h = Math.min(H, Math.ceil((box.y + box.h) * S) + 2) - y0;
    const data = c.getContext('2d').getImageData(x0, y0, w, h).data;
    const v = (x, y) => (x < 0 || y < 0 || x >= w || y >= h) ? 0 : data[(y * w + x) * 4 + 3];
    const T = 127.5, segs = [], ends = new Map();
    const pt = (kind, x, y) => {      // the crossing on a horizontal ('h') or vertical ('v') grid edge
      const a = v(x, y), b = kind === 'h' ? v(x + 1, y) : v(x, y + 1), t = (T - a) / (b - a);
      return kind === 'h' ? [(x0 + x + t + 0.5) / S, (y0 + y + 0.5) / S] : [(x0 + x + 0.5) / S, (y0 + y + t + 0.5) / S];
    };
    for (let y = -1; y < h; y++) for (let x = -1; x < w; x++) {
      const a = v(x, y) > T, b = v(x + 1, y) > T, c2 = v(x + 1, y + 1) > T, d = v(x, y + 1) > T;
      const idx = (a ? 1 : 0) | (b ? 2 : 0) | (c2 ? 4 : 0) | (d ? 8 : 0);
      if (idx === 0 || idx === 15) continue;
      const top = ['h', x, y], right = ['v', x + 1, y], bottom = ['h', x, y + 1], left = ['v', x, y];
      const pairs = { 1: [[left, top]], 2: [[top, right]], 3: [[left, right]], 4: [[right, bottom]], 5: [[left, top], [right, bottom]],
        6: [[top, bottom]], 7: [[left, bottom]], 8: [[bottom, left]], 9: [[bottom, top]], 10: [[top, right], [bottom, left]],
        11: [[bottom, right]], 12: [[right, left]], 13: [[right, top]], 14: [[top, left]] }[idx];
      for (const [e1, e2] of pairs) {
        const s = { a: e1.join(), b: e2.join(), pa: pt(...e1), pb: pt(...e2), used: false };
        segs.push(s);
        for (const k of [s.a, s.b]) { if (!ends.has(k)) ends.set(k, []); ends.get(k).push(s); }
      }
    }
    const loops = [];
    for (const first of segs) {
      if (first.used) continue;
      const loop = [first.pa]; let s = first, key = first.b; s.used = true;
      for (;;) {
        loop.push(s.a === key ? s.pa : s.pb);
        const next = (ends.get(key) || []).find((n) => !n.used);
        if (!next) break;
        next.used = true; key = next.a === key ? next.b : next.a; s = next;
      }
      loop.pop();
      let area = 0;
      for (let i = 0; i < loop.length; i++) { const p = loop[i], q = loop[(i + 1) % loop.length]; area += p[0] * q[1] - q[0] * p[1]; }
      if (area < 0) loop.reverse();
      loops.push({ pts: loop, area: Math.abs(area) / 2 });
    }
    return loops.sort((p, q) => q.area - p.area);
  }

  /// A closed loop of points as smooth cubic segments within `tol` units.
  function fit(pts, tol) {
    const n = pts.length, at = (i) => pts[((i % n) + n) % n];
    const unit = (a) => { const l = Math.hypot(a[0], a[1]) || 1; return [a[0] / l, a[1] / l]; };
    const tan = (i) => unit([at(i + 6)[0] - at(i - 6)[0], at(i + 6)[1] - at(i - 6)[1]]);
    const bez = (b, t) => { const m = 1 - t; return [0, 1].map((k) => m * m * m * b[0][k] + 3 * m * m * t * b[1][k] + 3 * m * t * t * b[2][k] + t * t * t * b[3][k]); };
    function one(i0, i1) {            // points i0...i1 (i1 may exceed n)
      const p0 = at(i0), p3 = at(i1), t1 = tan(i0), t2 = tan(i1).map((c) => -c);
      const u = [0];
      for (let i = i0 + 1; i <= i1; i++) u.push(u[u.length - 1] + Math.hypot(at(i)[0] - at(i - 1)[0], at(i)[1] - at(i - 1)[1]));
      const total = u[u.length - 1] || 1;
      let c00 = 0, c01 = 0, c11 = 0, x0 = 0, x1 = 0;
      for (let j = 0; j < u.length; j++) {
        const t = u[j] / total, m = 1 - t, b0 = m * m * m, b1 = 3 * m * m * t, b2 = 3 * m * t * t, b3 = t * t * t;
        const a1 = [t1[0] * b1, t1[1] * b1], a2 = [t2[0] * b2, t2[1] * b2], p = at(i0 + j);
        const d = [p[0] - (p0[0] * (b0 + b1) + p3[0] * (b2 + b3)), p[1] - (p0[1] * (b0 + b1) + p3[1] * (b2 + b3))];
        c00 += a1[0] * a1[0] + a1[1] * a1[1]; c01 += a1[0] * a2[0] + a1[1] * a2[1]; c11 += a2[0] * a2[0] + a2[1] * a2[1];
        x0 += a1[0] * d[0] + a1[1] * d[1]; x1 += a2[0] * d[0] + a2[1] * d[1];
      }
      const det = c00 * c11 - c01 * c01, chord = Math.hypot(p3[0] - p0[0], p3[1] - p0[1]);
      let l = Math.abs(det) > 1e-9 ? (x0 * c11 - x1 * c01) / det : 0, r = Math.abs(det) > 1e-9 ? (c00 * x1 - c01 * x0) / det : 0;
      if (l < chord * 0.05 || r < chord * 0.05 || l > chord * 1.5 || r > chord * 1.5) { l = chord / 3; r = chord / 3; }
      const b = [p0, [p0[0] + t1[0] * l, p0[1] + t1[1] * l], [p3[0] + t2[0] * r, p3[1] + t2[1] * r], p3];
      let worst = 0;
      for (let j = 0; j < u.length; j++) { const q = bez(b, u[j] / total), p = at(i0 + j); worst = Math.max(worst, Math.hypot(q[0] - p[0], q[1] - p[1])); }
      return { b, worst };
    }
    function rec(i0, i1, out) {
      const f = one(i0, i1);
      if (f.worst <= tol || i1 - i0 < 16) { out.push(f.b); return; }
      const mid = (i0 + i1) >> 1; rec(i0, mid, out); rec(mid, i1, out);
    }
    const out = [], q = Math.round(n / 4);
    for (let k = 0; k < 4; k++) rec(k * q, k === 3 ? n : (k + 1) * q, out);
    return out;
  }

  const result = {};
  for (const [view, regions] of Object.entries(input.views)) {
    const done = [];
    result[view] = [];
    for (const region of regions) {
      const a = canvas(), x = draw(a), p = new Path2D(region.d);
      x.fill(p);
      x.globalCompositeOperation = 'destination-in';
      x.setTransform(1, 0, 0, 1, 0, 0); x.drawImage(body, 0, 0); x.setTransform(S, 0, 0, S, 0, 0);
      x.globalCompositeOperation = 'destination-out';
      x.lineWidth = input.gap * 2;
      for (const d of done) { x.fill(d); x.stroke(d); }
      x.fillRect(input.size.width / 2 - input.gap / 2, 0, 20, input.size.height);
      // Blurring and cutting at one half rounds every corner and leaves straight edges where they were.
      const b = canvas(), y = b.getContext('2d', { willReadFrequently: true });
      y.filter = `blur(${input.round * S}px)`; y.drawImage(a, 0, 0);
      const box = { x: 0, y: 0, w: input.size.width / 2 + 6, h: input.size.height };
      const loops = trace(b, box);
      if (!loops.length) throw new Error(`${view} ${region.tissue}: nothing left to draw`);
      const extra = loops.slice(1).filter((l) => l.area > 0.5);
      if (extra.length) console.log(`warning: ${view} ${region.tissue} is cut into ${extra.length + 1} pieces (areas ${loops.map((l) => l.area.toFixed(1))}); the largest is kept`);
      const segs = fit(loops[0].pts, 0.09);
      const d = 'M' + segs[0][0].join() + segs.map((s) => 'C' + s.slice(1).map((q) => q.join()).join(' ')).join('') + 'Z';
      done.push(new Path2D(d));
      let hit = null;
      if (region.tendon) {
        const h = canvas(), z = draw(h), hp = new Path2D(d);
        z.fill(hp); z.lineWidth = input.hitPad * 2; z.stroke(hp);
        hit = fit(trace(h, box)[0].pts, 0.15);
      }
      result[view].push({ tissue: region.tissue, segs, hit, area: loops[0].area });
    }
  }
  return result;
}

async function main() {
  const { chromium } = require('playwright');
  const half = spline(shapes.silhouette, false);
  const whole = half.concat(reverseSegs(mirrorSegs(half, shapes.size.width)));
  const views = {};
  // Filled details are carved after the muscles, so they keep the same gaps.
  const carvedDetails = (view) => shapes[view].details.filter((d) => d.carve);
  for (const view of ['front', 'back']) {
    views[view] = shapes[view].regions.concat(carvedDetails(view).map((d) => ({ tissue: 'detail', pts: d.pts })))
      .map((r) => ({ tissue: r.tissue, tendon: !!r.tendon, d: toD(spline(r.pts, true), true) }));
  }
  const browser = await chromium.launch();
  const page = await browser.newPage();
  page.on('console', (m) => console.log('page:', m.text()));
  const carved = await page.evaluate(`(${carve.toString()})(${JSON.stringify({ size: shapes.size, inset: shapes.inset, gap: shapes.gap, round: shapes.round, hitPad: shapes.hitPad, silhouette: toD(whole, true), views })})`);
  await browser.close();

  const q = (s) => `"${s}"`;
  let swift = `// Generated by app/Rehabit/scripts/body-figure/build.js from shapes.js. Do not edit by hand:
// change the drawing there and run the script again.

/// The drawing of the body figure as SVG path strings (absolute M, C and Z),
/// for the viewer's left half of \`BodyMap.size\`.
enum BodyFigureData {
    struct Region {
        let view: BodyView, tissue: String, tendon: Bool, outline: String, creases: [String], hit: String?
        init(_ view: BodyView, _ tissue: String, tendon: Bool = false, _ outline: String, creases: [String] = [], hit: String? = nil) {
            self.view = view; self.tissue = tissue; self.tendon = tendon; self.outline = outline; self.creases = creases; self.hit = hit
        }
    }
    struct Detail {
        let view: BodyView, filled: Bool, path: String
        init(_ view: BodyView, filled: Bool = false, _ path: String) { self.view = view; self.filled = filled; self.path = path }
    }

    /// From the top of the head, down the outside of the body, to the crotch.
    static let silhouetteHalf = ${q(toD(half, false))}

    static let regions: [Region] = [
`;
  for (const view of ['front', 'back']) {
    shapes[view].regions.forEach((r, i) => {
      const c = carved[view][i];
      const creases = (r.creases || []).map((pts) => q(toD(spline(pts, false), false)));
      swift += `        Region(.${view}, ${q(r.tissue)}${r.tendon ? ', tendon: true' : ''},\n               ${q(toD(c.segs, true))}`;
      if (creases.length) swift += `,\n               creases: [${creases.join(',\n                         ')}]`;
      if (c.hit) swift += `,\n               hit: ${q(toD(c.hit, true))}`;
      swift += `),\n`;
      console.log(`${view.padEnd(5)} ${r.tissue.padEnd(16)} ${String(c.segs.length).padStart(3)} curves, area ${c.area.toFixed(0)}`);
    });
  }
  swift += `    ]

    /// Lines and marks that only finish the drawing: no tissue, no load, not tappable.
    static let details: [Detail] = [
`;
  for (const view of ['front', 'back']) {
    carvedDetails(view).forEach((d, i) => { swift += `        Detail(.${view}, filled: true, ${q(toD(carved[view][shapes[view].regions.length + i].segs, true))}),\n`; });
    for (const d of shapes[view].details.filter((d) => !d.carve)) swift += `        Detail(.${view}, ${q(toD(spline(d.pts, false), false))}),\n`;
  }
  swift += `    ]\n}\n`;
  fs.writeFileSync(OUT, swift);
  console.log(`wrote ${path.relative(process.cwd(), OUT)} (${(swift.length / 1024).toFixed(1)} KB)`);
}

main().catch((e) => { console.error(e.message || e); process.exit(1); });
