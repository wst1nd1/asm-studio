"use strict";

const fs = require("node:fs");
const path = require("node:path");
const readline = require("node:readline");
const vm = require("node:vm");

const [resources, archive, binary, dosName, marker] = process.argv.slice(2);

function emit(kind, text) {
  if (text) process.stdout.write(JSON.stringify([kind, text]) + "\n");
}

function installedEmulators() {
  const wasm = path.join(resources, "node_modules/emulators/build/wasm");
  const script = path.join(wasm, "emulators.js");
  const bundle = fs.readFileSync(script, "utf8").split("//# sourceMappingURL=")[0].trim();
  // The installed extension distributes the platform interface in a Browserify bundle.
  // Obtain its entry module so the existing emulator can read its WASM files via Node.
  const entry = bundle.match(/\},\s*\{\},\s*\[(\d+)\]\);?$/);
  if (!entry || !bundle.startsWith("!function")) {
    throw new Error("Версия эмулятора в расширении MASM/TASM не поддерживается.");
  }
  const load = vm.runInThisContext("(" + bundle.slice(1).replace(/;$/, "") + ")", { filename: script });
  const { platform, getEmulators, utils } = load(Number(entry[1]));
  platform.set({ node_require: require });
  return { emulators: getEmulators(wasm), keysForText: utils.string2jsdosKey };
}

async function main() {
  const timeout = setTimeout(() => {
    console.error("DOS-задача не завершилась за 60 секунд.");
    process.exit(124);
  }, 60_000);
  const { emulators, keysForText } = installedEmulators();
  const emulator = await emulators.dosboxXNode(new Uint8Array(fs.readFileSync(archive)));
  let buffer = "";
  let displaying = false;
  let built = false;
  let finished = false;
  let running = false;
  let partialLine;
  let input;

  function startProgram() {
    running = true;
    clearTimeout(timeout);
    input = readline.createInterface({ input: process.stdin, crlfDelay: Infinity });
    let pending = Promise.resolve();
    const delay = () => new Promise((resolve) => setTimeout(resolve, 25));
    const press = async (keys) => {
      for (const key of keys) emulator.sendKeyEvent(key, true);
      await delay();
      for (const key of keys.slice().reverse()) emulator.sendKeyEvent(key, false);
      await delay();
    };
    input.on("line", (line) => {
      pending = pending.then(async () => {
        for (const byte of Buffer.from(line, "hex")) {
          if (finished) return;
          const keys = keysForText(String.fromCharCode(byte), undefined, false)[0];
          if (keys?.length) {
            await press(keys);
          } else {
            emulator.sendKeyEvent(342, true); // Left Alt and a decimal DOS character code.
            for (const digit of String(byte)) await press([320 + Number(digit)]);
            emulator.sendKeyEvent(342, false);
            await delay();
          }
        }
        if (!finished) await press([257]); // Enter.
      }).catch((error) => console.error("Ошибка ввода DOS. " + error.message));
    });
  }

  function clean(text) {
    return text.replace(/\x1b\[[0-?]*[ -/]*[@-~]/g, "").replace(/\r/g, "");
  }

  async function finish(code) {
    finished = true;
    clearTimeout(partialLine);
    input?.close();
    if (input) process.stdin.pause();
    let exit = code;
    try {
      if (running) {
        const bytes = await emulator.fsReadFile("STUDIO.OUT");
        if (bytes.some((byte) => byte > 127)) {
          const output = new TextDecoder("ibm866").decode(bytes.subarray(0, 256 * 1024));
          emit("dos-final", clean(output));
        }
      }
      if (built) {
        const data = await emulator.fsReadFile(dosName + ".EXE");
        fs.writeFileSync(binary, data);
      }
      await emulator.exit();
    } catch (error) {
      console.error(error.message);
      exit = 1;
    }
    clearTimeout(timeout);
    process.exitCode = exit;
  }

  emulator.events().onStdout((text) => {
    if (finished) return;
    clearTimeout(partialLine);
    buffer += text;
    for (let end = buffer.indexOf("\n"); end >= 0; end = buffer.indexOf("\n")) {
      const line = clean(buffer.slice(0, end));
      buffer = buffer.slice(end + 1);
      if (line === marker + "BEGIN") displaying = true;
      else if (line === marker + "BUILT") built = true;
      else if (line === marker + "RUN") {
        emit("stdout", "\nЗапуск " + dosName + ".EXE в DOS\n");
        startProgram();
      }
      else if (line === marker + "OK" || line === marker + "FAIL") {
        void finish(line.endsWith("OK") ? 0 : 1);
        return;
      } else if (displaying) emit(running ? "dos-live" : "stdout", line + "\n");
    }
    if (buffer.length > 4096) {
      if (displaying) emit(running ? "dos-live" : "stdout", clean(buffer));
      buffer = "";
    }
    if (running && buffer) {
      partialLine = setTimeout(() => {
        const line = clean(buffer);
        if (line && !marker.startsWith(line) && !line.startsWith(marker)) {
          emit("dos-live", line);
          buffer = "";
        }
      }, 75);
    }
  });
}

main().catch((error) => {
  console.error("Не удалось запустить DOSBox-X. " + error.message);
  process.exit(1);
});
