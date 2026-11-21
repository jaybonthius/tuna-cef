// CI smoke test for Tuna.app on a GitHub macOS runner.
//
//   node smoke-test.mjs PATH/TO/Tuna.app PATH/TO/macos-input OUTPUT_DIR
//
// Launches the app with Chromium's remote debugging port, swaps the page for a
// local key logger through the DevTools protocol, posts real HID keyboard and
// mouse events with macos-input, and checks what the page receives, how the
// window moves and resizes, that Command-Q quits, and that cookies and
// localStorage survive a restart. Writes screenshots, app logs and
// results.json to OUTPUT_DIR. Needs Node 22 (global fetch and WebSocket).

import { execFileSync, spawn } from "node:child_process";
import fs from "node:fs";
import http from "node:http";
import path from "node:path";
import { setTimeout as sleep } from "node:timers/promises";

const [appPath, inputTool, outDir] = process.argv.slice(2);
if (!appPath || !inputTool || !outDir) {
  console.error("usage: node smoke-test.mjs APP INPUT_TOOL OUT_DIR");
  process.exit(2);
}
fs.mkdirSync(outDir, { recursive: true });

const DEBUG_PORT = 9222;
const PAGE_PORT = 8765;
const PAGE_URL = `http://127.0.0.1:${PAGE_PORT}/keylog`;

// ANSI virtual key codes.
const KEY = { a: 0, d: 2, f: 3, h: 4, z: 6, c: 8, v: 9, q: 12, w: 13, e: 14, m: 46, space: 49 };

const results = [];
function check(name, ok, detail) {
  results.push({ name, ok: Boolean(ok), detail });
  console.log(`${ok ? "PASS" : "FAIL"} ${name}${detail === undefined ? "" : ` -- ${JSON.stringify(detail)}`}`);
}
function info(name, detail) {
  results.push({ name, ok: null, detail });
  console.log(`INFO ${name} -- ${JSON.stringify(detail)}`);
}
function near(a, b, tolerance = 4) {
  return Math.abs(a - b) <= tolerance;
}

const keylogHTML = `<!doctype html><meta charset="utf-8"><title>keylog</title>
<body style="margin:0;background:#fff;font:16px -apple-system">
<textarea id="t" style="width:60%;height:120px;margin:40px;font-size:20px"></textarea>
<script>
window.__events = [];
for (const type of ["keydown", "keyup", "compositionstart"]) {
  addEventListener(type, (e) => __events.push({
    type, key: e.key, code: e.code, alt: e.altKey, ctrl: e.ctrlKey,
    meta: e.metaKey, shift: e.shiftKey }), true);
}
document.getElementById("t").focus();
</script>`;
const server = http
  .createServer((req, res) => {
    res.writeHead(200, { "content-type": "text/html; charset=utf-8" });
    res.end(keylogHTML);
  })
  .listen(PAGE_PORT, "127.0.0.1");

class CDP {
  static connect(url) {
    return new Promise((resolve, reject) => {
      const ws = new WebSocket(url);
      ws.onopen = () => resolve(new CDP(ws));
      ws.onerror = () => reject(new Error(`cannot connect to ${url}`));
    });
  }
  constructor(ws) {
    this.ws = ws;
    this.nextId = 0;
    this.pending = new Map();
    ws.onmessage = (message) => {
      const data = JSON.parse(message.data);
      const waiter = this.pending.get(data.id);
      if (!waiter) return;
      this.pending.delete(data.id);
      if (data.error) waiter.reject(new Error(JSON.stringify(data.error)));
      else waiter.resolve(data.result);
    };
  }
  send(method, params = {}) {
    const id = ++this.nextId;
    this.ws.send(JSON.stringify({ id, method, params }));
    return new Promise((resolve, reject) => {
      this.pending.set(id, { resolve, reject });
      setTimeout(() => {
        if (this.pending.delete(id)) reject(new Error(`timeout: ${method}`));
      }, 15000);
    });
  }
  close() {
    this.ws.close();
  }
}

function input(...args) {
  return execFileSync(inputTool, args.map(String), { encoding: "utf8" }).trim();
}
function screenshot(name) {
  try {
    execFileSync("screencapture", ["-x", path.join(outDir, name)]);
  } catch (error) {
    console.log(`screencapture ${name} failed: ${error.message}`);
  }
}

let app = null;
let cdp = null;

function launch(logName) {
  const log = fs.openSync(path.join(outDir, logName), "w");
  const child = spawn(
    path.join(appPath, "Contents/MacOS/Tuna"),
    // No --use-mock-keychain: exercise the real login Keychain path users get.
    [`--remote-debugging-port=${DEBUG_PORT}`, "--remote-allow-origins=*"],
    { stdio: ["ignore", log, log] },
  );
  child.exitPromise = new Promise((resolve) => child.on("exit", (code, signal) => resolve({ code, signal })));
  return child;
}

async function connectToPage() {
  for (let attempt = 0; attempt < 120; attempt++) {
    try {
      const targets = await (await fetch(`http://127.0.0.1:${DEBUG_PORT}/json/list`)).json();
      const page = targets.find((target) => target.type === "page");
      if (page) return { cdp: await CDP.connect(page.webSocketDebuggerUrl), url: page.url };
    } catch {}
    await sleep(500);
  }
  throw new Error("no DevTools page target");
}

async function evaluate(expression) {
  const response = await cdp.send("Runtime.evaluate", { expression, returnByValue: true, awaitPromise: true });
  if (response.exceptionDetails) throw new Error(JSON.stringify(response.exceptionDetails));
  return response.result.value;
}

async function waitFor(expression, timeoutMs = 20000) {
  const deadline = Date.now() + timeoutMs;
  while (Date.now() < deadline) {
    try {
      const value = await evaluate(expression);
      if (value) return value;
    } catch {}
    await sleep(250);
  }
  return null;
}

async function openKeylog() {
  await cdp.send("Page.navigate", { url: PAGE_URL });
  return waitFor(`location.href === ${JSON.stringify(PAGE_URL)} && document.readyState === "complete"`);
}

function windowBounds() {
  return JSON.parse(input("window", app.pid));
}

async function key(code, ...modifiers) {
  input("key", code, ...modifiers);
  await sleep(250);
}

async function resetTextarea() {
  await evaluate(`(() => { const t = document.getElementById("t"); t.value = ""; t.focus(); __events.length = 0; return true; })()`);
}

const MODIFIER_KEYS = new Set(["Alt", "Control", "Meta", "Shift"]);

async function keyCase({ name, keys, expect, value }) {
  await resetTextarea();
  for (const [code, ...modifiers] of keys) await key(code, ...modifiers);
  const events = await evaluate("__events");
  const keydown = events.find((event) => event.type === "keydown" && !MODIFIER_KEYS.has(event.key));
  const composition = events.some((event) => event.type === "compositionstart");
  const textareaValue = await evaluate(`document.getElementById("t").value`);
  const summary = keydown && {
    key: keydown.key,
    code: keydown.code,
    alt: keydown.alt,
    ctrl: keydown.ctrl,
    meta: keydown.meta,
    shift: keydown.shift,
    value: textareaValue,
    composition,
  };
  if (!expect) {
    info(name, summary ?? { events, value: textareaValue });
    return;
  }
  const matches =
    keydown &&
    Object.entries(expect).every(([field, wanted]) => keydown[field] === wanted) &&
    (value === undefined || textareaValue === value) &&
    !composition;
  check(name, matches, summary ?? { events, value: textareaValue });
}

async function main() {
  // --- First launch -------------------------------------------------------
  app = launch("app-run-1.log");
  ({ cdp } = await connectToPage());
  const tunaLoaded = await waitFor(`document.readyState === "complete" && location.protocol.startsWith("http") && location.href`, 30000);
  info("first page loaded (Tuna, or its Authelia login)", tunaLoaded);
  info("first page state", await evaluate(`[location.href, document.title, document.readyState, document.body ? document.body.innerText.slice(0, 200) : ""]`));
  await sleep(1500);
  screenshot("01-tuna-page.png");

  const screen = JSON.parse(input("screen"));
  let bounds = windowBounds();
  info("screen", screen);
  check("window is on screen", bounds && bounds.w > 300 && bounds.h > 200, bounds);

  check("keylog page loads", await openKeylog());
  input("click", bounds.x + bounds.w / 2, bounds.y + bounds.h * 0.75);
  await sleep(500);
  check("app is frontmost after a click", input("frontmost") === String(app.pid), input("frontmost"));

  // --- Keys -----------------------------------------------------------------
  const keyCases = [
    { name: "plain h types h", keys: [[KEY.h]], expect: { key: "h", alt: false, ctrl: false, meta: false }, value: "h" },
    { name: "left Option+d arrives as Meta-d (key d, altKey)", keys: [[KEY.d, "lopt"]], expect: { key: "d", alt: true, ctrl: false }, value: "" },
    { name: "left Option+e (a dead key) arrives as Meta-e, no composition", keys: [[KEY.e, "lopt"]], expect: { key: "e", alt: true }, value: "" },
    { name: "left Option+Shift+d arrives as key D with altKey+shiftKey", keys: [[KEY.d, "lopt", "shift"]], expect: { key: "D", alt: true, shift: true }, value: "" },
    { name: "left Option+Space arrives as key Space with altKey", keys: [[KEY.space, "lopt"]], expect: { key: " ", alt: true }, value: "" },
    { name: "Control+left Option+f arrives as C-M-f", keys: [[KEY.f, "ctrl", "lopt"]], expect: { key: "f", alt: true, ctrl: true }, value: "" },
    { name: "Control+a arrives as key a with ctrlKey", keys: [[KEY.a, "ctrl"]], expect: { key: "a", ctrl: true, alt: false } },
    { name: "right Option+d types the special character", keys: [[KEY.d, "ropt"]], expect: { key: "∂", alt: true }, value: "∂" },
    { name: "Command+w reaches the page", keys: [[KEY.w, "cmd"]], expect: { key: "w", meta: true } },
    { name: "Command+h reaches the page", keys: [[KEY.h, "cmd"]], expect: { key: "h", meta: true } },
    { name: "Command+m reaches the page", keys: [[KEY.m, "cmd"]], expect: { key: "m", meta: true } },
  ];
  for (const keyCase_ of keyCases) await keyCase(keyCase_);
  await keyCase({ name: "Control+Command+Space (Emoji & Symbols disabled)", keys: [[KEY.space, "ctrl", "cmd"]] });
  await keyCase({ name: "right Option+e then e composes é", keys: [[KEY.e, "ropt"], [KEY.e]] });

  bounds = windowBounds();
  check("window still open and visible after Command-W/H/M", bounds && bounds.w > 300, bounds);

  // --- Clipboard via the Edit menu fallback ----------------------------------
  const clipText = "tuna-clipboard-check";
  await evaluate(`(() => { const t = document.getElementById("t"); t.value = ${JSON.stringify(clipText)}; t.focus(); t.select(); return true; })()`);
  await key(KEY.c, "cmd");
  await sleep(300);
  const clipboard = execFileSync("pbpaste", { encoding: "utf8" });
  check("Command+C copies the selection", clipboard === clipText, clipboard);
  await resetTextarea();
  await key(KEY.v, "cmd");
  await sleep(300);
  check("Command+V pastes", (await evaluate(`document.getElementById("t").value`)) === clipText, await evaluate(`document.getElementById("t").value`));
  await key(KEY.z, "cmd");
  await sleep(300);
  check("Command+Z undoes the paste", (await evaluate(`document.getElementById("t").value`)) === "", await evaluate(`document.getElementById("t").value`));
  screenshot("02-keylog.png");

  // --- Moving and resizing ---------------------------------------------------
  // The runner's screen is small, so shrink the window first to keep every
  // drag clear of the screen edges and the Dock (macOS snaps windows to them).
  let before = windowBounds();
  let cx = before.x + before.w * 0.75;
  let cy = before.y + before.h * 0.75;
  input("drag", cx, cy, cx - 200, cy - 150, "ctrl", "lopt", "cmd");
  await sleep(500);
  let after = windowBounds();
  check("Control+Option+Command+drag resizes from the nearest corner", near(after.w - before.w, -200) && near(after.h - before.h, -150) && near(after.x, before.x) && near(after.y, before.y), { before, after });

  before = after;
  cx = before.x + before.w / 2;
  cy = before.y + before.h / 2;
  input("drag", cx, cy, cx + 40, cy + 30, "ctrl", "cmd");
  await sleep(500);
  after = windowBounds();
  check("Control+Command+drag moves the window", near(after.x - before.x, 40) && near(after.y - before.y, 30) && near(after.w, before.w) && near(after.h, before.h), { before, after });

  before = after;
  input("drag", before.x + before.w - 2, before.y + before.h / 2, before.x + before.w - 2 + 80, before.y + before.h / 2);
  await sleep(500);
  after = windowBounds();
  check("dragging the right edge resizes", near(after.w - before.w, 80) && near(after.x, before.x), { before, after });

  before = after;
  input("drag", before.x + before.w / 2, before.y + before.h - 2, before.x + before.w / 2, before.y + before.h - 2 + 50);
  await sleep(500);
  after = windowBounds();
  check("dragging the bottom edge resizes", near(after.h - before.h, 50) && near(after.y, before.y), { before, after });

  before = after;
  input("drag", before.x + 3, before.y + 3, before.x + 3 - 40, before.y + 3 - 30);
  await sleep(500);
  after = windowBounds();
  check("dragging the top-left corner resizes", near(after.x - before.x, -40) && near(after.y - before.y, -30) && near(after.w - before.w, 40) && near(after.h - before.h, 30), { before, after });
  screenshot("03-after-move-resize.png");

  // --- Full screen -----------------------------------------------------------
  before = windowBounds();
  await key(KEY.f, "ctrl", "cmd");
  await sleep(1000);
  after = windowBounds();
  check("Control+Command+F fills the screen", after && near(after.x, screen.x) && near(after.y, screen.y) && near(after.w, screen.w) && near(after.h, screen.h), { after, screen });
  screenshot("04-full-screen.png");
  await key(KEY.f, "ctrl", "cmd");
  await sleep(1000);
  after = windowBounds();
  check("Control+Command+F again restores the frame", near(after.x, before.x) && near(after.y, before.y) && near(after.w, before.w) && near(after.h, before.h), { before, after });

  // --- Quit and persistence ---------------------------------------------------
  await evaluate(`(() => {
    document.cookie = "tuna_persistent=1; max-age=86400; path=/";
    document.cookie = "tuna_session=1; path=/";
    localStorage.setItem("tuna_local", "1");
    return true; })()`);
  await sleep(500);
  const savedFrame = windowBounds();
  cdp.close();
  await key(KEY.q, "cmd");
  const exited = await Promise.race([app.exitPromise, sleep(30000).then(() => null)]);
  check("Command+Q quits cleanly", exited && exited.code === 0, exited);
  if (!exited) app.kill("SIGKILL");

  app = launch("app-run-2.log");
  ({ cdp } = await connectToPage());
  await sleep(1000);
  const restoredFrame = windowBounds();
  check("window frame is restored on relaunch", restoredFrame && near(restoredFrame.x, savedFrame.x) && near(restoredFrame.y, savedFrame.y) && near(restoredFrame.w, savedFrame.w) && near(restoredFrame.h, savedFrame.h), { savedFrame, restoredFrame });
  check("keylog page loads after relaunch", await openKeylog());
  const cookies = await evaluate("document.cookie");
  check("persistent cookie survives relaunch", cookies.includes("tuna_persistent=1"), cookies);
  check("session cookie survives relaunch", cookies.includes("tuna_session=1"), cookies);
  check("localStorage survives relaunch", (await evaluate(`localStorage.getItem("tuna_local")`)) === "1");
  cdp.close();
  // Launched from a shell rather than Finder, the app is not activated, so
  // bring it to the front the way a user would: click it.
  info("frontmost app after relaunch (Tuna is " + app.pid + ")", input("frontmost"));
  input("click", restoredFrame.x + restoredFrame.w / 2, restoredFrame.y + restoredFrame.h / 2);
  await sleep(500);
  await key(KEY.q, "cmd");
  const exitedAgain = await Promise.race([app.exitPromise, sleep(30000).then(() => null)]);
  check("Command+Q quits cleanly again", exitedAgain && exitedAgain.code === 0, exitedAgain);
  try {
    info("Keychain item", execFileSync("security", ["find-generic-password", "-s", "Tuna Safe Storage"], { encoding: "utf8" }).split("\n").filter((line) => /svce|acct/.test(line)));
  } catch (error) {
    info("Keychain item", `not found: ${error.message.split("\n")[0]}`);
  }
}

let failed = false;
try {
  await main();
} catch (error) {
  console.log(`ERROR ${error.stack}`);
  failed = true;
} finally {
  if (app && app.exitCode === null) app.kill("SIGKILL");
  server.close();
  fs.writeFileSync(path.join(outDir, "results.json"), JSON.stringify(results, null, 2));
}
const failures = results.filter((result) => result.ok === false);
console.log(`\n${results.filter((r) => r.ok).length} passed, ${failures.length} failed, ${results.filter((r) => r.ok === null).length} informational`);
process.exit(failed || failures.length > 0 ? 1 : 0);
