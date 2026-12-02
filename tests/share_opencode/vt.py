"""A pty, a small terminal emulator and a fake model: enough to run opencode's TUI,
read what it draws, and read what it sends to a model.

Written for tests/share_opencode/run.py and used by nothing else; see the header
of tests/test_share_opencode.sh for why this exists at all.

There are no threads here. A process that forks while it has threads can deadlock
in the child, and the pty is forked more than once (the TUI is restarted), so the
screen is fed by pump(), which reads whatever the pty has and is called from every
wait. The fake model is a process of its own for the same reason, and it ends when
the one that started it does.

The emulator knows what opentui draws with and nothing more: cursor movement,
erasing, and printing. Colours and modes are read and dropped, and a few of the
questions a TUI asks of its terminal are answered, so that it does not wait for
answers that are not coming.
"""
import codecs
import fcntl
import json
import os
import pty
import select
import signal
import struct
import sys
import termios
import time
import unicodedata


class Screen:
    def __init__(self, rows, cols):
        self.rows, self.cols = rows, cols
        self.grid = [[" "] * cols for _ in range(rows)]
        self.r = self.c = 0
        self.saved = (0, 0)
        self.state = "n"
        self.buf = ""
        self.osc_esc = False

    def clear(self):
        self.grid = [[" "] * self.cols for _ in range(self.rows)]

    def text(self):
        return ["".join(row).rstrip() for row in self.grid]

    def put(self, ch):
        if self.c >= self.cols:
            self.c = 0
            self.r = min(self.r + 1, self.rows - 1)
        if unicodedata.combining(ch):
            return
        width = 2 if unicodedata.east_asian_width(ch) in ("W", "F") else 1
        self.grid[self.r][self.c] = ch
        if width == 2 and self.c + 1 < self.cols:
            self.grid[self.r][self.c + 1] = ""
        self.c += width

    def feed(self, data):
        for ch in data:
            self._one(ch)

    def _one(self, ch):
        s = self.state
        if s == "n":
            if ch == "\x1b":
                self.state = "e"
            elif ch == "\r":
                self.c = 0
            elif ch == "\n":
                self.r = min(self.r + 1, self.rows - 1)
            elif ch == "\b":
                self.c = max(0, self.c - 1)
            elif ch == "\t":
                self.c = min(self.cols - 1, (self.c // 8 + 1) * 8)
            elif ch >= " " and ch != "\x7f":
                self.put(ch)
        elif s == "e":
            if ch == "[":
                self.state, self.buf = "c", ""
            elif ch in "]P_^X":
                self.state, self.osc_esc = "o", False
            elif ch == "7":
                self.saved = (self.r, self.c)
                self.state = "n"
            elif ch == "8":
                self.r, self.c = self.saved
                self.state = "n"
            elif ch == "M":
                self.r = max(0, self.r - 1)
                self.state = "n"
            elif ch in "()*+#":
                self.state = "x"
            else:
                self.state = "n"
        elif s == "x":
            self.state = "n"
        elif s == "o":
            if ch == "\x07" or (self.osc_esc and ch == "\\"):
                self.state = "n"
            self.osc_esc = ch == "\x1b"
        elif s == "c":
            if "@" <= ch <= "~":
                self.csi(self.buf, ch)
                self.state = "n"
            else:
                self.buf += ch

    def csi(self, params, final):
        if params[:1] in ("?", ">", "<", "=") or "$" in params or " " in params:
            if params == "?1049" and final in "hl":
                self.clear()
                self.r = self.c = 0
            return
        nums = [int(p) if p.isdigit() else 0 for p in params.replace(":", ";").split(";") if p != ""]

        def n(i, default=1):
            return nums[i] if i < len(nums) and nums[i] else default

        if final in "Hf":
            self.r, self.c = min(self.rows - 1, n(0) - 1), min(self.cols - 1, n(1) - 1)
        elif final == "A":
            self.r = max(0, self.r - n(0))
        elif final == "B":
            self.r = min(self.rows - 1, self.r + n(0))
        elif final == "C":
            self.c = min(self.cols - 1, self.c + n(0))
        elif final == "D":
            self.c = max(0, self.c - n(0))
        elif final == "E":
            self.r, self.c = min(self.rows - 1, self.r + n(0)), 0
        elif final == "F":
            self.r, self.c = max(0, self.r - n(0)), 0
        elif final == "G":
            self.c = min(self.cols - 1, n(0) - 1)
        elif final == "d":
            self.r = min(self.rows - 1, n(0) - 1)
        elif final == "J":
            mode = n(0, 0)
            if mode in (2, 3):
                self.clear()
            elif mode == 0:
                for c in range(self.c, self.cols):
                    self.grid[self.r][c] = " "
                for r in range(self.r + 1, self.rows):
                    self.grid[r] = [" "] * self.cols
            elif mode == 1:
                for c in range(0, self.c + 1):
                    self.grid[self.r][c] = " "
                for r in range(0, self.r):
                    self.grid[r] = [" "] * self.cols
        elif final == "K":
            lo, hi = {0: (self.c, self.cols), 1: (0, self.c + 1), 2: (0, self.cols)}.get(n(0, 0), (0, 0))
            for c in range(lo, hi):
                self.grid[self.r][c] = " "
        elif final == "X":
            for c in range(self.c, min(self.cols, self.c + n(0))):
                self.grid[self.r][c] = " "
        elif final == "P":
            row, k = self.grid[self.r], n(0)
            self.grid[self.r] = row[:self.c] + row[self.c + k:] + [" "] * k
        elif final == "@":
            row, k = self.grid[self.r], n(0)
            self.grid[self.r] = (row[:self.c] + [" "] * k + row[self.c:])[:self.cols]
        elif final == "s":
            self.saved = (self.r, self.c)
        elif final == "u" and not params:
            self.r, self.c = self.saved


class Terminal:
    """A program on a pty, with a screen to read."""

    def __init__(self, argv, env, cwd, rows=40, cols=140):
        self.screen = Screen(rows, cols)
        self.decoder = codecs.getincrementaldecoder("utf-8")("replace")
        pid, fd = pty.fork()
        if pid == 0:
            try:
                os.chdir(cwd)
                os.execvpe(argv[0], argv, env)
            finally:
                os._exit(127)
        self.pid, self.fd = pid, fd
        fcntl.ioctl(fd, termios.TIOCSWINSZ, struct.pack("HHHH", rows, cols, 0, 0))
        self.open = True

    def _answer(self, chunk):
        if b"\x1b[c" in chunk or b"\x1b[0c" in chunk:
            os.write(self.fd, b"\x1b[?62;c")
        if b"\x1b[>0q" in chunk or b"\x1b[>q" in chunk:
            os.write(self.fd, b"\x1bP>|vt 1.0\x1b\\")
        if b"\x1b[6n" in chunk:
            os.write(self.fd, b"\x1b[1;1R")
        if b"\x1b[?u" in chunk:
            os.write(self.fd, b"\x1b[?0u")

    def pump(self, seconds=0.05):
        """Read what the program has drawn, waiting up to `seconds` for it."""
        end = time.time() + seconds
        while self.open:
            left = max(0.0, end - time.time())
            try:
                ready, _, _ = select.select([self.fd], [], [], left)
                if not ready:
                    return
                chunk = os.read(self.fd, 65536)
            except OSError:
                chunk = b""
            if not chunk:
                self.open = False
                return
            self._answer(chunk)
            self.screen.feed(self.decoder.decode(chunk))
            if time.time() >= end:
                return

    @property
    def alive(self):
        self.pump(0)
        try:
            done, _ = os.waitpid(self.pid, os.WNOHANG)
        except ChildProcessError:
            return False
        return done == 0

    def send(self, text):
        os.write(self.fd, text.encode() if isinstance(text, str) else text)

    def lines(self):
        self.pump(0)
        return self.screen.text()

    def show(self):
        return "\n".join(self.lines()).rstrip()

    def contains(self, needle):
        return any(needle in line for line in self.lines())

    def wait_for(self, needle, timeout=20):
        end = time.time() + timeout
        while time.time() < end:
            if self.contains(needle):
                return True
            self.pump(0.05)
        return self.contains(needle)

    def wait_gone(self, needle, timeout=20):
        end = time.time() + timeout
        while time.time() < end:
            if not self.contains(needle):
                return True
            self.pump(0.05)
        return not self.contains(needle)

    def stop(self):
        """End the program and wait for it. By pid, and only its own."""
        try:
            os.kill(self.pid, signal.SIGTERM)
        except ProcessLookupError:
            pass
        for _ in range(60):
            self.pump(0.05)
            try:
                done, _ = os.waitpid(self.pid, os.WNOHANG)
            except ChildProcessError:
                break
            if done:
                break
        else:
            try:
                os.kill(self.pid, signal.SIGKILL)
                os.waitpid(self.pid, 0)
            except (ProcessLookupError, ChildProcessError):
                pass
        self.open = False
        try:
            os.close(self.fd)
        except OSError:
            pass


# ---------------------------------------------------------------------------
# The fake model: `python3 vt.py model LOGFILE` is the server, and FakeModel is
# how a test starts one.

def serve(log):
    import threading
    from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer

    class Handler(BaseHTTPRequestHandler):
        protocol_version = "HTTP/1.1"

        def log_message(self, *args):
            pass

        def _json(self, code, value):
            body = json.dumps(value).encode()
            self.send_response(code)
            self.send_header("Content-Type", "application/json")
            self.send_header("Content-Length", str(len(body)))
            self.end_headers()
            self.wfile.write(body)

        def _note(self, entry):
            with open(log, "a") as f:
                f.write(json.dumps(entry) + "\n")

        def do_GET(self):
            self._note({"path": self.path, "method": "GET"})
            self._json(200, {"object": "list", "data": [{"id": "echo", "object": "model"}]})

        def do_POST(self):
            raw = self.rfile.read(int(self.headers.get("content-length", 0)))
            try:
                body = json.loads(raw or b"{}")
            except ValueError:
                body = {"unparsed": raw.decode("utf-8", "replace")}
            self._note({"path": self.path, "method": "POST", "body": body})
            # An agent that takes its time: a request that carries tools is the
            # agent's (the title and the like carry none), and is held for as many
            # seconds as the file named LOG.slow says, while it exists.
            if body.get("tools") and os.path.exists(log + ".slow"):
                try:
                    time.sleep(float(open(log + ".slow").read() or 0))
                except ValueError:
                    pass
            usage = {"prompt_tokens": 10, "completion_tokens": 1, "total_tokens": 11}
            head = {"id": "c1", "object": "chat.completion.chunk", "created": 0, "model": "echo"}
            if body.get("stream"):
                self.send_response(200)
                self.send_header("Content-Type", "text/event-stream")
                self.send_header("Cache-Control", "no-cache")
                self.send_header("Connection", "close")
                self.end_headers()
                parts = (
                    dict(head, choices=[{"index": 0, "delta": {"role": "assistant", "content": "ok"}, "finish_reason": None}]),
                    dict(head, choices=[{"index": 0, "delta": {}, "finish_reason": "stop"}], usage=usage),
                )
                for part in parts:
                    self.wfile.write(b"data: " + json.dumps(part).encode() + b"\n\n")
                    self.wfile.flush()
                self.wfile.write(b"data: [DONE]\n\n")
                self.wfile.flush()
                self.close_connection = True
            else:
                self._json(200, {"id": "c1", "object": "chat.completion", "created": 0, "model": "echo",
                                 "choices": [{"index": 0, "message": {"role": "assistant", "content": "ok"}, "finish_reason": "stop"}],
                                 "usage": usage})

    server = ThreadingHTTPServer(("127.0.0.1", 0), Handler)
    print(server.server_address[1], flush=True)

    # Ends with whoever started it, so a test that dies does not leave it serving.
    parent = os.getppid()

    def watch():
        while os.getppid() == parent:
            time.sleep(1)
        os._exit(0)

    threading.Thread(target=watch, daemon=True).start()
    server.serve_forever()


class FakeModel:
    """An OpenAI-compatible chat endpoint, in a process of its own, that answers
    "ok" to everything and writes down what it was asked."""

    def __init__(self, log):
        import subprocess
        self.log = log
        open(log, "w").close()
        self.proc = subprocess.Popen([sys.executable, os.path.abspath(__file__), "model", log],
                                     stdout=subprocess.PIPE, text=True)
        self.port = int(self.proc.stdout.readline())
        self.pid = self.proc.pid

    def requests(self):
        out = []
        with open(self.log) as f:
            for line in f:
                try:
                    out.append(json.loads(line))
                except ValueError:
                    pass
        return out

    def chats(self):
        return [r for r in self.requests() if r["method"] == "POST" and "chat/completions" in r["path"]]

    def stop(self):
        self.proc.terminate()
        try:
            self.proc.wait(5)
        except Exception:
            self.proc.kill()
            self.proc.wait()
        self.proc.stdout.close()


if __name__ == "__main__" and len(sys.argv) == 3 and sys.argv[1] == "model":
    serve(sys.argv[2])
