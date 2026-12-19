"use strict";

const byId = (id) => document.getElementById(id);
const code = byId("code");
const highlight = byId("highlight");
const lines = byId("lines");
const filename = byId("filename");
const lab = byId("lab");
let currentLab = "";
const target = byId("target");
const log = byId("log");
const command = byId("command");
const binary = byId("binary");
const status = byId("status");

const draftKey = "asm-studio-drafts-v1";
const helpText = [
  "build             Собрать текущий файл",
  "run [аргументы]   Собрать и запустить",
  "stop              Остановить текущую задачу",
  "clear             Очистить вывод",
  "example           Загрузить пример для выбранной цели",
  "help              Показать команды",
  "",
  "↑ / ↓  История команд",
  "Ctrl+C  Остановить задачу в терминале",
  "Ctrl+D  Закрыть ввод запущенной программы",
].join("\n");

let drafts = {};
let session;
let currentTarget = "arm64";
let job = null;
let starting = false;
let artifact = null;
let saveTimer = 0;
const history = [];
let historyPosition = 0;

try {
  drafts = JSON.parse(localStorage.getItem(draftKey) || "{}") || {};
} catch {
  drafts = {};
}

function connection(text, state) {
  byId("connection").className = "connection " + state;
  byId("connection-text").textContent = text;
}

function setStatus(message, type = "") {
  status.className = "run-status " + type;
  status.textContent = message;
}

function print(text, type = "stdout", forceScroll = false) {
  const follow = log.scrollHeight - log.scrollTop - log.clientHeight < 32;
  const node = document.createElement("span");
  node.className = "log-" + type;
  node.textContent = text;
  log.append(node);
  if (follow || forceScroll) log.scrollTop = log.scrollHeight;
  return node;
}

const tokenPattern = /(\/\/[^\n]*|;[^\n]*)|("(?:\\.|[^"\\\n])*"|'(?:\\.|[^'\\\n])*')|(\.[a-z_][\w.]*|@[A-Z][A-Z0-9_]*|\b(?:section|global|extern|default|db|dw|dd|dq|resb|equ)\b)|(\b(?:[xw][0-9]{1,2}|[xw]zr|sp|lr|fp|[re]?(?:ax|bx|cx|dx|si|di|bp|sp)|r(?:[89]|1[0-5])[dwb]?|[abcd][lh])\b)|(\b(?:mov|movz|movk|adrp?|add|sub|mul|ldr[bh]?|str[bh]?|stp|ldp|cbn?z|tbn?z|b|bl|br|ret|push|pop|lea|xor|test|cmp|call|je|jne|jmp|syscall|svc|inc|dec|and|orr|nop)\b)|((?:#)?\b(?:0x[0-9a-f]+|[0-9]+)\b)/gi;
const tokenClasses = ["comment", "string", "directive", "register", "instruction", "number"];

function drawEditor() {
  const text = code.value;
  const fragment = document.createDocumentFragment();
  let consumed = 0;
  for (const match of text.matchAll(tokenPattern)) {
    fragment.append(text.slice(consumed, match.index));
    const token = document.createElement("span");
    const group = match.slice(1).findIndex((value) => value !== undefined);
    token.className = "code-token-" + tokenClasses[group];
    token.textContent = match[0];
    fragment.append(token);
    consumed = match.index + match[0].length;
  }
  fragment.append(text.slice(consumed), "\n");
  highlight.replaceChildren(fragment);
  lines.textContent = text.split("\n").map((_, index) => index + 1).join("\n");
  syncScroll();
  position();
}

function syncScroll() {
  highlight.scrollTop = code.scrollTop;
  highlight.scrollLeft = code.scrollLeft;
  // The gutter clips the line numbers. Move them by the editor's exact offset.
  lines.style.transform = "translateY(" + (-code.scrollTop) + "px)";
}

function position() {
  const caret = code.selectionDirection === "backward" ? code.selectionStart : code.selectionEnd;
  const before = code.value.slice(0, caret).split("\n");
  byId("cursor").textContent = "Строка " + before.length + ", столбец " + (before.at(-1).length + 1);
}

function remember() {
  if (!session) return;
  drafts.lab = currentLab;
  drafts[currentLab ? "lab" + currentLab : currentTarget] = { name: filename.value, source: code.value };
  drafts.target = currentTarget;
  clearTimeout(saveTimer);
  saveTimer = setTimeout(saveDrafts, 200);
}

function saveDrafts() {
  try {
    localStorage.setItem(draftKey, JSON.stringify(drafts));
  } catch {
    // File download is still available if browser storage is disabled or full.
  }
}

function setBuffer(file) {
  filename.value = file.name;
  code.value = file.source;
  code.selectionStart = code.selectionEnd = 0;
  code.scrollTop = code.scrollLeft = 0;
  drawEditor();
  updateControls();
}

function isDosSource(source) {
  const hasSegments = /^\s*(?:[\w.$?@]+\s+segment\b|\.model\s+\w+)/im.test(source);
  return hasSegments && /^\s*int\s+(?:21h|0x21|33)\b/im.test(source);
}

function selectDos() {
  currentTarget = target.value = "dos";
  print("Выбрана цель DOS 16 бит · TASM.\n", "note", true);
}

function updateControls() {
  const busy = starting || job !== null;
  byId("build").disabled = !session || busy;
  byId("run").disabled = !session || busy;
  lab.disabled = !session?.dos || busy;
  byId("open").disabled = !session;
  byId("stop").disabled = !job;
  byId("target").disabled = !session;
  byId("save").disabled = !session;
  binary.hidden = !artifact || artifact.source !== code.value ||
    artifact.target !== currentTarget || artifact.filename !== filename.value;
  binary.textContent = artifact?.target === "dos" ? "Скачать .EXE" : "Скачать .out";
  const running = job?.phase === "run";
  byId("prompt").textContent = running ? "stdin>" : "asm>";
  command.placeholder = running ? "Ввод программы · Enter" : "Введите help для списка команд";
  if (running && job.target === "dos" && /^lab7\.asm$/i.test(job.filename)) {
    command.placeholder = "P + Enter — повернуть · 0 + Enter — выйти";
  }
  command.setAttribute("aria-label", running ? "Ввод программы" : "Команда терминала");
}

async function request(path, body) {
  const options = body === undefined ? {} : {
    method: "POST",
    headers: { "Content-Type": "application/json", "X-ASM-Studio": "1" },
    body: JSON.stringify(body),
  };
  let response;
  try {
    response = await fetch(path, { ...options, signal: AbortSignal.timeout(5000) });
  } catch {
    throw new Error("Нет связи с локальным приложением. Открой ASM Studio снова.");
  }
  const data = await response.json();
  if (!response.ok) throw new Error(data.error || "Локальное приложение вернуло ошибку.");
  return data;
}

function report(error) {
  print(error.message + "\n", "stderr", true);
}

async function start(run, args = []) {
  if (starting || job) {
    print("Текущая задача ещё выполняется. Для остановки используй stop.\n", "note", true);
    return;
  }
  if (session.dos && currentTarget !== "dos" && isDosSource(code.value)) {
    selectDos();
    remember();
  }
  const build = {
    source: code.value,
    filename: filename.value.trim() || "main.asm",
    target: currentTarget, run, args,
  };
  if (filename.value !== build.filename) {
    filename.value = build.filename;
    remember();
  }
  starting = true;
  artifact = null;
  updateControls();
  setStatus("Сборка…");
  try {
    const result = await request("/api/start", build);
    job = { ...build, id: result.id, phase: "build", offset: 0 };
    poll(job);
  } catch (error) {
    report(error);
    setStatus("Сборка не началась", "error");
  } finally {
    starting = false;
    updateControls();
  }
}

async function poll(active) {
  try {
    const result = await request("/api/job?id=" + active.id + "&offset=" + active.offset);
    for (const [type, value] of result.events) {
      if (type === "dos-live" || type === "dos-final") {
        if (!active.dosOutput?.isConnected) active.dosOutput = print("", "stdout");
        const follow = log.scrollHeight - log.scrollTop - log.clientHeight < 32;
        if (type === "dos-final") active.dosOutput.textContent = value;
        else active.dosOutput.append(value);
        if (follow) log.scrollTop = log.scrollHeight;
      } else print(value, type);
    }
    active.offset = result.offset;
    active.phase = result.phase;
    if (result.phase === "done") {
      job = null;
      if (result.built) {
        artifact = active;
        binary.href = "/api/binary?id=" + active.id;
      }
      if (result.stopped) setStatus("Остановлено");
      else if (result.exit === 0) setStatus(active.run ? "Завершено · код 0" : "Собрано · код 0", "ok");
      else setStatus((result.built ? "Программа" : "Сборка") + " · код " + result.exit, "error");
      updateControls();
      return;
    }
    const phaseLabel = { run: "Программа выполняется…", dos: "Выполняется в DOSBox-X…" };
    setStatus(phaseLabel[result.phase] || "Сборка…");
    updateControls();
    setTimeout(() => poll(active), 100);
  } catch (error) {
    report(error);
    job = null;
    setStatus("Вывод недоступен", "error");
    updateControls();
  }
}

async function stop() {
  if (!job) {
    print("Сейчас нет запущенной задачи.\n", "note");
    return;
  }
  try {
    await request("/api/stop", { id: job.id });
  } catch (error) {
    report(error);
  }
}

async function writeInput(value) {
  const active = job;
  try {
    await request("/api/input", { id: active.id, value });
    if (active.target !== "dos") {
      print(value === null ? "stdin> [EOF]\n" : "stdin> " + value + "\n", "stdin", true);
    }
  } catch (error) {
    report(error);
    if (typeof value === "string" && !command.value) command.value = value;
  }
}

function splitCommand(value) {
  const args = [];
  let part = "";
  let quote = "";
  let escaped = false;
  let started = false;
  for (const character of value) {
    if (escaped) {
      part += character;
      escaped = false;
    } else if (character === "\\" && quote !== "'") {
      escaped = started = true;
    } else if (quote) {
      if (character === quote) quote = "";
      else part += character;
    } else if (character === '"' || character === "'") {
      quote = character;
      started = true;
    } else if (/\s/.test(character)) {
      if (started) args.push(part);
      part = "";
      started = false;
    } else {
      part += character;
      started = true;
    }
  }
  if (quote || escaped) throw new Error("Закрой кавычки или допиши символ после обратной косой черты.");
  if (started) args.push(part);
  return args;
}

function executeLine(value) {
  const [verb, ...args] = splitCommand(value);
  if (verb !== "run" && args.length) throw new Error("Аргументы принимает команда run.");
  switch (verb) {
    case "help": print(helpText + "\n", "note", true); break;
    case "clear": log.replaceChildren(); break;
    case "build": start(false); break;
    case "run": start(true, args); break;
    case "stop": stop(); break;
    case "example": {
      const sample = session.labs[currentLab] || session.examples[currentTarget];
      if (code.value === sample.source && filename.value === sample.name) break;
      if (code.value.trim() && !window.confirm("Заменить текущий код примером?")) break;
      setBuffer(sample);
      remember();
      print("Загружен " + sample.name + "\n", "note", true);
      break;
    }
    default: throw new Error("Неизвестная команда " + verb + ". Введи help.");
  }
}

function saveSource() {
  const url = URL.createObjectURL(new Blob([code.value], { type: "text/plain;charset=utf-8" }));
  const link = document.createElement("a");
  link.download = filename.value.trim() || "main.asm";
  link.href = url;
  link.click();
  setTimeout(() => URL.revokeObjectURL(url), 1000);
}

byId("command-form").addEventListener("submit", (event) => {
  event.preventDefault();
  if (!session) return;
  const value = command.value;
  command.value = "";
  if (job?.phase === "run") {
    writeInput(value);
    return;
  }
  if (!value.trim()) return;
  if (history.at(-1) !== value) history.push(value);
  historyPosition = history.length;
  print("asm> " + value + "\n", "command", true);
  try {
    executeLine(value);
  } catch (error) {
    report(error);
  }
});

command.addEventListener("keydown", (event) => {
  if (event.ctrlKey && event.key.toLowerCase() === "c" && job && window.getSelection().isCollapsed &&
      command.selectionStart === command.selectionEnd) {
    event.preventDefault();
    stop();
  } else if (event.ctrlKey && event.key.toLowerCase() === "d" && job?.phase === "run" && !command.value) {
    event.preventDefault();
    writeInput(null);
  } else if (job?.phase !== "run" && (event.key === "ArrowUp" || event.key === "ArrowDown")) {
    event.preventDefault();
    historyPosition = Math.max(0, Math.min(history.length, historyPosition + (event.key === "ArrowUp" ? -1 : 1)));
    command.value = history[historyPosition] || "";
    command.setSelectionRange(command.value.length, command.value.length);
  }
});

const contentChanged = () => {
  drawEditor();
  remember();
  updateControls();
};
code.addEventListener("input", contentChanged);
code.addEventListener("scroll", syncScroll);
code.addEventListener("selectionchange", position);
code.addEventListener("select", position);
code.addEventListener("click", position);
code.addEventListener("keyup", position);
code.addEventListener("keydown", (event) => {
  if (event.key === "Tab" && !event.shiftKey && !event.metaKey && !event.ctrlKey) {
    event.preventDefault();
    code.setRangeText("    ", code.selectionStart, code.selectionEnd, "end");
    contentChanged();
  } else if (event.key === "Escape") {
    command.focus();
  }
});

filename.addEventListener("input", () => { remember(); updateControls(); });
function loadLab(number) {
  currentLab = lab.value = number;
  const original = session.labs[number];
  setBuffer(original ? drafts["lab" + number] || original :
    drafts[currentTarget] || session.examples[currentTarget]);
}

lab.addEventListener("change", () => {
  remember();
  if (lab.value && currentTarget !== "dos") selectDos();
  loadLab(lab.value);
  remember();
  setStatus("Готово");
  if (currentLab === "7") print("ЛР 7 · После запуска введи P и нажми Enter для поворота строк. Для выхода введи 0 и нажми Enter.\n", "note", true);
});

target.addEventListener("change", () => {
  remember();
  currentTarget = target.value;
  loadLab("");
  remember();
});
byId("build").addEventListener("click", () => {
  print("asm> build\n", "command", true);
  start(false);
});
byId("run").addEventListener("click", () => {
  print("asm> run\n", "command", true);
  start(true);
});
byId("stop").addEventListener("click", stop);
byId("clear").addEventListener("click", () => { log.replaceChildren(); });
byId("open").addEventListener("click", () => { byId("file-picker").click(); });
byId("save").addEventListener("click", saveSource);
byId("file-picker").addEventListener("change", async (event) => {
  const file = event.target.files[0];
  event.target.value = "";
  if (!file) return;
  try {
    if (file.size > 512 * 1024) throw new Error("Открой текстовый файл размером до 512 КБ.");
    const source = await file.text();
    if (source.includes("\0")) throw new Error("Выбери текстовый исходник ассемблера.");
    const fileTarget = session.dos && isDosSource(source) ? "dos" : currentTarget;
    const current = !currentLab && fileTarget === currentTarget ? { source: code.value } : drafts[fileTarget];
    if (current?.source.trim() && current.source !== source && current.source !== session.examples[fileTarget].source &&
        !window.confirm("Заменить текущий код выбранным файлом?")) return;
    if (fileTarget !== currentTarget) {
      remember();
      selectDos();
    }
    currentLab = lab.value = "";
    setBuffer({ name: file.name, source });
    remember();
    code.focus();
  } catch (error) {
    report(error);
  }
});

document.addEventListener("keydown", (event) => {
  if (!session || (!event.metaKey && !event.ctrlKey)) return;
  if (event.key.toLowerCase() === "s") {
    event.preventDefault();
    saveSource();
  } else if (event.key === "Enter") {
    event.preventDefault();
    (event.shiftKey ? byId("build") : byId("run")).click();
  }
});
window.addEventListener("pagehide", saveDrafts);

async function initialize() {
  updateControls();
  try {
    session = await request("/api/session");
    const canUse = (name) => Object.hasOwn(session.examples, name) &&
      (name !== "nasm" || session.nasm) && (name !== "dos" || session.dos);
    const requestedTarget = new URLSearchParams(location.search).get("target");
    currentTarget = [requestedTarget, drafts.target].find(canUse) ||
      (session.arch === "x86_64" && session.nasm ? "nasm" : "arm64");
    target.value = currentTarget;
    target.querySelector('[value="nasm"]').disabled = !session.nasm;
    if (!session.nasm) target.querySelector('[value="nasm"]').textContent += " (не установлен)";
    target.querySelector('[value="dos"]').disabled = !session.dos;
    if (!session.dos) target.querySelector('[value="dos"]').textContent += " (нужен TASM)";
    connection("Локально · " + (session.arch === "arm64" ? "ARM64" : "x86-64"), "online");
    code.disabled = filename.disabled = false;
    loadLab(currentTarget === "dos" && Object.hasOwn(session.labs, drafts.lab) ? drafts.lab : "");
    print("Готово. Нажми «Запустить» или введи run.\nКоманда help покажет возможности терминала.\n\n", "note");
    if (session.active) {
      job = { ...session.active, offset: 0 };
      poll(job);
    }
    updateControls();
  } catch (error) {
    connection("Нет подключения", "offline");
    setStatus("Сервер недоступен", "error");
    report(error);
  }
}

initialize();
