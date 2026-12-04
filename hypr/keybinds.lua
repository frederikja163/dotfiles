-- Keybindings
-- See https://wiki.hypr.land/Configuring/Basics/Binds/
--
-- Every bind carries a description, which is what makes the cheatsheet popup
-- (SUPER + /, see bin/hypr-keybinds) possible: it is generated from
-- `hyprctl binds`, and binds without a description are skipped.

local programs = require("programs")

local mainMod     = programs.mainMod
local terminal    = programs.terminal
local fileManager = programs.fileManager
local browser     = programs.browser
local menu        = programs.menu


-- Applications and window actions

-- A second terminal on the desktop starts where the quake terminal is, so it
-- comes up in the same place with a shell and history of its own rather than in
-- $HOME. A desktop with no quake terminal has nowhere in particular to be, and
-- gets a plain one.
--
-- quake is required in here rather than at the top of the file: it pulls in
-- deskbinds and columns, and this file is loaded before either of them.
hl.bind(mainMod .. " + Q", function()
    local directory = require("quake").directory()

    local command = terminal
    if directory then
        -- Single quoted for the shell that runs this, since a path may contain
        -- spaces. --directory is kitty's, as --class already is in quake.lua.
        command = ("%s --directory '%s'"):format(terminal, directory:gsub("'", "'\\''"))
    end

    hl.dispatch(hl.dsp.exec_cmd(command))
end, { description = "App: terminal (where this desktop is)" })
-- Closes the focused window; on an empty desktop it closes the desktop, which
-- is the counterpart to SUPER+#f making one. Focusing an empty desktop clears the
-- focused window, so no active window is exactly that case -- and a quake
-- terminal in view is a focused window like any other, so that still closes the
-- terminal rather than the desktop underneath it. deskbinds refuses when the
-- desktop is a monitor's last one, or has anything on it.
--
-- deskbinds is required inside the callback for the same reason quake is above:
-- this file is loaded before it.
local closeWindowBind = hl.bind(mainMod .. " + C", function()
    if hl.get_active_window() then
        hl.dispatch(hl.dsp.window.close())
    else
        require("deskbinds").close_desktop_here()
    end
end, { description = "Window: close (polite), or an empty desktop" })
-- SHIFT here is the letter-key rule at work: on a letter a modifier marks a
-- variant of that letter's action, and a force kill is exactly the brutal
-- variant of a close. It deliberately did not move when everything else did --
-- this is the one destructive key in the config, and relearning it by accident
-- is how you lose unsaved work.
hl.bind(mainMod .. " + SHIFT + C", function()
    hl.dispatch(hl.dsp.exec_cmd("kill -9 $(hyprctl activewindow | awk '/^\tpid:/ { print $2 }')"))
end, { description = "Window: force kill (abrupt)" })
-- closeWindowBind:set_enabled(false)
-- Promoting a window through the widest column used to be SUPER+M, then `p` in
-- the size mode; it is SUPER+P now. It lost the mode because it is a single
-- decision rather than a nudge, and a mode entered for one key is a keystroke
-- spent on nothing. M is the move verb. Exiting Hyprland is handled by the
-- power menu on M+Escape, which asks for confirmation.
hl.bind(mainMod .. " + P", hl.dsp.layout("cyclemain"),
        { description = "Window: promote through the widest column" })
-- yazi is a TUI, so it gets a terminal of its own -- the same trick as SUPER+O
-- for opencode. Its desktop directory is the one thing a keybind-launched
-- process does not get from the shell, hence the explicit --directory.
hl.bind(mainMod .. " + E", function()
    local directory = require("quake").directory() or os.getenv("HOME") or "."
    hl.dispatch(hl.dsp.exec_cmd(
        ("%s --directory '%s' %s"):format(terminal, directory:gsub("'", "'\\''"), fileManager)))
end, { description = "App: file manager (where this desktop is)" })
hl.bind(mainMod .. " + W", hl.dsp.exec_cmd(browser),      { description = "App: browser" })

-- Teams lives in the special workspace autostart.lua starts it in; this shows
-- and hides it. A bare name, no "special:" prefix, or it toggles Hyprland's
-- default special workspace instead. If Teams has been quit there is nothing in
-- there to show: start it again from the launcher, and it opens on the desktop
-- you are on, since only the autostart sends it away.
hl.bind(mainMod .. " + T", hl.dsp.workspace.toggle_special("teams"),
        { description = "App: Teams, show or hide" })

hl.bind(mainMod .. " + I", function()
    local directory = require("quake").directory() or os.getenv("HOME") or "."
    hl.dispatch(hl.dsp.exec_cmd(
        ("%s --directory '%s' nvim ."):format(terminal, directory:gsub("'", "'\\''"))))
end, { description = "App: nvim (where this desktop is)" })

-- SUPER+I is nvim every time, in a terminal of its own like SUPER+O, rather than
-- going through bin/ide: that picks Rider whenever the directory holds a
-- solution, so one key gave a terminal editor in one project and a GUI app in
-- the next. Choosing the IDE is SUPER+SHIFT+I, below. `nvim .` is what bin/ide
-- runs, so neovim's session restore sees the same argv.
-- SHIFT marks the variant of a letter: the IDE instead of the plain editor.
-- bin/ide opens Rider for a .NET solution (nvim otherwise), and starts its own
-- terminal when it needs one, which a keybind cannot give it.
hl.bind(mainMod .. " + SHIFT + I", function()
    local directory = require("quake").directory() or os.getenv("HOME") or "."
    hl.dispatch(hl.dsp.exec_cmd(("ide '%s'"):format(directory:gsub("'", "'\\''"))))
end, { description = "App: IDE, Rider for a .NET solution (where this desktop is)" })

-- opencode is a TUI, so it gets a terminal of its own on this desktop — the
-- same trick as SUPER+Q, just with a program to run once kitty is there. Its
-- desktop directory is the one thing a keybind-launched process does not get
-- from the shell, hence the explicit --directory.
--
-- The program is lib/opencode-paired and not opencode: it works out which
-- desktop it is on and starts opencode following the nvim there (the port is
-- hypr/pairing.lua's). It is the script that asks rather than this bind that
-- hands it a port, so the pairing is right wherever the window is when it
-- starts, and is asked again each time a session restore (session.lua) starts
-- the same command line. Named by its path, as autostart.lua names
-- dunst-follow: it is in lib/ because nobody types it.
local opencode_paired = (os.getenv("HOME") or "") .. "/dotfiles/lib/opencode-paired"

hl.bind(mainMod .. " + O", function()
    local directory = require("quake").directory() or os.getenv("HOME") or "."
    hl.dispatch(hl.dsp.exec_cmd(
        ("%s --directory '%s' %s"):format(terminal, directory:gsub("'", "'\\''"), opencode_paired)))
end, { description = "App: opencode (where this desktop is, following its nvim)" })
-- The three whole-window shapes, on the same letter.
--
--   SUPER+F         maximized: the screen minus the bar, above everything else
--   SUPER+SHIFT+F   true fullscreen: the whole screen, bar included
--   SUPER+CTRL+F    floating
--
-- Maximized is the plain key because it is the one wanted nearly every time:
-- as big as a window goes without losing the bar. Hyprland sizes it to the
-- monitor minus the reserved zone, which is the bar's 40px, so the bar stays;
-- true fullscreen covers those 40px too, and waybar is on the "bottom" layer
-- (waybar/config.jsonc), so it disappears under it.
--
-- Both are fullscreen states to Hyprland, which is what draws a maximized
-- window above the rest of the desktop instead of tiling it among them. The
-- other windows are not re-tiled; they stay where they were, underneath.
-- windowrules.lua drops the border and the gaps while either is on.
--
-- SHIFT marks the harsher variant of a letter, as elsewhere (SUPER+SHIFT+C for
-- a force kill): fullscreen is maximized without the bar. CTRL is just the
-- third variant of "change this window's whole shape".
--
-- Floating used to live in the size mode, on `f`. It reads better here: size
-- mode is for making a window bigger or smaller by degrees, and floating takes
-- the window out of the layout altogether, the same kind of change as the
-- other two.
--
-- `mode` takes "maximized" or "fullscreen" and nothing else ("maximize" fails
-- validation), but an unknown *field* is accepted in silence -- a misspelled
-- one leaves a plain fullscreen toggle and says nothing.
hl.bind(mainMod .. " + F", hl.dsp.window.fullscreen({ action = "toggle", mode = "maximized" }),
        { description = "Window: toggle maximized (the bar stays)" })
hl.bind(mainMod .. " + SHIFT + F", hl.dsp.window.fullscreen({ action = "toggle", mode = "fullscreen" }),
        { description = "Window: toggle true fullscreen" })
hl.bind(mainMod .. " + CTRL + F", hl.dsp.window.float({ action = "toggle" }),
        { description = "Window: toggle floating" })
hl.bind(mainMod .. " + R", hl.dsp.exec_cmd(menu), { description = "App: launcher" })

-- Screenshots and screen recordings, all on Print. The modifier says what is
-- captured and the key says how, and the two never mix:
--
--                  screenshot       recording
--   (nothing)      Print            SUPER+Print          drag an area, or click a window
--   SHIFT          SHIFT+Print      SUPER+SHIFT+Print    the focused window
--   CTRL           CTRL+Print       SUPER+CTRL+Print     the whole focused monitor
--
-- SUPER is "record instead", and SHIFT and CTRL are alternatives for what to
-- take, never held together. A recording is stopped by pressing any of the
-- three again, whichever started it. A screenshot is saved and on the
-- clipboard, a recording goes to ~/Videos/Screencasts, everything is kept for
-- thirty days, and its notification opens it in yazi; lib/capture-saved does
-- all of that.
--
-- SUPER rather than ALT for the recording, which was the first choice. Print
-- is the SysRq key, and the kernel holds back Alt+SysRq: it replays the
-- keystroke only when Alt is let go, as Alt alone, so the bind would fire on
-- the release, and with SHIFT or CTRL it would only fire if they were still
-- down by then. Reading that in drivers/tty/sysrq.c was enough; it was not
-- tried on the keyboard, since SUPER has no such trouble.
--
-- A screenshot of a window is the window's own surface, so nothing on top of
-- it is in the picture; a recording of one is the rectangle it fills, and
-- anything on top of that is in the video. See bin/screenshot-region and
-- bin/screencast-region for why they differ.
--
-- In bin/ rather than inline because each is several steps: hl.exec_cmd does
-- not run a shell, so a "|" or a "<" would be passed to the program as an
-- argument. On Print rather than SUPER+S, which is the size mode now. Print is
-- where this belongs anyway, and it needs no modifier at all.
hl.bind("Print", hl.dsp.exec_cmd("screenshot-region"),
        { description = "Screenshot: drag an area or click a window" })
hl.bind("SHIFT + Print", hl.dsp.exec_cmd("screenshot-region --window"),
        { description = "Screenshot: the focused window" })
hl.bind("CTRL + Print", hl.dsp.exec_cmd("screenshot-region --screen"),
        { description = "Screenshot: the whole screen" })
hl.bind(mainMod .. " + Print", hl.dsp.exec_cmd("screencast-region"),
        { description = "Screencast: drag an area or click a window / stop" })
hl.bind(mainMod .. " + SHIFT + Print", hl.dsp.exec_cmd("screencast-region --window"),
        { description = "Screencast: the focused window / stop" })
hl.bind(mainMod .. " + CTRL + Print", hl.dsp.exec_cmd("screencast-region --screen"),
        { description = "Screencast: the whole screen / stop" })

-- Notifications, all on N. dunst 1.13 has no keyboard shortcut options of its
-- own (dunst(5) lists none), so these are dunstctl calls.
--
--   SUPER+N         follow the topmost one's action
--   SUPER+SHIFT+N   close the topmost without following it
--   SUPER+CTRL+N    close all of them
--
-- `dunstctl action` is enough on its own: checked against a notification with a
-- default action, it invokes it and closes the notice, so a separate close
-- after it is not needed -- and would be wrong, because on a notification with
-- no default action dunst opens its context menu instead (the way to reach a
-- URL or one of several actions), and closing straight after would take the
-- menu's subject away.
--
-- Not submap_universal: a mode is a moment of attention on windows, and in a
-- one-shot mode any unbound key leaves it, which is what pressing N there
-- should do rather than quietly dismiss something unseen.
hl.bind(mainMod .. " + N", hl.dsp.exec_cmd("dunstctl action"),
        { description = "Notification: follow the topmost one's action" })
hl.bind(mainMod .. " + SHIFT + N", hl.dsp.exec_cmd("dunstctl close"),
        { description = "Notification: close the topmost without following it" })
hl.bind(mainMod .. " + CTRL + N", hl.dsp.exec_cmd("dunstctl close-all"),
        { description = "Notification: close all" })

-- Keybind cheatsheet (this popup)
--
-- submap_universal, so it works from inside a mode too: being unsure which
-- keys are live is exactly when this is wanted, and the list is grouped by
-- mode. Nothing in modes.lua binds slash, so there is nothing for it to
-- collide with.
hl.bind(mainMod .. " + slash", hl.dsp.exec_cmd("hypr-keybinds"),
        { submap_universal = true, description = "App: this keybind list" })

-- Lock / suspend / log out / reboot / shut down
--
-- Deliberately NOT submap_universal, unlike the cheatsheet above. A universal
-- bind still matches inside a submap, and every mode binds SUPER+Escape to
-- leave itself -- so both would fire and getting out of a mode would offer to
-- log you out. Leaving a mode wins; press it again from normal mode for this.
hl.bind(mainMod .. " + Escape", hl.dsp.exec_cmd("power-menu"),
        { description = "App: power menu" })


-- Everything on an axis key -- h/j/k/l, Tab, the numbers 1..0 -- is in
-- modes.lua, along with the modes those keys work inside and the mouse
-- cyclers. This file is the letter keys: apps, and one-shot actions on the
-- window in front of you.


-- Mouse

-- Move/resize windows with mainMod + LMB/RMB and dragging
--
-- Both refuse over the quake terminal (SUPER + `, quake.lua), which is a panel
-- fixed to the top of the monitor and not a window to arrange: its shape is
-- worked out from the monitor every time it comes down, so dragging or resizing
-- it only leaves it out of place until the next keypress. quake.under_cursor
-- asks about the pointer, which is the window Hyprland would have taken hold
-- of; the reasoning, and why there is no window rule for this, is in quake.lua.
--
-- The dispatch result is returned rather than dropped, because it carries
-- pass_event: that is how SUPER + click over no window at all still reaches
-- whatever is underneath -- a layer surface like waybar, for instance.
--
-- quake is required inside the callback for the load-order reason above.
local function drag_unless_quake(gesture)
    return function()
        if require("quake").under_cursor() then
            return
        end
        return hl.dispatch(gesture())
    end
end

hl.bind(mainMod .. " + mouse:272", drag_unless_quake(hl.dsp.window.drag),
        { mouse = true, description = "Window: drag" })
hl.bind(mainMod .. " + mouse:273", drag_unless_quake(hl.dsp.window.resize),
        { mouse = true, description = "Window: resize with the mouse" })


-- Laptop multimedia keys for volume and LCD brightness

hl.bind("XF86AudioRaiseVolume", hl.dsp.exec_cmd("wpctl set-volume -l 1 @DEFAULT_AUDIO_SINK@ 5%+"), { locked = true, repeating = true, description = "Volume up" })
hl.bind("XF86AudioLowerVolume", hl.dsp.exec_cmd("wpctl set-volume @DEFAULT_AUDIO_SINK@ 5%-"),      { locked = true, repeating = true, description = "Volume down" })
hl.bind("XF86AudioMute",        hl.dsp.exec_cmd("wpctl set-mute @DEFAULT_AUDIO_SINK@ toggle"),     { locked = true, repeating = true, description = "Mute audio" })
hl.bind("XF86AudioMicMute",     hl.dsp.exec_cmd("wpctl set-mute @DEFAULT_AUDIO_SOURCE@ toggle"),   { locked = true, repeating = true, description = "Mute microphone" })
hl.bind("XF86MonBrightnessUp",  hl.dsp.exec_cmd("brightnessctl -e4 -n2 set 5%+"),                  { locked = true, repeating = true, description = "Brightness up" })
hl.bind("XF86MonBrightnessDown",hl.dsp.exec_cmd("brightnessctl -e4 -n2 set 5%-"),                  { locked = true, repeating = true, description = "Brightness down" })

-- Requires playerctl
hl.bind("XF86AudioNext",  hl.dsp.exec_cmd("playerctl next"),       { locked = true, description = "Next track" })
hl.bind("XF86AudioPause", hl.dsp.exec_cmd("playerctl play-pause"), { locked = true, description = "Play/pause" })
hl.bind("XF86AudioPlay",  hl.dsp.exec_cmd("playerctl play-pause"), { locked = true, description = "Play/pause" })
hl.bind("XF86AudioPrev",  hl.dsp.exec_cmd("playerctl previous"),   { locked = true, description = "Previous track" })
