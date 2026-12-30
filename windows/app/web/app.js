"use strict";
const key = location.hash.slice(1), $ = id => document.getElementById(id);
let state = null, page = "make", shown = {}, details = new Set();

/** An element with its texts and children. Nothing here writes HTML, because names of games and files come from outside. */
function el(tag, options = {}, ...children) {
  const node = document.createElement(tag);
  for (const [name, value] of Object.entries(options)) {
    if (name.startsWith("on")) node.addEventListener(name.slice(2), value);
    else if (name in node && name !== "list") node[name] = value;
    else node.setAttribute(name, value);
  }
  node.append(...children.filter(child => child !== null && child !== undefined && child !== false));
  return node;
}

async function call(path, body) {
  const answer = await fetch("/api/" + path, body === undefined ? { headers: { "X-Key": key } } : { method: "POST", headers: { "X-Key": key, "Content-Type": "application/json" }, body: JSON.stringify(body) });
  const data = await answer.json();
  if (data.error) throw data.error;
  return data;
}

function tell(error) {
  const box = $("message"), [first, second] = box.querySelectorAll("p");
  box.querySelector("h3").textContent = error.title || "The app does not answer";
  first.textContent = error.explanation ?? "Close XRecomp360 and start it again.";
  second.textContent = error.suggestion || "";
  box.querySelector("details").hidden = !error.details;
  box.querySelector("pre").textContent = error.details || "";
  if (!box.open) box.showModal();
}

/** Asks in the app's own look, with a list if there is one. Escape and Cancel mean no. */
function ask(title, text, yes, list = [], more = "") {
  const box = $("ask");
  if (box.open) return Promise.resolve(false);
  box.querySelector("h3").textContent = title;
  box.querySelector("p").textContent = text;
  box.querySelector("ul").hidden = !list.length;
  box.querySelector("ul").replaceChildren(...list.map(item => el("li", { textContent: item })));
  box.querySelector("p.quiet").hidden = !more;
  box.querySelector("p.quiet").textContent = more;
  box.querySelector("button.main").textContent = yes;
  box.showModal();
  return new Promise(done => {
    box.querySelector("form").onsubmit = event => done(event.submitter?.value === "yes");
    box.onclose = () => box.open || done(false);  // Escape. The event comes late, so it can be the one of an earlier question.
  });
}

/** XRecomp360.exe calls this when someone closes the window while the app works. The answer true means that the page asks. */
window.askToClose = () => {
  if (!window.chrome?.webview || $("ask").open) return false;
  ask("Close XRecomp360?", "It is still working. You can go on later with Continue.", "Close").then(yes => window.chrome.webview.postMessage(yes ? "close" : "stay"));
  return true;
};

async function act(name, body = {}, button) {
  if (button) button.disabled = true;
  try { return await call(name, body); } catch (error) { tell(error); return null; } finally { if (button) button.disabled = false; }
}

async function add(name, body, button) {
  const result = await act(name, body, button);
  if (result?.problems?.length) {
    const [first, ...others] = result.problems;
    const title = p => p.file ? `${p.file}: ${p.title}` : p.title;  // problems of add-ons name theirs
    tell({ ...first, title: others.length ? `${title(first)}, and ${others.length} more` : title(first), details: [first.details, ...others.map(p => `${title(p)}. ${p.explanation} ${p.suggestion}`)].filter(Boolean).join("\n\n") });
  }
  return result;
}

const size = n => n < 1e6 ? Math.max(1, Math.round(n / 1e3)) + " KB" : n > 1e9 ? (n / 1e9).toFixed(1) + " GB" : (n / 1e6).toFixed(0) + " MB";
const time = seconds => seconds < 60 ? "less than a minute" : seconds < 5400 ? `${Math.round(seconds / 60)} min` : `${(seconds / 3600).toFixed(1)} h`;

function open(name) {
  page = name;
  for (const section of document.querySelectorAll("section")) section.hidden = section.id !== name;
  for (const button of document.querySelectorAll("nav button")) button.dataset.page === name ? button.setAttribute("aria-current", "page") : button.removeAttribute("aria-current");
  if (name === "logs") loadLogs();
}

/** Draws a part again only when its content changed and nobody types in it. */
function draw(id, content, make) {
  const box = $(id), text = JSON.stringify(content);
  if (shown[id] === text || (box.contains(document.activeElement) && ["INPUT", "TEXTAREA"].includes(document.activeElement.tagName) && document.activeElement.type !== "checkbox")) return;
  const focused = box.contains(document.activeElement) ? document.activeElement.dataset.id : null;
  shown[id] = text;
  box.replaceChildren(...make().filter(Boolean));
  if (focused) box.querySelector(`[data-id="${CSS.escape(focused)}"]`)?.focus();
}

function progress(steps, now, wrong) {
  const at = steps.findIndex(step => step[0] === now?.step);
  const parts = [el("ol", { className: "steps" }, ...steps.map((step, i) => el("li", { className: i < at ? "done" : i === at ? "now" : "", textContent: step[1] })))];
  if (now?.activity) {
    const { text, done, all } = now.activity;
    parts.push(el("p", { className: "quiet", textContent: all ? text.endsWith("percent") ? `${text.split(",")[0]}: ${done} %` : `${text}: ${done} of ${all}` : text }), all ? el("progress", { max: all, value: done, ariaLabel: text }) : el("progress", { ariaLabel: text }));
  }
  if (now) parts.push(el("p", { className: "quiet", textContent: `Running for ${time(state.time - now.started)}` }), more("lines", "What the tools write", state.lines.join("\n")));
  return parts;
}

function more(id, title, text) {
  const pre = el("pre", { className: "small", textContent: text });
  const box = el("details", { open: details.has(id), ontoggle: () => { box.open ? details.add(id) : details.delete(id); pre.scrollTop = pre.scrollHeight; } }, el("summary", { textContent: title }), pre);
  return box;
}

const problem = error => error && el("div", { className: "box bad" }, el("strong", { className: "bad", textContent: error.title }), el("p", { textContent: error.explanation }), el("p", { textContent: error.suggestion }), error.details && error.details !== error.explanation ? more("error" + error.title, "Details", error.details) : null);
const notes = list => list.length ? el("ul", { className: "notes" }, ...list.map(note => el("li", { className: note.kind === "warning" ? "warn" : "", textContent: note.text }))) : null;

function newGame(game) {
  const name = el("input", { className: "name", value: game.name, maxLength: 100, ariaLabel: "Name of the game", "data-id": "name" + game.id, onchange: () => act("edit", { id: game.id, name: name.value }), onkeydown: event => event.key === "Enter" && name.blur() });
  const check = (field, text) => { const box = el("input", { type: "checkbox", checked: game[field], "data-id": field + game.id, onchange: () => act("edit", { id: game.id, [field]: box.checked }) }); return el("label", {}, box, text); };
  return el("div", { className: "game" }, name, ...game.path.map(path => el("p", { className: "quiet path", textContent: path })),
    game.missing.length ? el("p", { className: "warn", textContent: `This game has ${game.discs} discs. Disc ${game.missing.join(" and ")} is missing. Choose it too, or the game stops when it asks for it.` }) : null, notes(game.notes),
    addOns(game),
    check("buttons", "Show PS5 buttons in place of Xbox buttons"), check("hold", "Hold at 30 pictures a second, only for a game that runs too fast on the PS5"),
    check("sharp", "Sharper picture (experimental), more work for the PS5's graphics"), check("edges", "Smoother edges (experimental)"),
    el("div", { className: "row" }, el("span", { className: "quiet", textContent: `${game.app_id}, ${game.file}` }), game.earlier && game.takes_updates ? updateButton(game) : null, removeButton(game)),
    game.earlier && game.takes_updates ? el("p", { className: "quiet", textContent: "Start makes a whole new .pkg. Make Update brings only the repair to the game that is on your PS5, without the changes to the name, the settings and the add-ons." }) : null);
}

/** The add-ons (DLC) that go into the .pkg. Windows has no window that takes files and folders together, so there are two buttons. */
function addOns(game) {
  const list = game.add_ons, button = (text, kind, help) => el("button", { className: "small", textContent: text, title: help, ariaLabel: `${kind === "folder" ? "Add a folder with add-ons" : "Add add-ons"} to ${game.name}`, "data-id": "add-ons-" + kind + game.id, onclick: event => add("add_ons", { id: game.id, kind }, event.target) });
  return el("div", { className: "add-ons" },
    el("div", { className: "row" }, el("span", { textContent: list.length ? `Add-ons (DLC): ${list.length}, ${size(list.reduce((sum, one) => sum + one.size, 0))}` : "Add-ons (DLC): none" }),
      button("Add…", "files", "Choose one or more files. They go into the .pkg, and the game finds them installed."), button("Add a Folder…", "folder", "Choose a folder with add-ons. The folders in it are searched too.")),
    list.length ? el("ul", {}, ...list.map(one => el("li", {}, el("span", { title: one.path, textContent: `${one.name}, ${size(one.size)}` }),
      el("button", { className: "small", textContent: "Remove", title: "Make the .pkg without this add-on. A save may need it.", ariaLabel: `Remove ${one.name}`, "data-id": "remove-add-on" + game.id + one.file, onclick: event => act("edit", { id: game.id, remove_add_on: one.file }, event.target) })))) : null);
}

function removeButton(game) {
  return el("button", { textContent: "Remove", "data-id": "remove" + game.id, onclick: async event => { const button = event.target; if (await ask(`Remove “${game.name}”?`, "It leaves the list of XRecomp360. Your disc image and a finished .pkg stay.", "Remove")) act("remove", { id: game.id }, button); } });
}

function updateButton(game) {
  return el("button", { textContent: "Make Update", title: "Builds only the program of the game again, for the .pkg that is installed on your PS5. The game’s files are not packed again.", "data-id": "make_update" + game.id, onclick: async event => { if (await act("make_update", { id: game.id }, event.target)) open("queue"); } });
}

/** What became of the last small update of a finished game. */
function updated(game) {
  if (game.state !== "done") return [];
  const last = game.update, ready = game.ready_update, words = { cancelled: "The update was cancelled.", stopped: "XRecomp360 was closed before the update was ready.", failed: "The update stopped with a problem. The .pkg is not changed." };
  return [
    last && words[last.state] ? el("p", { className: last.state === "failed" ? "bad" : "quiet", textContent: words[last.state] }) : null, problem(last?.error), last ? notes(last.notes.filter(note => !game.notes.some(other => other.text === note.text))) : null,
    ready ? el("div", { className: "box" }, el("strong", { className: "good", textContent: `Update ${ready.number} is ready (${size(ready.size)})` }),
      el("p", {}, "Close the game on the PS5, then copy the folder ", el("strong", { textContent: game.app_id }), " into ", el("strong", { textContent: ready.place }), " there. The text file next to it says how."),
      el("div", { className: "row" }, el("button", { className: "main", textContent: "Show the Update", "data-id": "show_update" + game.id, onclick: event => act("show", { update: game.id }, event.target) }))) : null];
}

function queued(game) {
  const running = state.now?.id === game.id, names = { waiting: "Waiting", done: "Ready", failed: "Stopped with a problem", cancelled: "Cancelled", stopped: "XRecomp360 was closed" };
  const button = (text, name, main) => el("button", { textContent: text, className: main ? "main" : "", "data-id": name + game.id, onclick: event => act(name, { id: game.id }, event.target) });
  return el("div", { className: "game" }, el("h3", { textContent: game.name }),
    running ? null : el("p", { className: game.state === "done" ? "good" : game.state === "failed" ? "bad" : "quiet", textContent: game.before && game.state === "waiting" ? "The update waits" : names[game.state] || "Starting" }),
    ...(running ? progress(state.now.steps ?? state.steps, state.now) : []), problem(game.error), notes(game.notes),
    game.state === "done" ? el("p", { className: "path", textContent: `${game.result} (${size(game.size)})` }) : null,
    game.made ? el("p", { className: "quiet", textContent: [game.made.text, game.made.hint].filter(Boolean).join(". ") }) : null,
    ...updated(game),
    el("div", { className: "row" },
      running || game.state === "waiting" ? button("Cancel", "cancel") : null,
      game.state === "done" ? el("button", { className: game.ready_update ? "" : "main", textContent: "Open Folder", "data-id": "show" + game.id, onclick: event => act("show", {}, event.target) }) : null,
      game.state === "done" ? el("button", { textContent: "Repair from game.log…", "data-id": "learn" + game.id, onclick: async event => { const found = await act("learn", { id: game.id }, event.target); if (found?.notes) open("make"); } }) : null,
      ["cancelled", "stopped"].includes(game.state) ? button("Continue", "again", true) : game.state === "failed" ? button("Try Again", "again", true) : game.state === "done" ? button("Make Again", "again") : null,
      game.state === "done" && game.takes_updates ? updateButton(game) : null,
      running || game.state === "waiting" ? null : removeButton(game)));
}

/** The notes of a release are Markdown. This shows what they use: headings, lists, bold, code, and the text of links. */
function news(text) {
  const words = line => line.replace(/\[([^\]]+)\]\([^)\s]*\)/g, "$1").split(/(\*\*[^*]+\*\*|`[^`]+`)/).filter(Boolean).map(part => part.length > 4 && part.startsWith("**") ? el("strong", { textContent: part.slice(2, -2) }) : part.length > 2 && part.startsWith("`") ? el("code", { textContent: part.slice(1, -1) }) : part);
  const box = el("div", { className: "news" });
  for (const line of text.split(/\r?\n/)) {
    const item = line.match(/^\s*[-*] (.+)/), heading = line.match(/^#+ (.+)/);
    if (item) { if (box.lastChild?.tagName !== "UL") box.append(el("ul")); box.lastChild.append(el("li", {}, ...words(item[1]))); }
    else if (heading) box.append(el("p", {}, el("strong", {}, ...words(heading[1]))));
    else if (line.trim()) box.append(el("p", {}, ...words(line)));
  }
  return box;
}

/** Says at the top that there is a new version, and shows how far its installation is. */
function updateBox(update) {
  const button = (text, what, main) => el("button", { textContent: text, className: main ? "main" : "", "data-id": "update-" + what, onclick: event => act("update", { do: what }, event.target) });
  const row = (...children) => [el("div", { className: "box row" }, ...children)];
  switch (update?.state) {
    case "checking": return row(el("span", { textContent: "Looking for updates…" }));
    case "available": return row(el("strong", { textContent: `XRecomp360 ${update.version}${update.version === state.version ? `, build ${update.build},` : ""} is available` }), button("Update and Restart", "install", true), button("Later", "close"),
      update.notes && el("details", {}, el("summary", { textContent: "What’s New" }), news(update.notes)));
    case "downloading": return row(el("span", { textContent: `Downloading XRecomp360 ${update.version}, ${size(update.done)} of ${size(update.size)}` }), el("progress", { max: update.size, value: update.done }), button("Cancel", "close"));
    case "waiting": return row(el("span", { textContent: "The update is ready. XRecomp360 restarts when its current work is done and no game is waiting." }), button("Cancel", "close"));
    case "installing": return row(el("span", { textContent: "The update is being installed. XRecomp360 opens again in a moment." }));
    case "current": return row(el("span", { className: "good", textContent: "XRecomp360 is up to date." }), button("Close", "close"));
    case "failed": return row(el("span", { className: "bad", textContent: update.message }), button("Close", "close"));
    default: return [];
  }
}

function show() {
  const fresh = state.queue.filter(game => game.state === "new"), rest = state.queue.filter(game => game.state !== "new"), setup = state.setup, installing = state.now && state.now.id === null;
  const order = { running: 0, waiting: 1 };
  rest.sort((a, b) => (order[a.state] ?? 2) - (order[b.state] ?? 2) || (b.finished || 0) - (a.finished || 0));
  $("about").textContent = `Version ${state.version}${state.build ? ` (${state.build})` : ""} for Windows, ReXGlue ${state.sdk}. For games that you own.`;
  const active = rest.filter(game => ["running", "waiting"].includes(game.state)).length;
  $("count").textContent = active ? `(${active})` : "";
  $("mark").textContent = installing ? "…" : setup.ready ? "✓" : "•";
  $("needs").hidden = setup.ready; $("chooser").hidden = !setup.ready;
  $("choose").disabled = $("choose-folder").disabled = !state.windows;
  $("clean").disabled = !state.cleanable;
  $("updates").hidden = !state.updates;
  if (state.updates) $("automatic").checked = state.updates.automatic;
  draw("update", state.updates && { ...state.updates, automatic: null }, () => updateBox(state.updates));
  draw("new", fresh, () => fresh.map(newGame));
  $("start-row").hidden = !fresh.length;
  $("start").textContent = fresh.length > 1 ? `Start ${fresh.length} Games` : "Start";
  $("start-text").textContent = active ? "They are made after the ones in the queue." : setup.native ? "" : "The first game takes the longest, because ReXGlue is compiled once.";
  draw("rows", [rest, state.now && !installing ? [state.now, state.lines] : null], () => rest.length ? rest.map(queued) : [el("p", { className: "quiet", textContent: "No game was started yet." })]);
  draw("setup-box", [setup, installing ? [state.now, state.lines] : null, active], () => {
    if (installing) return [el("p", { textContent: state.setup.native ? "You can use your PC meanwhile." : "You can use your PC meanwhile. Keep the black window open." }), ...progress(setup.steps, state.now), el("button", { textContent: "Cancel", "data-id": "setup-cancel", onclick: event => act("cancel", { id: null }, event.target) })];
    if (setup.ready) return [el("p", { className: "good", textContent: "Everything is ready." })];
    return [el("p", { textContent: setup.native ? `XRecomp360 now unpacks the tools that make a PS5 program and downloads the two that make the .pkg, about 115 MB. This takes a few minutes and needs ${size(setup.space)} of free space. It installs Packwright for you only, and Windows shows it in the list of apps.`
      : `XRecomp360 now gets the tools that make a PS5 program, and compiles them on your PC. It downloads about 2 GB, takes an hour or more, and needs ${size(setup.space)} of free space. If it stops, it goes on where it was.` }), problem(setup.error),
      el("button", { className: "main", "data-id": "setup-start", disabled: setup.wanted, textContent: setup.wanted ? "Waiting for the queue" : setup.started ? "Continue Setup" : "Set Up", onclick: event => act("setup", {}, event.target) })];
  });
  $("output").textContent = state.output;
  $("free").textContent = `${size(state.free)} can be used on ${setup.native ? "drive C:" : "the drive with the Linux system"}. A game of one disc needs about 30 GB while it is made.`;
  draw("parts", setup.parts, () => setup.parts.map(part => el("tr", {}, ...part.map(text => el("td", { textContent: text })))));
}

async function loadLogs() {
  const result = await act("logs");
  if (!result) return;
  const chosen = $("which").value;
  $("which").replaceChildren(...result.logs.map(log => el("option", { value: log.name, textContent: `${log.title}, ${new Date(log.time * 1000).toLocaleString()}` })));
  if (result.logs.some(log => log.name === chosen)) $("which").value = chosen;
  await loadLog();
}

async function loadLog() {
  const name = $("which").value, result = name && await act("log", { name });
  $("log").textContent = result ? result.text : "There is no log yet.";
  $("log").scrollTop = $("log").scrollHeight;
}

async function follow() {
  for (;;) {
    try {
      const first = !state;
      state = await call("state?since=" + (state?.revision || 0));
      $("offline").hidden = true;
      if (first && !state.setup.ready) open("setup"); else if (first && state.queue.some(game => game.state !== "new")) open("queue");
      show();
      await new Promise(done => setTimeout(done, 400));
    } catch (error) {
      if (state) state.revision = 0;
      $("offline").hidden = false;
      $("offline").textContent = error.title ? `${error.title}. ${error.suggestion}` : "XRecomp360 does not answer. Close it and start it again.";
      if (!error.title) console.error(error);
      await new Promise(done => setTimeout(done, 2000));
    }
  }
}

for (const button of document.querySelectorAll("nav button")) button.onclick = () => open(button.dataset.page);
$("to-setup").onclick = () => open("setup");
$("choose").onclick = event => add("choose", { kind: "files" }, event.target);
$("choose-folder").onclick = event => add("choose", { kind: "folder" }, event.target);
$("add").onclick = async event => { const result = await add("add", { paths: $("paths").value }, event.target); if (result && !result.problems.length) $("paths").value = ""; };
$("start").onclick = async event => { document.activeElement.blur(); if (await act("start", {}, event.target)) open("queue"); };
$("show").onclick = event => act("show", {}, event.target);
$("clean").onclick = async event => {
  const button = event.target, found = await act("clean", {}, button);
  if (!found) return;
  const { games } = found, all = games.reduce((sum, game) => sum + game.size, 0), kept = found.kept.length ? `These stay as they are: ${found.kept.map(game => `${game.name}, because ${game.reason}`).join("; ")}.` : "";
  if (!games.length) return tell({ title: "There is nothing to clean up", explanation: "No finished game has files that can go.", suggestion: kept });
  if (!await ask(`Free ${size(all)}?`, "These files go. If you make one of these games again, all of its code is compiled again, which takes longer.", "Clean Up", games.map(game => `${game.name}, ${size(game.size)}${game.moved ? ", its .pkg was moved" : ""}`), kept)) return;
  const done = await act("clean", { ids: games.map(game => game.id) }, button);
  if (done) tell(done.problems[0] || { title: `${size(done.freed)} are free again`, explanation: "Your .pkg files are untouched.", suggestion: "" });
};
$("change").onclick = event => act("output", {}, event.target);
$("reload").onclick = loadLogs;
$("check").onclick = event => act("update", { do: "check" }, event.target);
$("automatic").onchange = event => act("update", { automatic: event.target.checked });
$("which").onchange = loadLog;
$("report").onclick = async event => { const result = await act("report", {}, event.target); if (result) tell({ title: "The report is ready", explanation: result.path, suggestion: "Send this file. Open it first if you want to see what is in it." }); };
open("make");
follow();
