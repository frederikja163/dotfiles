"""opencode's TUI against this config's real ide.share, end to end.

Driven by tests/test_share_opencode.sh, which says what this is for and what it
needs. The environment it is given:

    E2E_ROOT   an empty directory to work in; everything this makes is under it
    E2E_REPO   the repository, whose neovim/ is copied as the editor's config
    NVIM       an nvim binary that starts under an XDG tree of its own
"""
import glob
import json
import os
import shutil
import signal
import socket
import subprocess
import sys
import time

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from vt import FakeModel, Terminal

ROOT = os.environ["E2E_ROOT"]
REPO = os.environ["E2E_REPO"]
NVIM = os.environ["NVIM"]

passed = failed = 0


def check(label, got, want):
    global passed, failed
    if got == want:
        passed += 1
        print(f"  ok   {label:<68} {show(got)}")
    else:
        failed += 1
        print(f"  FAIL {label:<68} got {show(got)} want {show(want)}")


def show(value):
    text = value if isinstance(value, str) else json.dumps(value, ensure_ascii=False)
    text = text.replace("\n", "\\n")
    return text if len(text) < 90 else text[:87] + "..."


def section(title):
    print(f"scenario: {title}")


def descendants(roots):
    parents = {}
    for path in glob.glob("/proc/[0-9]*/stat"):
        try:
            with open(path) as f:
                stat = f.read()
            pid = int(path.split("/")[2])
            parents[pid] = int(stat.rsplit(")", 1)[1].split()[1])
        except (OSError, ValueError, IndexError):
            continue
    found, frontier = set(), list(roots)
    while frontier:
        parent = frontier.pop()
        for pid, ppid in parents.items():
            if ppid == parent and pid not in found:
                found.add(pid)
                frontier.append(pid)
    return found


def alive(pid):
    try:
        os.kill(pid, 0)
    except ProcessLookupError:
        return False
    except PermissionError:
        return True
    try:
        with open(f"/proc/{pid}/stat") as f:
            return f.read().rsplit(")", 1)[1].split()[0] != "Z"
    except OSError:
        return False


class World:
    """An nvim running the real config, a TUI, and a fake model, in a tree of their own."""

    def __init__(self):
        for d in ("home", "config", "data", "state", "cache", "project", "nv/config",
                  "nv/data/nvim/site/pack/core", "nv/state", "nv/cache"):
            os.makedirs(f"{ROOT}/{d}", exist_ok=True)
        self.project = os.path.realpath(f"{ROOT}/project")
        with open(f"{self.project}/a.txt", "w") as f:
            f.write("hello world\nsecond line\nthird line\nlast line\n")
        with open(f"{self.project}/b.txt", "w") as f:
            f.write("bee one\nbee two\n")
        with open(f"{ROOT}/models.json", "w") as f:
            f.write("{}")

        # A copy, as tests/test_nvim.sh does: vim.pack writes its lockfile beside
        # init.lua, and through a link that would be this repository's.
        shutil.copytree(f"{REPO}/neovim", f"{ROOT}/nv/config/nvim")
        site = os.path.expanduser("~/.local/share/nvim/site")
        shutil.copytree(f"{site}/pack/core/opt", f"{ROOT}/nv/data/nvim/site/pack/core/opt")
        for extra in ("parser", "queries"):
            if os.path.isdir(f"{site}/{extra}"):
                shutil.copytree(f"{site}/{extra}", f"{ROOT}/nv/data/nvim/site/{extra}")

        with socket.socket() as s:
            s.bind(("127.0.0.1", 0))
            self.port = s.getsockname()[1]

        base = {"PATH": os.environ["PATH"], "LANG": "C.UTF-8", "TERM": "xterm-256color",
                "GIT_CONFIG_GLOBAL": "/dev/null", "GIT_CONFIG_SYSTEM": "/dev/null"}
        self.nvim_env = dict(base, HOME=f"{ROOT}/home", XDG_CONFIG_HOME=f"{ROOT}/nv/config",
                             XDG_DATA_HOME=f"{ROOT}/nv/data", XDG_STATE_HOME=f"{ROOT}/nv/state",
                             XDG_CACHE_HOME=f"{ROOT}/nv/cache")
        self.sock = f"{ROOT}/nvim.sock"
        self.nvim = None

        self.model = FakeModel(f"{ROOT}/model.log")
        config = {
            "autoupdate": False, "model": "fake/echo",
            "providers": {"fake": {
                "name": "Fake", "env": ["FAKE_API_KEY"],
                "package": "@opencode/ai/providers/openai-compatible",
                "settings": {"baseURL": f"http://127.0.0.1:{self.model.port}/v1"},
                "models": {"echo": {"name": "Echo"}},
            }},
        }
        # Nothing from outside: no catalog, no update check, no free models, and
        # any other connection refused by a proxy that is not there.
        os.makedirs(f"{ROOT}/runtime", mode=0o700, exist_ok=True)
        self.tui_env = dict(
            base, HOME=f"{ROOT}/home", XDG_CONFIG_HOME=f"{ROOT}/config", XDG_DATA_HOME=f"{ROOT}/data",
            XDG_STATE_HOME=f"{ROOT}/state", XDG_CACHE_HOME=f"{ROOT}/cache", COLORTERM="truecolor",
            FAKE_API_KEY="x", OPENCODE_DISABLE_AUTOUPDATE="1", OPENCODE_DISABLE_MODELS_FETCH="1",
            OPENCODE_MODELS_PATH=f"{ROOT}/models.json", OPENCODE_DISABLE_FILEWATCHER="1",
            OPENCODE_DISABLE_CLAUDE_CODE="1", OPENCODE_DISABLE_FREE_MODELS="1",
            OPENCODE_CONFIG_CONTENT=json.dumps(config), OPENCODE_EDITOR_SSE_PORT=str(self.port),
            XDG_RUNTIME_DIR=f"{ROOT}/runtime",
            HTTP_PROXY="http://127.0.0.1:9", HTTPS_PROXY="http://127.0.0.1:9", NO_PROXY="127.0.0.1,localhost",
            http_proxy="http://127.0.0.1:9", https_proxy="http://127.0.0.1:9", no_proxy="127.0.0.1,localhost",
        )
        self.term = None

    def settle(self, seconds):
        if self.term:
            self.term.pump(seconds)
        else:
            time.sleep(seconds)

    # -- nvim
    def start_nvim(self, name):
        if os.path.exists(self.sock):
            os.remove(self.sock)
        self.nvim = subprocess.Popen(
            [NVIM, "--headless", "--listen", self.sock, "-i", "NONE", f"{self.project}/{name}"],
            env=self.nvim_env, cwd=self.project, stdout=open(f"{ROOT}/nvim.out", "w"), stderr=subprocess.STDOUT)
        # The socket is there long before the config has loaded; VimEnter is the
        # point at which everything init.lua does is done.
        for _ in range(300):
            if os.path.exists(self.sock) and self.expr("v:vim_did_enter") == "1":
                return
            time.sleep(0.1)
        raise RuntimeError("nvim did not start: " + open(f"{ROOT}/nvim.out").read())

    def remote(self, *args):
        return subprocess.run([NVIM, "--server", self.sock, *args], env=self.nvim_env,
                              capture_output=True, text=True, timeout=30)

    def expr(self, e):
        return self.remote("--remote-expr", e).stdout.strip()

    def lua(self, code):
        return self.expr('luaeval("' + code.replace("\\", "\\\\").replace('"', '\\"') + '")')

    def keys(self, k, settle=0.35):
        self.remote("--remote-send", k)
        self.settle(settle)

    def serve(self):
        # What the compositor's answer would be: this port, from a program that
        # echoes it. A real desktop's port is never used here.
        self.lua("(function() local s = require('ide.share'); s.options.force = true; "
                 f"s.options.command = {{'echo', '{self.port}'}}; s.refresh(); return 1 end)()")
        for _ in range(100):
            if self.lua("require('ide.share').status().listening and 1 or 0") == "1":
                return
            time.sleep(0.1)
        raise RuntimeError("ide.share did not start listening: " + self.lua("vim.inspect(require('ide.share').status())")
                           + " failed modules: " + self.lua("vim.inspect(vim.g.ide_failed)"))

    # -- the TUI
    def start_tui(self):
        self.term = Terminal(["opencode", "--standalone", self.project], self.tui_env, self.project)
        return self.term.wait_for("Ask anything", 60)

    def footer(self):
        # The row with the key hints: on the home screen it says "agents", in a
        # session it does not, and the file is on it either way.
        for line in reversed(self.term.lines()):
            if "ctrl+p commands" in line:
                return line
        return ""

    def footer_has(self, text, timeout=30):
        end = time.time() + timeout
        while time.time() < end:
            if text in self.footer():
                return True
            self.term.pump(0.05)
        return text in self.footer()

    def prompt_box(self):
        return "\n".join(line.split("┃", 1)[1].strip() for line in self.term.lines() if "┃" in line)

    def submit(self, text, timeout=45):
        """Type a prompt and send it. The user messages of the request that carried
        it, or None if none did. Only requests made after this call are looked at,
        and the prompt is looked for inside the last message and not at its start:
        a reference puts its own text before what was typed."""
        seen = len(self.model.chats())
        self.term.send(text)
        self.term.pump(0.3)
        self.term.send("\r")
        end = time.time() + timeout
        while time.time() < end:
            for chat in reversed(self.model.chats()[seen:]):
                texts = user_texts(chat)
                if texts and text in texts[-1]:
                    self.term.pump(0.6)
                    return texts
            self.term.pump(0.1)
        return None

    def stop(self):
        if self.term:
            self.term.stop()
        self.model.stop()
        if self.nvim and self.nvim.poll() is None:
            self.nvim.terminate()
            try:
                self.nvim.wait(5)
            except subprocess.TimeoutExpired:
                self.nvim.kill()
                self.nvim.wait()


def user_texts(chat):
    out = []
    for m in chat["body"].get("messages", []):
        if m.get("role") != "user":
            continue
        content = m.get("content")
        if isinstance(content, str):
            out.append(content)
        elif isinstance(content, list):
            out.extend(p["text"] for p in content if isinstance(p, dict) and "text" in p)
    return out


def notes(texts):
    return [t for t in texts if t.startswith("<system-update>")]


def newest_note(texts):
    found = notes(texts or [])
    return found[-1] if found else ""


def opened(path):
    return (f'<system-update>Note: The user opened the file "{path}". '
            "This may or may not be relevant to the current task.</system-update>\n")


def main():
    world = World()
    started = set()

    def remember():
        pids = {world.model.pid}
        if world.nvim:
            pids.add(world.nvim.pid)
        if world.term:
            pids.add(world.term.pid)
        started.update(pids)
        started.update(descendants(pids))

    a, b = f"{world.project}/a.txt", f"{world.project}/b.txt"
    try:
        section("opencode is started first, and the editor serves after it")
        check("the TUI starts, with nothing to follow yet", world.start_tui(), True)
        check("and shows no file", "a.txt" in world.footer(), False)
        world.start_nvim("a.txt")
        world.serve()
        remember()
        # opencode asks again at growing intervals (one second, two, four, eight,
        # then ten), so this is the longest it can take and not how long it does.
        check("it finds the editor, and the footer names the file", world.footer_has("a.txt", 40), True)

        section("a selection, and what the model is told of it")
        world.keys("ggjVj")
        check("two lines selected: the footer says which", world.footer_has("a.txt#2-3", 10), True)
        texts = world.submit("one")
        check("a prompt went to the model", texts is not None, True)
        sent = notes(texts or [])
        check("with one note before it", len(sent), 1)
        check("saying lines 2 to 3, of this file, with exactly their text",
              sent[0] if sent else "",
              f'<system-update>Note: The user selected #2-3 from "{a}". ```second line\nthird line```\n\n'
              " This may or may not be relevant to the current task.</system-update>\n")
        before = len(notes(world.submit("two") or []))
        check("the same selection and a second prompt: the note is not sent again", before, 1)

        section("the selection changes")
        world.keys("<Esc>")
        world.keys("ggVjj")
        check("three lines: the footer follows", world.footer_has("a.txt#1-3", 10), True)
        texts = world.submit("three")
        check("the model is told the new range and its lines",
              "selected #1-3" in newest_note(texts) and "```hello world\nsecond line\nthird line```" in newest_note(texts), True)
        check("and it is a second note, not the first one again", len(notes(texts or [])), 2)

        section("Visual mode is left")
        world.keys("<Esc>")
        check("the footer goes back to the file alone", world.footer_has("a.txt", 10) and "a.txt#" not in world.footer(), True)
        texts = world.submit("four")
        check("the model is told the file is open, and given no text of it", newest_note(texts), opened(a))

        section("another file")
        world.keys(":edit b.txt<CR>")
        check("the footer names it", world.footer_has("b.txt", 10), True)
        texts = world.submit("five")
        check("and the model is told it is the one open", newest_note(texts), opened(b))

        section("<leader>r: a reference to lines")
        world.keys("ggVj")
        world.keys("<Space>r", 0.8)
        check("the prompt has the reference in it, where the cursor was", "@b.txt#1-2" in world.prompt_box(), True)
        check("and Visual mode is over in the editor", world.expr("mode()"), "n")
        texts = world.submit("six")
        check("the model gets the reference, and the lines it stands for, and only those",
              (texts or [""])[-1], "@b.txt#1-2 six\n\nAttached file: b.txt#1-2\n\nbee one\nbee two")

        section("the editor goes away without a word, and comes back")
        world.nvim.kill()
        world.nvim.wait()
        world.settle(2)
        check("the TUI is still running", world.term.alive, True)
        texts = world.submit("seven")
        check("and a prompt still goes through", texts is not None, True)
        world.start_nvim("a.txt")
        world.serve()
        remember()
        check("it finds the new editor, and the footer follows", world.footer_has("a.txt", 40), True)
        texts = world.submit("eight")
        check("and is told which file is open now", newest_note(texts), opened(a))

        section(":Toggle share off and on")
        world.keys(":Toggle share off<CR>", 1.0)
        check("off: the editor is no longer serving", world.lua("require('ide.share').status().listening and 1 or 0"), "0")
        count = len(notes(texts or []))
        world.keys(":edit b.txt<CR>", 1.5)
        check("off: opening another file does not reach opencode", "b.txt" in world.footer(), False)
        texts = world.submit("nine")
        check("off: and the model hears nothing of it", len(notes(texts or [])), count)
        world.keys(":Toggle share on<CR>")
        check("on: the footer names the file that is open now", world.footer_has("b.txt", 40), True)

        remember()
        world.stop()
        section("nothing is left running")
        for _ in range(40):
            left = sorted(pid for pid in started if alive(pid))
            if not left:
                break
            time.sleep(0.25)
        check("every process the test started is gone", left, [])
    finally:
        world.stop()
        for pid in sorted(started):
            if alive(pid):
                try:
                    os.kill(pid, signal.SIGKILL)
                except ProcessLookupError:
                    pass

    print()
    print(f"{passed} passed, {failed} failed")
    return 0 if failed == 0 else 1


if __name__ == "__main__":
    sys.exit(main())
