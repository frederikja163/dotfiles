-- Which port the nvim and the opencode of one desktop meet on.
--
-- opencode's TUI will follow an editor if it is told where the editor listens:
-- it reads OPENCODE_EDITOR_SSE_PORT once, at start, and from then on keeps
-- connecting to ws://127.0.0.1:<port>. That variable is the whole switch, and it
-- is why this file exists, because the other way opencode finds an editor is by
-- directory -- it scans ~/.claude/ide for a lock file whose workspace holds the
-- directory it was started in. Two desktops on one repository (or one inside
-- the other's directory) would both find the same editor, and an editor is meant
-- to be tied to *one* desktop. A port per desktop is the only way to say that.
--
-- The port is BASE plus the desktop's id. Ids are small and stable -- they are
-- never renumbered, only reused -- so the same desktop always means the same
-- port, with no table to keep or lose when the compositor restarts. BASE sits
-- below Linux's ephemeral range (it starts at 32768, see
-- /proc/sys/net/ipv4/ip_local_port_range), so an outgoing connection of some
-- other program is never handed one, and LIMIT keeps BASE + id under it. A
-- desktop whose id is past LIMIT is simply not paired, which is better than a
-- port that something else may be holding.
--
-- A quake terminal belongs to its desktop here, though it lives in a special
-- workspace of its own (quake.lua): the shell you type `nvim` into is the one
-- on the desktop you are looking at, and pairing it with nothing would be the
-- wrong answer for the terminal used most. Every other special workspace --
-- Teams, the sandbox -- is no desktop and gets no port.
--
-- A nested Hyprland (tests/sandbox.sh) gets none either. Its windows have ids of
-- their own, which would hand out the same ports as the real session, and an
-- nvim started in there would pair with the opencode of a real desktop.
--
-- Nothing here runs at load: no bind, hook or timer. lib/pairing-port reaches
-- this through `hyprctl repl`, so the first call may well be the first time the
-- file is read in a compositor that has been up for days, and creating a timer
-- while the config loads takes the compositor down (see the hyprland-lua-config
-- skill). It asks for what it needs when it is asked.
--
-- The windows are matched by pid, and lib/pairing-port offers every ancestor of
-- the program asking, nearest first. A terminal's pid is its window's pid
-- (kitty is one process per window), and a program in it -- an nvim, an
-- opencode, a shell under either -- is a descendant, so walking up from the
-- program finds the window without asking the terminal anything. KITTY_PID
-- would answer for kitty alone; this works for anything that has a window.

local BASE  = 27100
local LIMIT = 5000

--- The desktop a window is on, or nil if it is on none. A window in a quake
--- terminal's workspace is on that terminal's desktop.
---@param win table
---@return integer?
local function desktop_of(win)
    local ws = win and win.workspace
    if not ws then
        return nil
    end

    -- Through quake.lua rather than a second copy of how its workspaces are
    -- named. Asked for here, not at load, so this file needs nothing loaded
    -- before it.
    local terminal_of = require("quake").desktop_of(win)
    if terminal_of then
        return math.tointeger(terminal_of)
    end

    if ws.special or tostring(ws.name or ""):find("^special:") then
        return nil
    end
    return math.tointeger(ws.id)
end

--- The port for a desktop, or nil when it has none: no such desktop, an id
--- outside what the range holds, or a nested compositor.
---@param id integer?
---@return integer?
local function port_for_desktop(id)
    if os.getenv("HYPR_SANDBOX") == "1" then
        return nil
    end
    id = math.tointeger(id)
    if not id or id < 1 or id > LIMIT then
        return nil
    end
    return BASE + id
end

--- Where the commands typed in a desktop's quake terminal are written down, for the
--- opencode on that desktop to read: a file named for the port, in the runtime
--- directory, which is the user's alone and is cleared at reboot. The port and not
--- the desktop id is in the name because the reader is opencode's plugin
--- (opencode/plugins/terminal-log), which knows the port from the same variable
--- the editor link uses and nothing else about the desktop; its copy of this
--- formula is checked against this one by tests/test_share_opencode.sh. nil where
--- there is no port, no runtime directory, or one with a character in it that the
--- quake spawn command could not carry.
---@param id integer?
---@return string?
local function log_path(id)
    local port = port_for_desktop(id)
    local dir = os.getenv("XDG_RUNTIME_DIR")
    if not port or not dir or dir == "" or dir:find("[%s'\"]") then
        return nil
    end
    return ("%s/dotfiles-terminal-%d.log"):format(dir, port)
end

--- The desktop that has a window with one of these pids, trying them in order,
--- and the first one that has a window decides: an answer from an ancestor
--- further up would be a different window than the one the program is in.
---@param pids integer[]
---@return integer?
local function desktop_for_pids(pids)
    local by_pid = {}
    for _, win in ipairs(hl.get_windows() or {}) do
        if win.pid and not by_pid[win.pid] then
            by_pid[win.pid] = win
        end
    end
    for _, pid in ipairs(pids or {}) do
        local win = by_pid[pid]
        if win then
            return desktop_of(win)
        end
    end
    return nil
end

--- The port of the desktop that has a window with one of these pids; nil if
--- there is no such window, or it is on no desktop that has a port. This is
--- what lib/pairing-port asks, and it answers as an integer: Lua 5.5 prints a
--- float with its ".0", which a shell would have to be taught to read.
---@param pids integer[]
---@return integer?
local function port_for_pids(pids)
    return port_for_desktop(desktop_for_pids(pids))
end

return {
    BASE = BASE,
    LIMIT = LIMIT,
    desktop_of = desktop_of,
    port_for_desktop = port_for_desktop,
    log_path = log_path,
    -- Without the nested-compositor refusal, which is what lets a test of the
    -- real API's window shape run in the sandbox at all.
    desktop_for_pids = desktop_for_pids,
    port_for_pids = port_for_pids,
}
