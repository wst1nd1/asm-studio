import argparse
import codecs
import errno
import json
import os
import platform
import re
import secrets
import selectors
import shutil
import signal
import subprocess
import sys
import tempfile
import threading
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path
from shlex import join
from urllib.parse import parse_qs, urlsplit
from urllib.request import urlopen
from zipfile import ZipFile


ROOT = Path(__file__).resolve().parent
HOST = "127.0.0.1"
MAX_REQUEST = 1024 * 1024
MAX_OUTPUT = 256 * 1024
TARGETS = {
    "arm64": (["--arch", "arm64"], "ARM64 / Clang", "example.asm"),
    "nasm": (["--nasm"], "x86-64 / NASM", "example-x86.asm"),
    "dos": ([], "DOS 16 бит / TASM", "LAB4.ASM"),
}
STATIC = {
    "/": ("index.html", "text/html; charset=utf-8"),
    "/style.css": ("style.css", "text/css; charset=utf-8"),
    "/app.js": ("app.js", "text/javascript; charset=utf-8"),
    "/favicon.svg": ("favicon.svg", "image/svg+xml"),
}


def tasm_resources():
    if shutil.which("node") is None:
        return None
    for extension in sorted(Path.home().glob(".vscode/extensions/xsro.masm-tasm-*"), reverse=True):
        resources = extension / "resources"
        wasm = resources / "node_modules" / "emulators" / "build" / "wasm"
        if (resources / "TASM.jsdos").is_file() and all(
            (wasm / name).is_file() for name in ("emulators.js", "wdosbox-x.js", "wdosbox-x.wasm")
        ):
            return resources
    return None


def dos_job(resources, cwd, source, name, binary, run):
    marker = "ASMSTUDIO" + secrets.token_hex(8).upper()
    batch = [
        "@echo off", f"echo {marker}BEGIN",
        f"TASM {name}.ASM", "if errorlevel 1 goto fail",
        f"TLINK {name}.OBJ", "if errorlevel 1 goto fail",
        f"echo {marker}BUILT",
    ]
    if run:
        batch.extend([f"echo {marker}RUN", f"{name}.EXE > STUDIO.OUT", "if errorlevel 1 goto fail"])
    batch.extend(["echo.", f"echo {marker}OK", "goto done", ":fail", "echo.", f"echo {marker}FAIL", ":done", ""])
    archive = cwd / "job.jsdos"
    with ZipFile(resources / "TASM.jsdos") as original, ZipFile(archive, "w") as out:
        for entry in ("TASM.EXE", "TLINK.EXE", "DPMI16BI.OVL", "RTM.EXE"):
            item = "tasm/" + entry
            out.writestr(item, original.read(item))
        out.writestr(".jsdos/jsdos.json", original.read(".jsdos/jsdos.json"))
        config = original.read(".jsdos/dosbox.conf").split(b"[autoexec]", 1)[0]
        out.writestr(".jsdos/dosbox.conf", config + (
            "[autoexec]\r\n@echo off\r\nmount c .\r\nc:\r\nset PATH=C:\\TASM\r\ncall STUDIO.BAT\r\n"
        ).encode("ascii"))
        out.writestr(name + ".ASM", source)
        out.writestr("STUDIO.BAT", "\r\n".join(batch).encode("ascii"))
    return ["node", str(ROOT / "run-dos.cjs"), str(resources), str(archive), str(binary), name, marker]


class Job:
    def __init__(self, source, filename, target, run, args, dos_resources=None):
        self.id = secrets.token_hex(12)
        self.source = source
        self.filename = filename
        self.target = target
        self.run = run
        self.args = args
        self.dos_resources = dos_resources
        self.dos_name = re.sub(r"[^A-Z0-9_]", "_", Path(filename).stem.upper())[:8] or "SOURCE"
        self.folder = tempfile.TemporaryDirectory(prefix="asm-studio-")
        self.cwd = Path(self.folder.name).resolve()
        self.binary = self.cwd / (self.dos_name + ".EXE" if dos_resources else "program.out")
        self.lock = threading.RLock()
        self.phase = "dos" if dos_resources and run else "build"
        self.process = None
        self.events = []
        self.output_size = 0
        self.exit_code = None
        self.built = False
        self.stopped = False

    def add(self, stream, text):
        if text:
            with self.lock:
                self.events.append([stream, text])

    def pipe_output(self, stream, text):
        text = text.replace(str(self.cwd / "source") + "/", "").replace(str(self.cwd) + "/", "")
        left = MAX_OUTPUT - self.output_size
        if left > 0:
            self.add(stream, text[:left])
            self.output_size += min(len(text), left)
            if self.output_size == MAX_OUTPUT:
                self.add("note", "\n[Достигнут лимит вывода в браузере]\n")

    def execute(self, argv, interactive=False):
        with self.lock:
            if self.stopped:
                return 130
            process = subprocess.Popen(
                argv, cwd=self.cwd, start_new_session=True, bufsize=0,
                stdin=subprocess.PIPE if interactive else subprocess.DEVNULL,
                stdout=subprocess.PIPE, stderr=subprocess.PIPE,
            )
            self.process = process
            if interactive:
                os.set_blocking(process.stdin.fileno(), False)
                self.phase = "run"

        dos_packets = ""
        try:
            with selectors.DefaultSelector() as selector:
                for pipe, name in ((process.stdout, "stdout"), (process.stderr, "stderr")):
                    decoder = codecs.getincrementaldecoder("utf-8")(errors="replace")
                    selector.register(pipe, selectors.EVENT_READ, (name, decoder))
                while selector.get_map():
                    for key, _ in selector.select():
                        name, decoder = key.data
                        chunk = os.read(key.fd, 4096)
                        decoded = decoder.decode(chunk, final=not chunk)
                        if self.dos_resources and name == "stdout":
                            dos_packets += decoded
                            while "\n" in dos_packets:
                                packet, dos_packets = dos_packets.split("\n", 1)
                                self.dos_output(packet)
                            if not chunk and dos_packets:
                                self.dos_output(dos_packets)
                        else:
                            self.pipe_output(name, decoded)
                        if not chunk:
                            selector.unregister(key.fileobj)
            return process.wait()
        finally:
            with self.lock:
                for pipe in (process.stdin, process.stdout, process.stderr):
                    if pipe is not None:
                        pipe.close()
                self.process = None

    def dos_output(self, packet):
        try:
            kind, text = json.loads(packet)
            if kind == "dos-final":
                self.add(kind, text[:MAX_OUTPUT])
            elif kind in ("dos-live", "stdout"):
                self.pipe_output(kind, text)
        except (ValueError, TypeError):
            self.pipe_output("stdout", packet + "\n")

    def work(self):
        code = 1
        try:
            flags, label, _ = TARGETS[self.target]
            self.add("note", f"Сборка {self.filename} · {label}\n")
            if self.dos_resources:
                command = dos_job(self.dos_resources, self.cwd, self.source, self.dos_name, self.binary, self.run)
                code = self.execute(command, interactive=self.run)
                with self.lock:
                    self.built = self.binary.is_file()
            else:
                source_path = self.cwd / "source" / self.filename
                source_path.parent.mkdir()
                source_path.write_text(self.source, encoding="utf-8")
                code = self.execute([str(ROOT / "asmc"), *flags, "-o", str(self.binary), str(source_path)])
                if code == 0:
                    with self.lock:
                        self.built = True
                    if self.run and not self.stopped:
                        self.add("note", "\nЗапуск " + join(["./program.out", *self.args]) + "\n")
                        code = self.execute([str(self.binary), *self.args], interactive=True)
        except (OSError, KeyError) as error:
            self.add("stderr", f"{error}\n")
            code = 1
        finally:
            with self.lock:
                if self.stopped:
                    self.exit_code = 130
                    self.add("note", "\nОстановлено · код 130\n")
                else:
                    self.exit_code = code if code >= 0 else 128 - code
                    label = "Код завершения" if self.run and self.built else "Код завершения сборки"
                    self.add("note", f"\n{label} {self.exit_code}\n")
                self.phase = "done"

    def stop(self):
        with self.lock:
            if self.phase == "done":
                return
            self.stopped = True
            if self.process is not None:
                try:
                    os.killpg(self.process.pid, signal.SIGKILL)
                except ProcessLookupError:
                    pass

    def input(self, value):
        with self.lock:
            if self.phase != "run" or self.process is None or self.process.stdin.closed:
                raise ValueError("Программа не принимает ввод.")
            if value is None:
                if self.dos_resources:
                    raise ValueError("Для остановки программы DOS нажми «Стоп».")
                self.process.stdin.close()
                return
            if self.dos_resources:
                try:
                    data = (value.encode("cp866").hex() + "\n").encode("ascii")
                except UnicodeEncodeError as error:
                    raise ValueError("Этот символ отсутствует в кодировке DOS CP866.") from error
            else:
                data = (value + "\n").encode("utf-8")
            if len(data) > 512:
                limit = 255 if self.dos_resources else 511
                raise ValueError(f"Одна строка ввода должна занимать не более {limit} байт.")
            try:
                os.write(self.process.stdin.fileno(), data)
            except BlockingIOError as error:
                raise ValueError("Программа ещё не прочитала предыдущий ввод.") from error
            except BrokenPipeError as error:
                raise ValueError("Программа закрыла стандартный ввод.") from error

    def snapshot(self, offset):
        with self.lock:
            return {
                "events": self.events[offset:],
                "offset": len(self.events),
                "phase": self.phase,
                "exit": self.exit_code,
                "built": self.built,
                "stopped": self.stopped,
            }

    def is_active(self):
        with self.lock:
            return self.phase != "done"


class Studio(ThreadingHTTPServer):
    def __init__(self, port):
        super().__init__((HOST, port), Handler)
        self.origin = f"http://{HOST}:{self.server_port}"
        self.job_lock = threading.Lock()
        self.job = None
        self.dos_resources = tasm_resources()

    def start(self, data):
        source, filename = data.get("source"), data.get("filename")
        target, run, args = data.get("target"), data.get("run"), data.get("args")
        if not isinstance(source, str) or not source.strip() or "\0" in source:
            raise ValueError("Введи исходный код для сборки.")
        if (not isinstance(filename, str) or not re.fullmatch(r"[^/\\\x00-\x1f\x7f]{1,120}", filename)
                or filename in (".", "..") or len(filename.encode("utf-8")) > 240):
            raise ValueError("Используй имя файла без пути, например main.asm.")
        if not isinstance(target, str) or target not in TARGETS or not isinstance(run, bool):
            raise ValueError("Выбери поддерживаемую архитектуру.")
        if not isinstance(args, list) or len(args) > 64 or any(
            not isinstance(arg, str) or len(arg) > 4096 or "\0" in arg for arg in args
        ):
            raise ValueError("Не удалось прочитать аргументы программы.")
        if target == "dos":
            if not self.dos_resources:
                raise ValueError("Для режима DOS нужны Node.js и расширение MASM/TASM для VS Code.")
            if args:
                raise ValueError("В режиме DOS используй команду run без аргументов.")
        with self.job_lock:
            if self.job and self.job.is_active():
                raise ValueError("Дождись завершения или останови текущую сборку.")
            self.job = Job(source, filename, target, run, args, self.dos_resources if target == "dos" else None)
            job = self.job
            threading.Thread(target=job.work, daemon=True).start()
            return job


class Handler(BaseHTTPRequestHandler):
    def log_message(self, *_):
        pass

    def reply(self, status, body, content_type, headers=None):
        self.send_response(status)
        self.send_header("Content-Type", content_type)
        self.send_header("Content-Length", str(len(body)))
        self.send_header("Cache-Control", "no-store")
        self.send_header("X-Content-Type-Options", "nosniff")
        self.send_header("Cross-Origin-Resource-Policy", "same-origin")
        self.send_header("Content-Security-Policy", "default-src 'self'; object-src 'none'; frame-ancestors 'none'; base-uri 'none'; form-action 'self'")
        for key, value in (headers or {}).items():
            self.send_header(key, value)
        self.end_headers()
        self.wfile.write(body)

    def json(self, status, data):
        self.reply(status, json.dumps(data, ensure_ascii=False).encode("utf-8"), "application/json; charset=utf-8")

    def host_allowed(self):
        return self.headers.get("Host") == f"{HOST}:{self.server.server_port}"

    def do_GET(self):
        if not self.host_allowed():
            return self.json(403, {"error": "Открой приложение по адресу 127.0.0.1."})
        url = urlsplit(self.path)
        if url.path in STATIC:
            name, content_type = STATIC[url.path]
            return self.reply(200, (ROOT / "web" / name).read_bytes(), content_type)
        if url.path == "/api/session":
            job = self.server.job
            active = None
            if job:
                state = job.snapshot(0)
                if state["phase"] != "done":
                    active = {
                        "id": job.id, "phase": state["phase"], "run": job.run,
                        "filename": job.filename, "target": job.target, "source": job.source,
                    }
            return self.json(200, {
                "name": "asm-studio",
                "arch": platform.machine(),
                "nasm": shutil.which("nasm") is not None,
                "dos": self.server.dos_resources is not None,
                "active": active,
                "labs": {
                    str(n): {"name": f"LAB{n}.ASM", "source": (ROOT / f"LAB{n}.ASM").read_text(encoding="utf-8")}
                    for n in (4, 5, 6, 7)
                },
                "examples": {
                    target: {"name": filename, "source": (ROOT / filename).read_text(encoding="utf-8")}
                    for target, (_, _, filename) in TARGETS.items()
                },
            })
        params = parse_qs(url.query)
        job = self.server.job
        if job is None or params.get("id") != [job.id]:
            return self.json(404, {"error": "Эта сборка больше недоступна."})
        if url.path == "/api/job":
            try:
                offset = max(0, int(params.get("offset", ["0"])[0]))
            except ValueError:
                return self.json(400, {"error": "Некорректная позиция вывода."})
            return self.json(200, job.snapshot(offset))
        if url.path == "/api/binary" and job.snapshot(len(job.events))["built"]:
            return self.reply(200, job.binary.read_bytes(), "application/octet-stream", {
                "Content-Disposition": f'attachment; filename="{job.binary.name}"',
            })
        return self.json(404, {"error": "Файл не найден."})

    def do_POST(self):
        if (not self.host_allowed() or self.headers.get("Origin") != self.server.origin
                or self.headers.get("X-ASM-Studio") != "1"):
            return self.json(403, {"error": "Запросы доступны из вкладки ASM Studio."})
        try:
            length = int(self.headers.get("Content-Length", "0"))
            if length < 1 or length > MAX_REQUEST:
                raise ValueError("Размер запроса превышает допустимый.")
            data = json.loads(self.rfile.read(length))
            if not isinstance(data, dict):
                raise ValueError("Запрос должен содержать объект JSON.")
            if self.path == "/api/start":
                return self.json(200, {"id": self.server.start(data).id})
            job = self.server.job
            if job is None or data.get("id") != job.id:
                return self.json(404, {"error": "Эта сборка больше недоступна."})
            if self.path == "/api/stop":
                job.stop()
            elif self.path == "/api/input":
                value = data.get("value")
                if value is not None and not isinstance(value, str):
                    raise ValueError("Введи строку текста.")
                job.input(value)
            else:
                return self.json(404, {"error": "Команда не найдена."})
            return self.json(200, {"ok": True})
        except (ValueError, UnicodeError) as error:
            return self.json(400, {"error": str(error)})


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--port", type=int, default=8765)
    parser.add_argument("--open", action="store_true")
    options = parser.parse_args()
    if sys.platform != "darwin":
        parser.error("Это приложение собирает ассемблер для macOS.")
    os.environ["PATH"] = "/opt/homebrew/bin:/usr/local/bin:" + os.environ.get("PATH", "")

    try:
        server = Studio(options.port)
    except OSError as error:
        if error.errno != errno.EADDRINUSE:
            raise
        url = f"http://{HOST}:{options.port}"
        try:
            with urlopen(url + "/api/session", timeout=1) as response:
                existing = json.load(response).get("name") == "asm-studio"
        except (OSError, ValueError, AttributeError):
            existing = False
        if not existing:
            parser.error(f"Порт {options.port} занят. Запусти с параметром --port 8766.")
        print(f"ASM Studio уже работает: {url}", flush=True)
        if options.open:
            subprocess.run(["/usr/bin/open", url], check=False)
        return

    print(f"ASM Studio · {server.origin}\nДля остановки нажми Ctrl+C.", flush=True)
    if options.open:
        subprocess.run(["/usr/bin/open", server.origin], check=False)

    def interrupt(_signum, _frame):
        raise KeyboardInterrupt

    signal.signal(signal.SIGHUP, interrupt)
    signal.signal(signal.SIGTERM, interrupt)
    try:
        server.serve_forever()
    except KeyboardInterrupt:
        pass
    finally:
        if server.job:
            server.job.stop()
        server.server_close()


if __name__ == "__main__":
    main()
