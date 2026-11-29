#!/usr/bin/env node
// Draws the body figure in a browser the way the app draws it, straight from
// the path strings in RehabitCore/BodyFigure.swift, and saves PNGs.
//
//   node app/Rehabit/scripts/body-figure/preview.js [output folder]
//
// Colours and layers mirror FigureView in BodyHeatmapView.swift; keep them in
// step by hand. The loads are made up.
'use strict';
const fs = require('fs');
const path = require('path');
const { parseD, toD, mirrorSegs, reverseSegs } = require('./geometry');

const SWIFT = path.resolve(__dirname, '../../../RehabitCore/Sources/RehabitCore/BodyFigure.swift');
const SIZE = { w: 200, h: 460 };

function readFigure() {
  const src = fs.readFileSync(SWIFT, 'utf8');
  const strings = (s) => (s.match(/"[^"]*"/g) || []).map((x) => x.slice(1, -1));
  const silhouetteHalf = /silhouetteHalf = "([^"]*)"/.exec(src)[1];
  const regions = [];
  for (const m of src.matchAll(/Region\(\.(front|back), "(\w+)"(, tendon: true)?,\s*"([^"]*)"(?:,\s*creases: \[([^\]]*)\])?(?:,\s*hit: "([^"]*)")?\)/g)) {
    regions.push({ view: m[1], tissue: m[2], tendon: !!m[3], outline: m[4], creases: strings(m[5] || ''), hit: m[6] || null });
  }
  const details = [];
  for (const m of src.matchAll(/Detail\(\.(front|back)(, filled: true)?, "([^"]*)"\)/g)) details.push({ view: m[1], filled: !!m[2], path: m[3] });
  return { silhouetteHalf, regions, details };
}

const THEMES = {
  light: { page: '#F2F2F7', body: '#D2D5DD', panel: '#FCFCFE', detail: '#DEE1E7', line: '#BFC3CD', tendonLine: '#9197A3', text: '#8A8A8E',
           label: '#3C3C43', hatch: '#8E8E93', loaded: '#B4B8C1', injury: '#5856D6', teal: [0, 153, 173],
           heat: [[41, 115, 219], [118, 160, 226], [188, 192, 201], [240, 174, 104], [240, 124, 20]] },
  dark: { page: '#000000', body: '#303137', panel: '#43444B', detail: '#393A40', line: '#4A4B53', tendonLine: '#7C7E88', text: '#8D8D93',
          label: '#EBEBF5', hatch: '#9A9AA0', loaded: '#6E7079', injury: '#7D7AFF', teal: [20, 178, 198],
          heat: [[56, 130, 235], [92, 134, 200], [128, 131, 141], [206, 142, 84], [250, 136, 30]] },
};
const mix = (a, b, k) => `rgb(${a.map((v, i) => Math.round(v + (b[i] - v) * k)).join(',')})`;
const hex = (h) => [1, 3, 5].map((i) => parseInt(h.slice(i, i + 2), 16));

function heatColour(level, theme) {
  if (level.reading === 'week') return mix(hex(theme.panel), theme.teal, 0.25 + 0.75 * level.value);
  // Five stops, half a step apart: under usual, a little under, usual, a little over, over.
  const x = (Math.max(-1, Math.min(1, level.value)) + 1) * 2, i = Math.min(3, Math.floor(x));
  return mix(theme.heat[i], theme.heat[i + 1], x - i);
}

/// One figure as an SVG string. `levels` maps "tissue|viewerLeft|viewerRight" style keys
/// (tissue + '|L' or '|R' for the viewer's half) to {kind: 'value'|'new'|'unknown', value, reading}.
function figure(fig, view, theme, levels = {}, injured = [], opts = {}) {
  const t = THEMES[theme];
  const pt = SIZE.w / (opts.width || SIZE.w);      // figure units to one point
  const id = `${view}-${theme}-${Math.random().toString(36).slice(2, 8)}`;
  const flip = `translate(${SIZE.w},0) scale(-1,1)`;
  let out = `<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 ${SIZE.w} ${SIZE.h}" width="${opts.width || SIZE.w}" style="display:block">`;
  out += `<defs><pattern id="hatch-${id}" width="${2.26 * pt}" height="${2.26 * pt}" patternUnits="userSpaceOnUse" patternTransform="rotate(-45)"><rect width="${2.26 * pt}" height="${2.26 * pt}" fill="${t.panel}"/><line x1="0" y1="${1.13 * pt}" x2="${2.26 * pt}" y2="${1.13 * pt}" stroke="${t.hatch}" stroke-width="${pt}"/></pattern></defs>`;
  // Both halves as one outline, as the app does: the half, then its mirror image backwards.
  const half = parseD(fig.silhouetteHalf)[0].segs;
  out += `<path fill="${t.body}" d="${toD(half.concat(reverseSegs(mirrorSegs(half, SIZE.w))), true)}"/>`;
  for (const d of fig.details.filter((d) => d.view === view)) for (const tr of ['', flip]) {
    out += d.filled ? `<path d="${d.path}" fill="${t.detail}" transform="${tr}"/>`
                    :  `<path d="${d.path}" fill="none" stroke="${t.line}" stroke-width="${pt}" stroke-linecap="round" transform="${tr}"/>`;
  }
  const regions = fig.regions.filter((r) => r.view === view);
  const sorted = regions.filter((r) => !r.tendon).concat(regions.filter((r) => r.tendon));
  let marks = '';
  sorted.forEach((r, i) => {
    for (const half of ['L', 'R']) {
      const tr = half === 'L' ? '' : flip;
      const level = levels[`${r.tissue}|${half}`];
      let fill = t.panel;
      if (level && level.kind === 'value') fill = heatColour(level, t);
      if (level && level.kind === 'unknown') fill = t.loaded;
      if (level && level.kind === 'new') fill = `url(#hatch-${id})`;
      out += `<g transform="${tr}"><clipPath id="c-${id}-${i}"><path d="${r.outline}"/></clipPath><path d="${r.outline}" fill="${fill}"/>`;
      if (r.creases.length) out += `<g clip-path="url(#c-${id}-${i})" fill="none" stroke="${t.body}" stroke-width="${Math.max(0.5 * pt, 0.9)}">${r.creases.map((c) => `<path d="${c}"/>`).join('')}</g>`;
      if (r.tendon) out += `<path d="${r.outline}" fill="none" stroke="${t.tendonLine}" stroke-width="${pt}"/>`;
      if (opts.hits && r.hit) out += `<path d="${r.hit}" fill="rgba(255,0,0,0.15)" stroke="red" stroke-width="0.3"/>`;
      out += `</g>`;
      if (injured.includes(`${r.tissue}|${half}`)) {
        marks += `<g transform="${tr}" fill="none" stroke-linejoin="round"><path d="${r.outline}" stroke="${t.page}" stroke-width="${3.4 * pt}"/><path d="${r.outline}" stroke="${t.injury}" stroke-width="${2 * pt}" stroke-dasharray="${3.6 * pt} ${2.2 * pt}"/></g>`;
      }
    }
  });
  out += marks;
  if (opts.raw) for (const r of opts.raw) out += `<path d="${r}" fill="none" stroke="rgba(255,0,80,0.7)" stroke-width="0.35"/>`;
  if (opts.grid) for (let y = 20; y < SIZE.h; y += 20) out += `<line x1="0" x2="200" y1="${y}" y2="${y}" stroke="rgba(0,0,0,0.15)" stroke-width="0.2"/><text x="1" y="${y - 1}" font-size="5" fill="#666">${y}</text>`;
  if (opts.grid) for (let x = 20; x < SIZE.w; x += 20) out += `<line y1="0" y2="460" x1="${x}" x2="${x}" stroke="rgba(0,0,0,0.15)" stroke-width="0.2"/><text x="${x + 1}" y="6" font-size="5" fill="#666">${x}</text>`;
  const leftSide = view === 'front' ? 'R' : 'L', rightSide = view === 'front' ? 'L' : 'R';
  if (!opts.noMarks) out += `<g font-family="-apple-system, 'SF Pro Rounded', 'Helvetica Neue', Arial, sans-serif" font-weight="700" font-size="${11 * pt}" fill="${t.text}" text-anchor="middle"><text x="16" y="${30 + 4 * pt}">${leftSide}</text><text x="184" y="${30 + 4 * pt}">${rightSide}</text></g>`;
  return out + `</svg>`;
}

// MARK: - Made-up weeks

const value = (v, reading = 'usual') => ({ kind: 'value', value: v, reading });
/// Keys are for the viewer's half; `mixed` reads as a week against usual.
function mixedWeek(view) {
  const l = {};
  const set = (tissue, left, right) => { if (left != null) l[`${tissue}|L`] = left; if (right != null) l[`${tissue}|R`] = right; };
  if (view === 'front') {
    set('pec_major', value(0.55), value(0.55)); set('front_delt', value(0.3), value(0.3)); set('side_delt', value(-0.2), value(-0.2));
    set('biceps', value(-0.6), value(-0.6)); set('forearm', value(-0.1), value(-0.1)); set('abs', value(0.05), value(0.05));
    set('obliques', { kind: 'new' }, { kind: 'new' }); set('quads', value(0.95), value(0.4)); set('adductors', value(0.2), value(0.2));
    set('hip_flexors', value(-0.9), value(-0.9)); set('patellar_tendon', value(0.9), value(0.35));
  } else {
    set('upper_traps', value(0.1), value(0.1)); set('rear_delt', value(-0.4), value(-0.4)); set('side_delt', value(-0.2), value(-0.2));
    set('mid_back', value(0.35), value(0.35)); set('lats', value(0.7), value(0.7)); set('erectors', value(0.5), value(0.5));
    set('triceps', value(0.15), value(0.15)); set('forearm', value(-0.1), value(-0.1));
    set('glute_max', value(0.45), value(0.75)); set('glute_med', null, value(0.2)); set('hamstrings', value(-0.75), value(-0.3));
    set('calf', value(0.0), value(0.25)); set('achilles', value(0.1), value(0.3));
  }
  return l;
}
function fullWeek(fig, view) {
  const l = {};
  const strength = { pec_major: 0.8, front_delt: 0.6, side_delt: 0.35, biceps: 0.5, forearm: 0.3, abs: 0.45, obliques: 0.25, hip_flexors: 0.2,
    adductors: 0.4, quads: 1, patellar_tendon: 0.85, upper_traps: 0.5, rear_delt: 0.4, rotator_cuff: 0.3, mid_back: 0.7, lats: 0.9,
    erectors: 0.65, triceps: 0.55, glute_med: 0.45, glute_max: 0.85, hamstrings: 0.7, calf: 0.35, achilles: 0.3 };
  for (const r of fig.regions.filter((r) => r.view === view)) for (const h of ['L', 'R']) l[`${r.tissue}|${h}`] = value(strength[r.tissue] || 0.3, 'week');
  return l;
}
/// The demo injury: the person's left knee, which is on the viewer's right from the front.
const injuredIn = (view) => (view === 'front' ? ['patellar_tendon|R', 'quads|R'] : []);

module.exports = { readFigure, figure, THEMES, SIZE, mixedWeek, fullWeek, injuredIn };

// MARK: - Sheets

function pair(fig, theme, state, width, opts = {}) {
  const t = THEMES[theme];
  const one = (view) => {
    const levels = state === 'empty' ? {} : state === 'mixed' ? mixedWeek(view) : fullWeek(fig, view);
    const injured = state === 'mixed' ? injuredIn(view) : [];
    return `<div style="text-align:center"><div style="font:600 12px -apple-system,'Helvetica Neue',Arial,sans-serif;color:${t.text};margin-bottom:4px">${view === 'front' ? 'Front' : 'Back'}</div>${figure(fig, view, theme, levels, injured, { width, ...opts })}</div>`;
  };
  return `<div style="display:flex;gap:12px;justify-content:center">${one('front')}${one('back')}</div>`;
}

function statesSheet(fig, theme) {
  const t = THEMES[theme];
  const titles = { empty: 'Nothing logged', mixed: 'A mixed week, against usual', full: 'Everything loaded, this week' };
  const cells = ['empty', 'mixed', 'full'].map((s) => `<div>
    <div style="font:600 15px -apple-system,'Helvetica Neue',Arial,sans-serif;color:${t.label};margin:0 0 14px 2px">${titles[s]}</div>${pair(fig, theme, s, 250)}</div>`).join('');
  return `<body style="margin:0;background:${t.page}"><div id="sheet" style="display:inline-flex;gap:56px;padding:28px 32px;background:${t.page}">${cells}</div></body>`;
}

function phoneSheet(fig) {
  // An iPhone 15 is 393 points wide: the figures sit on the page with 16 points of margin and 12 between them.
  const width = (393 - 32 - 12) / 2;
  const phone = (theme, state) => { const t = THEMES[theme]; return `<div style="width:393px;background:${t.page};padding:16px 0"><div style="margin:0 16px">${pair(fig, theme, state, width)}</div></div>`; };
  return `<body style="margin:0;background:#888"><div id="sheet" style="display:inline-flex;gap:16px;padding:16px;background:#888">${phone('light', 'mixed')}${phone('dark', 'mixed')}${phone('light', 'empty')}${phone('dark', 'full')}</div></body>`;
}

async function shoot(page, html, file, scale) {
  await page.setContent(`<!doctype html><html>${html}</html>`);
  await page.locator('#sheet').screenshot({ path: file, scale: 'device' });
  console.log('wrote', file);
}

async function main() {
  const out = path.resolve(process.argv[2] || 'body-figure-preview');
  fs.mkdirSync(out, { recursive: true });
  const fig = readFigure();
  const { chromium } = require('playwright');
  const browser = await chromium.launch();
  const page = await browser.newPage({ deviceScaleFactor: 2, viewport: { width: 2400, height: 1400 } });
  await shoot(page, statesSheet(fig, 'light'), path.join(out, 'states-light.png'));
  await shoot(page, statesSheet(fig, 'dark'), path.join(out, 'states-dark.png'));
  await shoot(page, phoneSheet(fig), path.join(out, 'phone-size.png'));
  await browser.close();
}

if (require.main === module) main().catch((e) => { console.error(e); process.exit(1); });
