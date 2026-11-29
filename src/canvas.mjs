// The canvas animation loop. The renderer is kept out of Lustre's virtual DOM:
// Gleam computes the full curve of every path once (whenever the code or
// `shape_slider` changes) and pushes it here via `setDrawing`. A single
// requestAnimationFrame loop owns the clock and, each frame, reveals a growing
// prefix of the precomputed points straight to the 2D context. So per frame
// there is no geometry work and no vdom diffing — just canvas strokes — which
// is what lets many paths animate at high frames per second.
//
// Values cross the Gleam/JS boundary directly — no JSON: a Gleam record arrives
// as an object with named fields, and a Gleam list is iterable.


let canvas = null;
let ctx = null;
// { paths: [{ pts: Float64Array [x0,y0,...], thickness, color, start, end }] }
let drawing = null;
let rate = 1; // a multiple of normal speed; negative plays the drawing backward
// Stroke dash style from the line-pattern dropdown. Does not change geometry —
// only how ctx.stroke paints the polyline (see dashFor / drawUpToU).
let linePattern = "regular"; // "regular" | "dotted" | "dashed"
let clock = 0; // the drawing's time, in tenths of a second, in [0, endClock]
let lastTs = 0;
let running = false;
let finished = false; // whether the clock has reached the drawing's endClock
let onFinishedChange = null;
let framesWithoutCanvas = 0;

const TENTHS_PER_SECOND = 10;
// How many frames (about 10 seconds' worth) to wait for the canvas to appear
// before reporting that it hasn't.
const MAX_FRAMES_WITHOUT_CANVAS = 600;

// ── Drawing cursors (extension #2) ────────────────────────────────────────────
// "none" | "cat" | "dog" | "bug". Emoji rides the stroke tip via pointAtU, then
// jumps with parabolic motion. Sound URLs are placeholders — swap the paths
// (or host files under sounds/) when you have real clips.
let cursorKind = "none";

const CURSOR_CONFIG = {
  cat: {
    emoji: "🐱",
    // While drawing: footstep-like clicks
    stepUrl: "sounds/running.mp3",
    // When the line finishes and the jump starts
    cheerUrl: "sounds/MAAH.mp3",
  },
  dog: {
    emoji: "🐶",
    stepUrl: "sounds/running.mp3",
    cheerUrl: "sounds/woof.mp3",
  },
  bug: {
    emoji: "🐛",
    stepUrl: "sounds/running.mp3",
    cheerUrl: "sounds/YIPPEE.mp3",
  },
};

// Jump: y grows downward in this canvas, so negative vy is "up".
const JUMP_VY = -420;
const JUMP_G = 980;
const JUMP_VX = 160;
// Hide the emoji once it leaves this world-space box.
const OFFSCREEN = 650;

// Per-path cursor actor, parallel to drawing.paths. Rebuilt on setDrawing /
// resetClock so a replay starts clean.
// phase: "drawing" | "jumping" | "gone"
let actors = [];

// ── Trail particles (extension #3) ────────────────────────────────────────────
// Filled shapes spawned at the stroke tip — not polylines. Colour comes from
// p.color (already resolved in Gleam via ColorLine / Circle / Ellipse / white).
let trailKind = "none"; // "none" | "circles" | "triangles" | "squares"
let particles = []; // { x, y, color, shape, age, life, size }
// Per-path tip used to measure travel for spawn spacing.
let trailTips = [];

const TRAIL_SPACING = 18;
const TRAIL_LIFE = 0.45;
const TRAIL_SIZE = 10;

// ── Grid / axes / hover coords (extension #11) ───────────────────────────────
// Drawn in world units after setTransform; ±500 box, step 100. Off by default.
let guidesEnabled = false;
let guideLabelsEnabled = false;
let hoverCoordsEnabled = false;
let hoverListenersBound = false;
let coordTooltip = null;
const GUIDE_EXTENT = 500;
const GUIDE_STEP = 100;

// Replace the drawing being animated. `pathList` is the List(RenderPath) built
// by render.gleam; each path's points are packed into a flat Float64Array so
// the per-frame draw loop touches only contiguous numbers.
export function setDrawing(pathList) {
  const paths = [];
  for (const p of pathList) {
    const flat = [];
    for (const q of p.points) flat.push(q.x, q.y);
    paths.push({
      pts: new Float64Array(flat),
      thickness: p.thickness,
      color: p.color,
      start: p.start,
      end: p.end,
    });
  }
  // Keep the current clock across drawing swaps: dragging the shape slider on an
  // already-finished drawing shows the new shape complete, rather than restarting.
  // `endClock` is the moment the last path finishes drawing, past which the frame
  // loop holds time still (see frame).
  drawing = { paths, endClock: drawingEndClock(paths) };
  resetActors();
  resetParticles();
  if (!running) {
    running = true;
    lastTs = performance.now();
    requestAnimationFrame(frame);
  }
}

// The clock at which every path has fully drawn — the largest per-path finish
// time (u = 1). A path finishes at its `end` time, or right at `start` when it
// has no positive duration (end ≤ start, an instant path). An empty drawing
// has nothing to finish, so time runs on unbounded (Infinity).
function drawingEndClock(paths) {
  let end = Infinity;
  for (const p of paths) {
    const finish = Math.max(p.start, p.end);
    end = end === Infinity ? finish : Math.max(end, finish);
  }
  return end;
}

export function setSpeed(r) {
  rate = r;
}

// UI line pattern: "regular" | "dotted" | "dashed". Applied on the next frame.
export function setLinePattern(pattern) {
  linePattern = pattern;
}

// UI drawing cursor: "none" | "cat" | "dog" | "bug".
export function setCursor(kind) {
  cursorKind = kind;
  // Selecting a cursor counts as a user gesture, which helps unlock Audio.
  unlockAudio();
  if (kind === "none") stopStepSound();
}

// Extension #10: independent Music / SFX toggles.
export function setBgmEnabled(on) {
  bgmWanted = !!on;
  if (bgmWanted) {
    startBgm();
  } else {
    disarmBgmGestureHook();
    stopBgm();
  }
}

export function setSfxEnabled(on) {
  sfxEnabled = !!on;
  if (!sfxEnabled) {
    stopStepSound();
    stopCheers();
  } else {
    unlockAudio();
  }
}

export function setGuidesEnabled(on) {
  guidesEnabled = !!on;
}

export function setGuideLabelsEnabled(on) {
  guideLabelsEnabled = !!on;
}

export function setHoverCoordsEnabled(on) {
  hoverCoordsEnabled = !!on;
  if (!hoverCoordsEnabled) hideCoordTooltip();
}

// UI trail: "none" | "circles" | "triangles" | "squares".
export function setTrail(kind) {
  trailKind = kind;
  if (kind === "none") resetParticles();
}

// Jump the animation back to the start (empty canvas).
export function resetClock() {
  clock = 0;
  setFinished(false);
  resetActors();
  resetParticles();
}

// Register `callback(finished)`, called whenever the animation becomes finished
// (time has reached the end of the last path) or stops being finished (the clock
// was reset, or the drawing changed to a longer one).
export function setOnFinishedChange(callback) {
  onFinishedChange = callback;
}

function setFinished(value) {
  if (value === finished) return;
  finished = value;
  // Reveal is done — never leave the running clip going across a replay wait.
  if (value) stopStepSound();
  if (onFinishedChange) onFinishedChange(value);
}

function resetActors() {
  stopStepSound();
  stopCheers();
  actors = drawing
    ? drawing.paths.map(() => ({
        phase: "drawing",
        jumpT: 0,
        originX: 0,
        originY: 0,
        vx: JUMP_VX,
        vy: JUMP_VY,
        traveled: 0,
        lastTip: null,
      }))
    : [];
}

function resetParticles() {
  particles = [];
  trailTips = drawing ? drawing.paths.map(() => null) : [];
}

function frame(ts) {
  // Cap dt so a backgrounded/paused tab can't jump the clock far ahead.
  const dt = Math.min((ts - lastTs) / 1000, 0.1);
  lastTs = ts;
  // The clock runs forward, each path drawing in over its window and then
  // staying; there is no loop back to an empty canvas. It is bounded at both
  // ends: reverse rewinds only as far as the start (0), and forward stops the
  // instant the last path has fully drawn (endClock), so time never runs on past
  // a finished drawing.
  if (drawing) {
    clock += dt * rate * TENTHS_PER_SECOND;
    clock = clamp(clock, 0, drawing.endClock);
    // An empty drawing has endClock = Infinity, so it never finishes.
    setFinished(clock >= drawing.endClock);
  }
  render(dt);
  // One step clip for the whole piece — stop only when the full drawing ends.
  if (finished) stopStepSound();
  requestAnimationFrame(frame);
}

// Match the backing store to the element's CSS size (× device pixel ratio) so
// the drawing stays crisp; only touched when the size actually changes.
function ensureSize() {
  const dpr = window.devicePixelRatio || 1;
  const w = Math.round(canvas.clientWidth * dpr);
  const h = Math.round(canvas.clientHeight * dpr);
  if (w > 0 && h > 0 && (canvas.width !== w || canvas.height !== h)) {
    canvas.width = w;
    canvas.height = h;
  }
}

// Find the page's canvas, which Lustre can add to the page after the first drawing
// arrives. Returns whether it is there.
function findCanvas() {
  const el = document.getElementById("animation-canvas");
  if (!el) {
    framesWithoutCanvas += 1;
    if (framesWithoutCanvas === MAX_FRAMES_WITHOUT_CANVAS) {
      console.error('The page has no <canvas id="animation-canvas"> element to draw on.');
    }
    return false;
  }
  if (el !== canvas) {
    canvas = el;
    ctx = canvas.getContext("2d");
    hoverListenersBound = false;
  }
  bindHoverCoordListeners();
  return true;
}

function bindHoverCoordListeners() {
  if (!canvas || hoverListenersBound) return;
  hoverListenersBound = true;
  canvas.addEventListener("pointermove", onCanvasPointerMove);
  canvas.addEventListener("pointerleave", onCanvasPointerLeave);
}

function clientToWorld(clientX, clientY) {
  const rect = canvas.getBoundingClientRect();
  const cssW = rect.width || 1;
  const cssH = rect.height || 1;
  const sx = (clientX - rect.left) * (canvas.width / cssW);
  const sy = (clientY - rect.top) * (canvas.height / cssH);
  const x = (sx - canvas.width / 2) * (1000 / canvas.width);
  const y = (sy - canvas.height / 2) * (1000 / canvas.height);
  return { x: Math.round(x), y: Math.round(y) };
}

function ensureCoordTooltip() {
  if (coordTooltip && coordTooltip.isConnected) return coordTooltip;
  const el = document.createElement("div");
  el.className = "coord-tooltip";
  el.setAttribute("aria-hidden", "true");
  // Prefer .app so theme CSS variables (on .app) apply to the tooltip.
  const host = document.querySelector(".app") || document.body;
  host.appendChild(el);
  coordTooltip = el;
  return el;
}

function hideCoordTooltip() {
  if (!coordTooltip) return;
  coordTooltip.classList.remove("is-visible");
}

function onCanvasPointerMove(ev) {
  if (!hoverCoordsEnabled || !canvas) {
    hideCoordTooltip();
    return;
  }
  const { x, y } = clientToWorld(ev.clientX, ev.clientY);
  const tip = ensureCoordTooltip();
  tip.textContent = `(${x}, ${y})`;
  const offset = 14;
  tip.style.left = `${ev.clientX + offset}px`;
  tip.style.top = `${ev.clientY + offset}px`;
  tip.classList.add("is-visible");
}

function onCanvasPointerLeave() {
  hideCoordTooltip();
}

/// Subtle world-unit grid + origin axes. Uses ~1px screen thickness so lines
/// stay crisp when the canvas is large.
function drawGuides(ctx, w, h) {
  const px = 1000 / Math.max(w, h);
  const extent = GUIDE_EXTENT;
  const step = GUIDE_STEP;

  ctx.save();
  ctx.lineCap = "butt";
  ctx.lineJoin = "miter";
  ctx.setLineDash([]);

  // Grid every 100 units.
  ctx.strokeStyle = "rgba(180, 190, 220, 0.14)";
  ctx.lineWidth = px;
  ctx.beginPath();
  for (let x = -extent; x <= extent; x += step) {
    ctx.moveTo(x, -extent);
    ctx.lineTo(x, extent);
  }
  for (let y = -extent; y <= extent; y += step) {
    ctx.moveTo(-extent, y);
    ctx.lineTo(extent, y);
  }
  ctx.stroke();

  // Origin axes (stronger).
  ctx.strokeStyle = "rgba(200, 210, 240, 0.38)";
  ctx.lineWidth = px * 1.5;
  ctx.beginPath();
  ctx.moveTo(-extent, 0);
  ctx.lineTo(extent, 0);
  ctx.moveTo(0, -extent);
  ctx.lineTo(0, extent);
  ctx.stroke();

  // Tick marks along the axes.
  const tick = step * 0.12;
  ctx.beginPath();
  for (let i = -extent; i <= extent; i += step) {
    if (i === 0) continue;
    ctx.moveTo(i, -tick);
    ctx.lineTo(i, tick);
    ctx.moveTo(-tick, i);
    ctx.lineTo(tick, i);
  }
  ctx.stroke();

  if (guideLabelsEnabled) drawGuideLabels(ctx, extent, step);
  ctx.restore();
}

/// Axis tick numbers in screen pixels so they stay upright on non-square canvases.
function drawGuideLabels(ctx, extent, step) {
  const sx = ctx.getTransform().a || 1;
  const sy = ctx.getTransform().d || 1;
  const fontPx = 11;
  const padX = 6;
  const padY = 4;

  ctx.fillStyle = "rgba(200, 210, 240, 0.7)";
  ctx.font = `${fontPx}px ui-monospace, "SF Mono", Menlo, monospace`;

  // Origin once.
  ctx.save();
  ctx.translate(0, 0);
  ctx.scale(1 / sx, 1 / sy);
  ctx.textAlign = "left";
  ctx.textBaseline = "top";
  ctx.fillText("0", padX, padY);
  ctx.restore();

  for (let i = -extent; i <= extent; i += step) {
    if (i === 0) continue;
    const label = String(i);

    // X-axis labels (below the axis).
    ctx.save();
    ctx.translate(i, 0);
    ctx.scale(1 / sx, 1 / sy);
    ctx.textAlign = "center";
    ctx.textBaseline = "top";
    ctx.fillText(label, 0, padY + 2);
    ctx.restore();

    // Y-axis labels (left of the axis). Same value as Point.y (positive down).
    ctx.save();
    ctx.translate(0, i);
    ctx.scale(1 / sx, 1 / sy);
    ctx.textAlign = "right";
    ctx.textBaseline = "middle";
    ctx.fillText(label, -padX, 0);
    ctx.restore();
  }
}

function render(dt) {
  if (!findCanvas() || !drawing) return;
  ensureSize();
  const w = canvas.width;
  const h = canvas.height;
  ctx.setTransform(1, 0, 0, 1, 0, 0);
  ctx.clearRect(0, 0, w, h);
  // Draw functions work in a 0..1000 world centred on the origin: scale it to
  // fill the canvas and translate (0, 0) to the middle, so positive coordinates
  // run toward the bottom-right corner.
  ctx.setTransform(w / 1000, 0, 0, h / 1000, w / 2, h / 2);
  ctx.lineCap = "round";
  ctx.lineJoin = "round";
  if (guidesEnabled) drawGuides(ctx, w, h);
  for (let i = 0; i < drawing.paths.length; i++) {
    const p = drawing.paths[i];
    // Each path is revealed by a parameter u ∈ [0, 1] that advances at a steady
    // rate. A path is complete once u reaches 1.
    const u = penU(p);
    // `u` clamps to 0 both before a path starts and at the very instant it
    // does, so it can't tell "not yet" from "just begun". Gate on the start
    // time instead, so a just-begun path is shown at rest at u = 0
    // rather than staying hidden until the clock advances.
    if (clock >= p.start) {
      drawUpToU(p, u);
      const tip = pointAtU(p, u);
      spawnTrails(i, p, u, tip);
      drawCursorForPath(i, p, u, dt);
    }
  }
  ageParticles(dt);
  drawParticles();
}

function spawnTrails(index, p, u, tip) {
  if (trailKind === "none" || finished || u <= 0 || u >= 1) return;

  const prev = trailTips[index];
  if (prev) {
    const traveled = Math.hypot(tip.x - prev.x, tip.y - prev.y);
    let carry = prev.carry || 0;
    carry += traveled;
    while (carry >= TRAIL_SPACING) {
      carry -= TRAIL_SPACING;
      particles.push({
        x: tip.x,
        y: tip.y,
        // Colour already resolved in Gleam (ColorLine / Path colour / white).
        color: p.color,
        shape: trailKind,
        age: 0,
        life: TRAIL_LIFE,
        size: TRAIL_SIZE,
      });
    }
    trailTips[index] = { x: tip.x, y: tip.y, carry };
  } else {
    trailTips[index] = { x: tip.x, y: tip.y, carry: 0 };
  }
}

function ageParticles(dt) {
  for (const q of particles) q.age += dt;
  particles = particles.filter((q) => q.age < q.life);
}

function drawParticles() {
  for (const q of particles) {
    const alpha = 1 - q.age / q.life;
    ctx.save();
    ctx.globalAlpha = alpha;
    ctx.fillStyle = q.color;
    const s = q.size;
    if (q.shape === "circles") {
      ctx.beginPath();
      ctx.arc(q.x, q.y, s / 2, 0, Math.PI * 2);
      ctx.fill();
    } else if (q.shape === "squares") {
      ctx.fillRect(q.x - s / 2, q.y - s / 2, s, s);
    } else if (q.shape === "triangles") {
      ctx.beginPath();
      ctx.moveTo(q.x, q.y - s / 2);
      ctx.lineTo(q.x + s / 2, q.y + s / 2);
      ctx.lineTo(q.x - s / 2, q.y + s / 2);
      ctx.closePath();
      ctx.fill();
    }
    ctx.restore();
  }
}

// How much of a path is revealed now: its parameter u ∈ [0, 1], advancing
// linearly from its start time to its end time — 0 before it starts, 1 once
// done. A path with no positive duration (end ≤ start) appears complete the
// moment it starts.
function penU(p) {
  const duration = p.end - p.start;
  if (duration <= 0) return clock >= p.start ? 1 : 0;
  const u = (clock - p.start) / duration;
  return u < 0 ? 0 : u > 1 ? 1 : u;
}

function clamp(x, lo, hi) {
  return x < lo ? lo : x > hi ? hi : x;
}

// setLineDash([on, off, ...]) alternates draw/skip lengths along the stroke.
// Lengths are in the same world units as Point coordinates (≈1000-wide box).
//
//   regular → []           solid: no gaps
//   dotted  → [2, 14]      draw 2, skip 14 — short marks that read as dots
//                          with round line caps
//   dashed  → [28, 18]     draw 28, skip 18 — longer segments with clear gaps
function dashFor(pattern) {
  switch (pattern) {
    case "dotted":
      return [2, 14];
    case "dashed":
      return [28, 18];
    default:
      return [];
  }
}

// Stroke the first `u` fraction of a path's polyline, interpolating the final
// partial segment so the curve reveals smoothly rather than a vertex at a time.
// Line breaks (dotted/dashed) are visual only via setLineDash — the polyline
// and reveal parameter u are unchanged.
function drawUpToU(p, u) {
  const pts = p.pts;
  const count = pts.length / 2;
  if (count < 2) return;
  const segs = count - 1;
  const f = u * segs;
  const k = Math.min(segs, Math.floor(f));
  ctx.beginPath();
  ctx.moveTo(pts[0], pts[1]);
  for (let i = 1; i <= k; i++) ctx.lineTo(pts[2 * i], pts[2 * i + 1]);
  const frac = f - k;
  if (k < segs && frac > 0) {
    const ax = pts[2 * k];
    const ay = pts[2 * k + 1];
    const bx = pts[2 * k + 2];
    const by = pts[2 * k + 3];
    ctx.lineTo(ax + (bx - ax) * frac, ay + (by - ay) * frac);
  }
  ctx.lineWidth = p.thickness;
  ctx.strokeStyle = p.color;
  ctx.setLineDash(dashFor(linePattern));
  ctx.stroke();
  ctx.setLineDash([]);
}

// World-space tip of the revealed prefix — same segment math as drawUpToU, so
// the emoji sits exactly where the ink ends for this u.
function pointAtU(p, u) {
  const pts = p.pts;
  const count = pts.length / 2;
  if (count < 1) return { x: 0, y: 0 };
  if (count === 1 || u <= 0) return { x: pts[0], y: pts[1] };
  if (u >= 1) {
    return { x: pts[2 * (count - 1)], y: pts[2 * (count - 1) + 1] };
  }
  const segs = count - 1;
  const f = u * segs;
  const k = Math.min(segs - 1, Math.floor(f));
  const frac = f - k;
  const ax = pts[2 * k];
  const ay = pts[2 * k + 1];
  const bx = pts[2 * k + 2];
  const by = pts[2 * k + 3];
  return { x: ax + (bx - ax) * frac, y: ay + (by - ay) * frac };
}

function drawCursorForPath(index, p, u, dt) {
  if (cursorKind === "none") return;
  const cfg = CURSOR_CONFIG[cursorKind];
  if (!cfg || !actors[index]) return;
  const actor = actors[index];
  if (actor.phase === "gone") return;

  if (actor.phase === "drawing") {
    const tip = pointAtU(p, u);
    if (actor.lastTip) {
      const dx = tip.x - actor.lastTip.x;
      const dy = tip.y - actor.lastTip.y;
      const dist = Math.hypot(dx, dy);
      actor.traveled += dist;
      // Aim the eventual jump roughly along the stroke direction.
      if (dist > 0.5) {
        actor.vx = dx >= 0 ? JUMP_VX : -JUMP_VX;
      }
    }
    actor.lastTip = tip;

    if (u >= 1) {
      // Line finished: leave the tip on a ballistic arc.
      actor.phase = "jumping";
      actor.jumpT = 0;
      actor.originX = tip.x;
      actor.originY = tip.y;
      actor.vy = JUMP_VY;
      // Step sound keeps going until the whole animation finishes; cheers are capped.
      playCheer(cfg.cheerUrl);
    } else if (!finished) {
      // Single shared run clip for the entire drawing (started once, looped).
      startStepSound(cfg.stepUrl);
      drawEmoji(cfg.emoji, tip.x, tip.y);
    } else {
      drawEmoji(cfg.emoji, tip.x, tip.y);
    }
  }

  if (actor.phase === "jumping") {
    // Wall-clock time so the jump still plays after endClock clamps the reveal.
    actor.jumpT += dt;
    const t = actor.jumpT;
    // x = x0 + vx t
    // y = y0 + vy t + (1/2) g t²   (y increases downward)
    const x = actor.originX + actor.vx * t;
    const y = actor.originY + actor.vy * t + 0.5 * JUMP_G * t * t;
    if (Math.abs(x) > OFFSCREEN || Math.abs(y) > OFFSCREEN) {
      actor.phase = "gone";
      return;
    }
    drawEmoji(cfg.emoji, x, y);
  }
}

function drawEmoji(emoji, x, y) {
  // Draw in a uniform scale so non-square canvases don't squash the glyph.
  ctx.save();
  ctx.translate(x, y);
  const sx = ctx.getTransform().a || 1;
  const sy = ctx.getTransform().d || 1;
  ctx.scale(1 / sx, 1 / sy);
  ctx.font = "36px serif";
  ctx.textAlign = "center";
  ctx.textBaseline = "middle";
  ctx.fillText(emoji, 0, 0);
  ctx.restore();
}

// ── Audio (HTMLAudioElement; URLs are editable placeholders) ─────────────────

let audioUnlocked = false;
// Extension #10: Music / SFX preferences (both on by default).
let bgmWanted = true;
let sfxEnabled = true;
const BGM_URL = "sounds/bgm.mp3";
let bgmAudio = null;
let bgmGestureHookArmed = false;
// One looping step/run clip for the whole animation (not per path).
let stepAudio = null;
// In-flight cheer clips; at most MAX_CHEERS play at once.
const MAX_CHEERS = 3;
let cheerSounds = [];

function unlockAudio() {
  audioUnlocked = true;
  // A gesture that unlocks SFX can also start Music if the user left it on.
  if (bgmWanted) startBgm();
}

function ensureBgmAudio() {
  if (bgmAudio) return bgmAudio;
  // Prefer the <audio id="animator-bgm"> in index.html when present — browsers
  // are more willing to autoplay a DOM element after a prior visit/reload.
  const el = document.getElementById("animator-bgm");
  if (el) {
    bgmAudio = el;
  } else {
    bgmAudio = new Audio(BGM_URL);
  }
  bgmAudio.loop = true;
  bgmAudio.volume = 0.18;
  bgmAudio.preload = "auto";
  return bgmAudio;
}

function onBgmGesture(ev) {
  // Let the Music button own its click (toggle on/off) without this hook
  // also forcing play in the same gesture.
  if (ev?.target?.closest?.('[data-test-id="bgm-toggle"]')) return;
  if (!bgmWanted) {
    disarmBgmGestureHook();
    return;
  }
  audioUnlocked = true;
  startBgm();
}

function armBgmGestureHook() {
  if (bgmGestureHookArmed || !bgmWanted) return;
  bgmGestureHookArmed = true;
  // First click/key anywhere (except the Music toggle) unlocks playback.
  // Removes itself once BGM is actually playing.
  document.addEventListener("pointerdown", onBgmGesture, true);
  document.addEventListener("keydown", onBgmGesture, true);
}

function disarmBgmGestureHook() {
  if (!bgmGestureHookArmed) return;
  bgmGestureHookArmed = false;
  document.removeEventListener("pointerdown", onBgmGesture, true);
  document.removeEventListener("keydown", onBgmGesture, true);
}

function startBgm() {
  if (!bgmWanted) return;
  try {
    const audio = ensureBgmAudio();
    if (!audio.paused) {
      audioUnlocked = true;
      disarmBgmGestureHook();
      return;
    }
    const p = audio.play();
    if (p && typeof p.then === "function") {
      p.then(() => {
        audioUnlocked = true;
        disarmBgmGestureHook();
      }).catch(() => {
        // Autoplay blocked (common on first load) — wait for any user gesture.
        // On reload, browsers that remember this site often allow play() and
        // never hit this path.
        armBgmGestureHook();
      });
    }
  } catch (_) {
    armBgmGestureHook();
  }
}

function stopBgm() {
  if (!bgmAudio) return;
  try {
    bgmAudio.pause();
    bgmAudio.currentTime = 0;
  } catch (_) {
    // no-op
  }
}

// Reload / back-forward: try again when the page is shown. Many browsers allow
// audible autoplay on reload after the user has played media on this origin.
if (typeof window !== "undefined") {
  window.addEventListener("pageshow", () => {
    if (bgmWanted) startBgm();
  });
}

function startStepSound(url) {
  if (!audioUnlocked || !sfxEnabled || !url || finished) return;
  // Already have the single instance for this drawing.
  if (stepAudio && !stepAudio.paused) return;
  stopStepSound();
  try {
    stepAudio = new Audio(url);
    stepAudio.loop = true;
    stepAudio.volume = 0.05;
    const p = stepAudio.play();
    if (p && typeof p.catch === "function") p.catch(() => {});
  } catch (_) {
    stepAudio = null;
  }
}

function stopStepSound() {
  if (!stepAudio) return;
  const audio = stepAudio;
  stepAudio = null;
  try {
    audio.loop = false;
    audio.pause();
    audio.currentTime = 0;
    audio.removeAttribute("src");
    audio.load();
  } catch (_) {
    // no-op
  }
}

function playCheer(url) {
  if (!audioUnlocked || !sfxEnabled || !url) return;
  cheerSounds = cheerSounds.filter((a) => !a.ended);
  if (cheerSounds.length >= MAX_CHEERS) return;
  try {
    const audio = new Audio(url);
    audio.volume = 0.05;
    cheerSounds.push(audio);
    const p = audio.play();
    if (p && typeof p.catch === "function") p.catch(() => {});
    audio.addEventListener("ended", () => {
      cheerSounds = cheerSounds.filter((a) => a !== audio);
    });
  } catch (_) {
    // no-op
  }
}

function stopCheers() {
  for (const audio of cheerSounds) {
    try {
      audio.pause();
      audio.currentTime = 0;
    } catch (_) {
      // no-op
    }
  }
  cheerSounds = [];
}
