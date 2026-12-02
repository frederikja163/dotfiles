-- Standalone harness for the two binds in keybinds.lua that start an editor-side
-- program: what SUPER+O runs, and that SUPER+I and SUPER+SHIFT+I did not change.
--
-- keybinds.lua is a file of binds and nothing is exported from it, so this loads
-- it against a stub in which every part of the `hl.dsp` API answers with an
-- opaque table, and then fires the callback of the key under test. What is
-- asserted is the command line the compositor would be given, which is the only
-- thing that matters here: a bind that starts the wrong program does so silently,
-- with its output thrown away (see bin/ide).
--
-- The bind used to start `opencode` itself. It starts lib/opencode-paired now,
-- which works out the desktop and sets the editor port, so the failure to guard
-- against is a plain `opencode` creeping back in -- an opencode that follows no
-- editor and looks exactly like one that is working with nothing to show.

local HYPR = os.getenv("HYPR_DIR") or "hypr"
package.path = HYPR .. "/?.lua;" .. package.path

local pass, fail = 0, 0
local function check(label, got, want)
    if got == want then
        pass = pass + 1
        print(("  ok   %-62s %s"):format(label, tostring(got)))
    else
        fail = fail + 1
        print(("  FAIL %-62s got %s want %s"):format(label, tostring(got), tostring(want)))
    end
end

local real_getenv = os.getenv
os.getenv = function(name)
    if name == "HOME" then return "/home/test" end
    return real_getenv(name)
end

local binds, dispatched, directory

-- Any call on the stub is fine and returns another stub that can be called or
-- indexed again, which is all a table of binds made at load time needs.
local function opaque()
    return setmetatable({}, {
        __index = function() return opaque() end,
        __call = function() return opaque() end,
    })
end

local function load()
    binds, dispatched = {}, {}
    _G.hl = {
        bind = function(keys, fn, opts) binds[keys] = { fn = fn, opts = opts } end,
        dispatch = function(d) table.insert(dispatched, d) end,
        get_active_window = function() return nil end,
        dsp = setmetatable({
            exec_cmd = function(cmd) return { exec = cmd } end,
        }, { __index = function() return opaque() end }),
    }
    package.loaded.programs = nil
    package.loaded.quake = { directory = function() return directory end }
    package.loaded.keybinds = nil
    require("keybinds")
end

local function press(keys)
    dispatched = {}
    binds[keys].fn()
    return dispatched[1] and dispatched[1].exec
end

load()

print("scenario: SUPER+O starts opencode through lib/opencode-paired")
directory = "/home/test/project"
check("kitty, in the desktop's directory, running the launcher by its path",
    press("SUPER + O"), "kitty --directory '/home/test/project' /home/test/dotfiles/lib/opencode-paired")
check("and nothing else is dispatched", #dispatched, 1)
check("it is never a bare opencode", (press("SUPER + O")):find(" opencode$") == nil, true)
directory = "/home/test/my project's dir"
check("a directory with a space and a quote in it is quoted for the argument splitter",
    press("SUPER + O"),
    "kitty --directory '/home/test/my project'\\''s dir' /home/test/dotfiles/lib/opencode-paired")
directory = nil
check("a desktop with no terminal starts in the home directory",
    press("SUPER + O"), "kitty --directory '/home/test' /home/test/dotfiles/lib/opencode-paired")
check("and the key is described, which is what puts it in the cheatsheet",
    (binds["SUPER + O"].opts.description or ""):find("opencode", 1, true) ~= nil, true)

print("scenario: the launcher is a file that exists and can be run")
-- Relative to the repository: tests/run.sh runs from its root.
local handle = io.popen("test -x lib/opencode-paired && echo yes")
check("lib/opencode-paired is executable", handle:read("l"), "yes")
handle:close()

print("scenario: the editor keys are as they were")
directory = "/home/test/project"
check("SUPER+I is nvim in the desktop's directory", press("SUPER + I"), "kitty --directory '/home/test/project' nvim .")
check("SUPER+SHIFT+I is bin/ide", press("SUPER + SHIFT + I"), "ide '/home/test/project'")

print()
print(("%d passed, %d failed"):format(pass, fail))
os.exit(fail == 0 and 0 or 1)
