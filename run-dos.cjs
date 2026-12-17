"use strict";

const fs = require("node:fs");
const path = require("node:path");
const vm = require("node:vm");

const [resources, archive, binary, dosName, marker] = process.argv.slice(2);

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
  const { platform, getEmulators } = load(Number(entry[1]));
  platform.set({ node_require: require });
  return getEmulators(wasm);
}

async function main() {
  const timeout = setTimeout(() => {
    console.error("DOS-задача не завершилась за 60 секунд.");
    process.exit(124);
  }, 60_000);
  const emulator = await installedEmulators().dosboxXNode(new Uint8Array(fs.readFileSync(archive)));
  let buffer = "";
  let displaying = false;
  let built = false;
  let finished = false;

  async function finish(code) {
    finished = true;
    let exit = code;
    try {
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
    buffer += text;
    for (let end = buffer.indexOf("\n"); end >= 0; end = buffer.indexOf("\n")) {
      const line = buffer.slice(0, end).replace(/\x1b\[[0-?]*[ -/]*[@-~]/g, "").replace(/\r/g, "");
      buffer = buffer.slice(end + 1);
      if (line === marker + "BEGIN") displaying = true;
      else if (line === marker + "BUILT") built = true;
      else if (line === marker + "RUN") process.stdout.write("\nЗапуск " + dosName + ".EXE в DOS\n");
      else if (line === marker + "OK" || line === marker + "FAIL") {
        void finish(line.endsWith("OK") ? 0 : 1);
        return;
      } else if (displaying) process.stdout.write(line + "\n");
    }
    if (buffer.length > 4096) {
      if (displaying) process.stdout.write(buffer);
      buffer = "";
    }
  });
}

main().catch((error) => {
  console.error("Не удалось запустить DOSBox-X. " + error.message);
  process.exit(1);
});
