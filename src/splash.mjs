// Startup splash (extension #7): typewriter intro on first navigation only
// (skipped on reload). Plays over the mounting Lustre app, then fades away.
// Styled to match the project's Default theme.

const LINES = [
  { text: "DRAW CODE", className: "splash-title" },
  {
    text: "created by Rowan Dao | CS61A Animator Project",
    className: "splash-credit",
  },
  { text: "Let's Draw!", className: "splash-tagline" },
];

const CHAR_MS = 45;
const LINE_PAUSE_MS = 420;
const HOLD_MS = 550;
const FADE_MS = 650;

function navigationType() {
  const entry = performance.getEntriesByType("navigation")[0];
  return entry ? entry.type : "navigate";
}

function shouldPlaySplash() {
  // Spec: play when the page is opened, not when it is reloaded.
  return navigationType() !== "reload";
}

function sleep(ms) {
  return new Promise((resolve) => setTimeout(resolve, ms));
}

function buildSplash() {
  const root = document.createElement("div");
  root.id = "splash";
  root.className = "splash";
  root.setAttribute("role", "dialog");
  root.setAttribute("aria-label", "Welcome");

  const inner = document.createElement("div");
  inner.className = "splash-inner";

  for (const line of LINES) {
    const el = document.createElement("p");
    el.className = line.className;
    // Empty until typed; keeps layout stable once text appears.
    inner.appendChild(el);
  }

  const cursor = document.createElement("span");
  cursor.className = "splash-cursor";
  cursor.setAttribute("aria-hidden", "true");
  cursor.textContent = "▍";

  root.appendChild(inner);
  document.body.appendChild(root);
  return { root, lines: [...inner.children], cursor };
}

async function typeLine(el, text, cursor) {
  el.appendChild(cursor);
  let shown = "";
  for (const ch of text) {
    shown += ch;
    // Keep the cursor as the last child while typing.
    el.textContent = shown;
    el.appendChild(cursor);
    await sleep(CHAR_MS);
  }
}

async function runSplash() {
  if (!shouldPlaySplash()) return;

  const { root, lines, cursor } = buildSplash();

  for (let i = 0; i < LINES.length; i++) {
    await typeLine(lines[i], LINES[i].text, cursor);
    if (i < LINES.length - 1) await sleep(LINE_PAUSE_MS);
  }

  cursor.remove();
  await sleep(HOLD_MS);

  root.classList.add("splash-fade");
  await sleep(FADE_MS);
  root.remove();
}

export function startSplash() {
  // Fire-and-forget so Lustre can mount under the overlay immediately.
  runSplash().catch((err) => console.error("Splash failed:", err));
}
