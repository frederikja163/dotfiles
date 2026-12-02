"""The terminal-commands link, end to end: a real interactive zsh with the hook,
opencode's real TUI with the plugin, and a fake model that writes down what it is
sent. Driven by tests/test_terminal_log_opencode.sh, which says what it is for.

Environment: E2E_ROOT, E2E_REPO and NVIM as for run.py (it shares its World).
"""
import os
import re
import shutil
import subprocess
import sys
import time

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import run
from run import ROOT, REPO, World, check, section, user_texts
from vt import Terminal

RAN = "The user ran these commands in the terminal on this desktop"


def ran_notes(texts):
    return [t for t in (texts or []) if t.startswith(RAN)]


# A request carries the whole conversation, so the notes in it are every note sent
# so far; what a prompt brought is what is beyond the ones the last request had.
_seen = 0


def new_notes(texts):
    global _seen
    found = ran_notes(texts)
    fresh = found[_seen:]
    _seen = max(_seen, len(found))
    return fresh


def commands(notes):
    return [l for l in "\n".join(notes).split("\n") if l.startswith("$")]


def main():
    world = World()
    log = f"{ROOT}/runtime/dotfiles-terminal-{world.port}.log"
    started = set()
    shell = None

    plugins = f"{ROOT}/config/opencode/plugins"
    os.makedirs(plugins, exist_ok=True)
    shutil.copytree(f"{REPO}/opencode/plugins/terminal-log", f"{plugins}/terminal-log")

    def prompt_number():
        # The prompt carries the history number (PS1 below), which goes up with
        # every line entered: a prompt is a *new* one when its number is higher, and
        # "READY>" alone would match the one still on screen from before.
        for text in reversed(shell.lines()):
            m = re.search(r"READY(\d+)>", text)
            if m:
                return int(m.group(1))
        return 0

    def type_in_shell(*lines, wait=0.4):
        for line in lines:
            n = prompt_number()
            shell.send(line + "\r")
            end = time.time() + 20
            while time.time() < end and prompt_number() <= n:
                shell.pump(0.05)
            shell.pump(wait)

    def settle(seconds=3.5):
        # The plugin polls every second and sends once nothing has been typed
        # for a second and a half.
        end = time.time() + seconds
        while time.time() < end:
            world.term.pump(0.1)

    try:
        section("the log file is the one both sides compute")
        lua = subprocess.run(
            ["lua5.4", "-e",
             f'package.path = "{REPO}/hypr/?.lua;" .. package.path; '
             'package.loaded.quake = { desktop_of = function() end }; '
             'print(require("pairing").log_path(7))'],
            capture_output=True, text=True, env={"PATH": os.environ["PATH"], "XDG_RUNTIME_DIR": f"{ROOT}/runtime"})
        check("hypr/pairing.lua names the file the plugin's own logPath does for that port (format.test.ts)",
              lua.stdout.strip(), f"{ROOT}/runtime/dotfiles-terminal-27107.log")

        section("a shell is started the way a quake terminal is")
        shell = Terminal(["zsh", "-f", "-i"], {
            "PATH": os.environ["PATH"], "HOME": f"{ROOT}/home", "TERM": "dumb", "PS1": "READY%h> ", "LANG": "C.UTF-8",
            "DOTFILES_TERMINAL_LOG": log,
        }, world.project)
        check("it has a prompt", shell.wait_for("READY1>", 15), True)
        type_in_shell("setopt hist_ignore_space")

        section("the TUI starts with the plugin, and a session exists")
        check("the TUI is up", world.start_tui(), True)
        started.add(world.term.pid)
        texts = world.submit("hello")
        check("a first prompt is answered, so there is a session to tell", texts is not None, True)

        section("commands typed in the terminal reach the model with the next prompt")
        # The commands typed before the hook is loaded must not be there.
        type_in_shell("echo before-the-hook")
        check("nothing was written before the hook was loaded", os.path.exists(log), False)
        type_in_shell("source " + f"{REPO}/zsh/terminal-log.zsh")
        # The slow one is first, so the burst stays one: a command that finishes more than
        # the settle time after the last is another note, which is as it should be.
        type_in_shell("sleep 1.2", "echo hi", "false", " echo hidden", "cd /tmp", "ls", "echo token=abc", "cd " + world.project)
        check("the shell wrote its commands", os.path.exists(log) and open(log).read().count("\n"), 3)
        settle()
        check("the plugin put a line in the transcript, not asking the agent anything",
              world.term.wait_for("Terminal: sleep 1.2; echo hi; false", 15), True)
        # Given a moment: a turn that was started would have asked the model by now.
        world.term.pump(2.5)
        check("and that started no turn", len([c for c in world.model.chats() if c["body"].get("tools")]), 1)
        texts = world.submit("what did I run")
        sent = new_notes(texts)
        check("the next prompt carries one note of the commands", len(sent), 1)
        body = sent[0] if sent else ""
        check("with the ones that were run, in order, and what is worth saying about them",
              [l for l in body.split("\n") if l.startswith("$")],
              ["$ sleep 1.2   (1.2s)", "$ echo hi", "$ false   (exit 1)"])
        check("grouped under the directory they ran in", f"in {world.project.replace(os.path.expanduser('~'), '~')}:" in body
              or f"in {world.project}:" in body, True)
        check("never the one with a leading space, the secret, or the cd and ls",
              any(w in body for w in ("hidden", "token", "cd /tmp", "$ ls")), False)
        check("and it says it is context and not a request", "context, not a request" in body, True)
        check("the note is before the prompt it came with", (texts or [""])[-1], "what did I run")

        section("once")
        texts = world.submit("and again")
        check("the same commands are not sent a second time", len(new_notes(texts)), 0)

        section("an agent that is still working is not interrupted")
        open(f"{ROOT}/model.log.slow", "w").write("9")
        world.term.send("slow one")
        world.term.pump(0.3)
        world.term.send("\r")
        world.term.pump(1.5)
        type_in_shell("echo during-the-turn")
        settle(4)
        check("while it runs the transcript has no new line", world.term.contains("Terminal: echo during-the-turn"), False)
        check("and the model has been asked once for it", len([c for c in world.model.chats() if c["body"].get("tools")]), 4)
        os.remove(f"{ROOT}/model.log.slow")
        check("when it has finished, the line is there", world.term.wait_for("Terminal: echo during-the-turn", 30), True)
        texts = world.submit("after the slow one")
        check("and the model is told with the next prompt", commands(new_notes(texts)), ["$ echo during-the-turn"])

        section("/terminal switches it off, and on")
        world.term.send("/terminal")
        world.term.pump(0.5)
        world.term.send("\r")
        check("it says so", world.term.wait_for("not shared", 10), True)
        type_in_shell("echo while-off")
        settle(4)
        check("off: nothing is added to the transcript", world.term.contains("Terminal: echo while-off"), False)
        texts = world.submit("check off")
        check("off: and the model is not told", len(new_notes(texts)), 0)
        world.term.send("/terminal")
        world.term.pump(0.5)
        world.term.send("\r")
        check("it says it is back", world.term.wait_for("are shared", 10), True)
        texts = world.submit("check back on")
        check("on again: what was typed while it was off is not sent afterwards", len(new_notes(texts)), 0)
        type_in_shell("echo after-on")
        settle(4)
        texts = world.submit("check again")
        check("but what is typed now is", commands(new_notes(texts)), ["$ echo after-on"])

        section("a TUI started later does not replay what was typed before")
        world.term.stop()
        world.term = None
        check("the TUI restarts", world.start_tui(), True)
        started.add(world.term.pid)
        texts = world.submit("fresh")
        check("a session of its own, with no old commands in it", len(ran_notes(texts)), 0)
        global _seen
        _seen = 0

        section("an opencode with no port has nothing to read")
        world.term.stop()
        world.tui_env.pop("OPENCODE_EDITOR_SSE_PORT")
        world.term = None
        check("it starts", world.start_tui(), True)
        started.add(world.term.pid)
        type_in_shell("echo nobody-listens")
        settle(4)
        texts = world.submit("no port")
        check("and is told nothing", len(new_notes(texts)), 0)
    finally:
        if shell:
            shell.stop()
        world.stop()

    print()
    print(f"{run.passed} passed, {run.failed} failed")
    return 0 if run.failed == 0 else 1


if __name__ == "__main__":
    sys.exit(main())
