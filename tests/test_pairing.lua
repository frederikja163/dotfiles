-- Standalone harness for pairing.lua: stubs the hl API and quake's one function
-- that pairing asks, then checks which port a program's ancestors lead to.
--
-- THE QUAKE AND SPECIAL-WORKSPACE CASES ARE THE ONES THAT MATTER. A window in a
-- quake terminal's workspace has no desktop id of its own -- Hyprland gives a
-- special workspace none -- so a rule of "the window's workspace id" pairs every
-- ordinary terminal and silently leaves the one used most with no port at all.
-- The same rule applied the other way pairs Teams, which is no desktop, with
-- whatever desktop happens to have the id it was last handed.
--
-- The real API's shape (a special workspace with no id, and a pid on every
-- window) was read back from the running compositor with `hyprctl repl`, which is
-- where these tables come from; what this file cannot see is the real one, which
-- tests/sandbox.sh can.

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

local windows

-- Everything that would be wrong to do at load fails the test loudly if it is
-- done: the first `require` of this file may be inside a compositor that has
-- been up for days, where creating a timer while loading is fatal.
local function install()
    local function forbidden(name)
        return function() error(name .. " must not be called when pairing.lua loads") end
    end
    _G.hl = {
        get_windows = function() return windows end,
        timer = forbidden("hl.timer"),
        on = forbidden("hl.on"),
        bind = forbidden("hl.bind"),
        exec_cmd = forbidden("hl.exec_cmd"),
    }

    -- quake.desktop_of in one line: a window in "special:quake-<id>" belongs to
    -- desktop <id>, and anything else belongs to no desktop through this route.
    package.loaded.quake = {
        desktop_of = function(win)
            local name = win and win.workspace and win.workspace.name
            local id = name and tostring(name):match("^special:quake%-(%-?%d+)$")
            return id and tonumber(id)
        end,
    }
    package.loaded.pairing = nil
    return require("pairing")
end

local function normal(pid, id) return { pid = pid, workspace = { id = id, name = id .. " dotfiles" } } end
local function quake(pid, id)
    return { pid = pid, workspace = { name = "special:quake-" .. id, special = true } }
end
local function special(pid, name, id)
    return { pid = pid, workspace = { id = id, name = "special:" .. name, special = true } }
end

windows = {}
local mod = install()
local sandbox = os.getenv("HYPR_SANDBOX")

print("scenario: the file loads without creating anything")
check("nothing was called at load, or this would have raised", type(mod.port_for_pids), "function")
check("the range stays below Linux's ephemeral ports", mod.BASE + mod.LIMIT < 32768, true)

print("scenario: an ordinary desktop")
windows = { normal(100, 4), normal(200, 7) }
check("the port is the base plus the desktop's id", mod.port_for_pids({ 100 }), mod.BASE + 4)
check("another desktop has its own", mod.port_for_pids({ 200 }), mod.BASE + 7)
check("the port is an integer, which `hyprctl repl` prints without a .0",
    math.type(mod.port_for_pids({ 100 })), "integer")

print("scenario: a program inside a terminal is found by its ancestors")
windows = { normal(100, 4), normal(200, 7) }
check("nearest ancestor with a window wins, the rest are skipped",
    mod.port_for_pids({ 9001, 9002, 200, 100 }), mod.BASE + 7)
check("a pid that is nothing's window is skipped", mod.port_for_pids({ 9001, 100 }), mod.BASE + 4)
check("no ancestor has a window: no port", mod.port_for_pids({ 9001, 9002 }), nil)
check("an empty list: no port", mod.port_for_pids({}), nil)
check("no list: no port", mod.port_for_pids(nil), nil)
windows = nil
check("no windows at all: no port", mod.port_for_pids({ 100 }), nil)

print("scenario: the quake terminal belongs to its desktop")
windows = { normal(100, 4), quake(300, 4), quake(301, 7) }
check("a quake terminal pairs with the desktop it drops down over", mod.port_for_pids({ 300 }), mod.BASE + 4)
check("each desktop's own", mod.port_for_pids({ 301 }), mod.BASE + 7)
check("and the same port as the desktop's ordinary windows",
    mod.port_for_pids({ 300 }), mod.port_for_pids({ 100 }))
windows = { quake(302, -1337) }
check("a quake terminal of a named (negative) desktop has no port", mod.port_for_pids({ 302 }), nil)

print("scenario: other special workspaces are no desktop")
windows = { special(400, "teams"), normal(100, 4), special(401, "teams", 3) }
check("Teams is paired with nothing", mod.port_for_pids({ 400 }), nil)
check("not even when the API gives a special workspace an id of a desktop's",
    mod.port_for_pids({ 401 }), nil)
check("the first window found decides, even when it has no port",
    mod.port_for_pids({ 400, 100 }), nil)
windows = { { pid = 500 } }
check("a window with no workspace has no port", mod.port_for_pids({ 500 }), nil)

print("scenario: ids outside what the range holds")
windows = { normal(1, 1), normal(2, mod.LIMIT), normal(3, mod.LIMIT + 1), normal(4, 0), normal(5, -3) }
check("the first id", mod.port_for_pids({ 1 }), mod.BASE + 1)
check("the last id the range holds", mod.port_for_pids({ 2 }), mod.BASE + mod.LIMIT)
check("one past it has no port", mod.port_for_pids({ 3 }), nil)
check("zero has no port", mod.port_for_pids({ 4 }), nil)
check("a negative id has no port", mod.port_for_pids({ 5 }), nil)
windows = { normal(6, 4.0) }
check("an id the API hands over as a float still gives an integer port",
    math.type(mod.port_for_pids({ 6 })), "integer")

print("scenario: a nested compositor")
windows = { normal(100, 4), quake(300, 4) }
local real_getenv = os.getenv
os.getenv = function(name)
    if name == "HYPR_SANDBOX" then return "1" end
    return real_getenv(name)
end
check("gets no port, so it cannot meet a real desktop's editor", mod.port_for_pids({ 100 }), nil)
check("not for a quake terminal either", mod.port_for_pids({ 300 }), nil)
check("though the desktop is still found, which is what a test in there reads",
    mod.desktop_for_pids({ 100 }), 4)
os.getenv = real_getenv
local expected_outside = mod.BASE + 4
if sandbox == "1" then
    expected_outside = nil
end
check("and it is the environment that decides, not a memory of it", mod.port_for_pids({ 100 }), expected_outside)

print("scenario: the file a desktop's terminal commands are written to")
local real = os.getenv
local runtime = "/run/user/42"
os.getenv = function(name)
    if name == "XDG_RUNTIME_DIR" then return runtime end
    if name == "HYPR_SANDBOX" then return nil end
    return real(name)
end
check("is named for the port, in the runtime directory", mod.log_path(4), "/run/user/42/dotfiles-terminal-27104.log")
check("another desktop's is another file", mod.log_path(7), "/run/user/42/dotfiles-terminal-27107.log")
check("a desktop with no port has none", mod.log_path(0), nil)
runtime = nil
check("with no runtime directory there is none", mod.log_path(4), nil)
runtime = ""
check("nor with an empty one", mod.log_path(4), nil)
runtime = "/run/user/4 2"
check("nor with a space in it", mod.log_path(4), nil)
runtime = "/run/user/4'2"
check("nor a quote", mod.log_path(4), nil)
os.getenv = real

print()
print(("%d passed, %d failed"):format(pass, fail))
os.exit(fail == 0 and 0 or 1)
