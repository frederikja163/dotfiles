-- Hyprland entry point.
-- https://wiki.hypr.land/Configuring/Start/
--
-- The actual configuration lives in the modules below, each a separate file in
-- this directory. Hyprland puts the config directory on Lua's package.path, so
-- require() finds them by name.
--
--   programs     shared app names and the main modifier (a table, required by
--                the other modules rather than listed here)
--   monitors     display layout
--   environment  env vars, PATH, permissions
--   look         gaps, borders, decoration, animations, layouts
--   input        keyboard, mouse, touchpad, gestures
--   windowrules  window, layer and workspace rules
--   keybinds     the letter keys: apps and one-shot window actions
--   deskbinds    what the screen and desktop keys do, as callable actions
--   columns      column behaviour: new column, sizing, swap-biggest
--   modes        every axis key, and the modes they work inside
--   quake        drop-down terminal, one per desktop
--   desknames    what a desktop is called: its title, directory or program
--   pairing      the port an nvim and an opencode on one desktop meet on
--   session      what was open and where, written down and put back at login
--   autostart    processes launched with the session

require("monitors")
require("environment")
require("look")
require("input")
require("windowrules")
require("keybinds")
require("deskbinds")
require("columns")

-- After both of the above: it binds the keys that call into them.
require("modes")

require("quake")

-- After quake, whose directory label is one of the names it picks between, and
-- before anything can rename a desktop: it sets the hook deskbinds renames
-- through, and the first pass runs on an event, once all of this has loaded.
require("desknames")

-- Beside desknames rather than inside it: it adds a marker to whatever name
-- that one settles on, which is a different question from what the desktop is
-- called. After quake, which it asks which desktop a drop-down terminal
-- belongs to. Nothing requires it back -- bin/music reaches it through
-- `hyprctl repl`.
require("musicmark")

-- Which port the nvim and the opencode of a desktop meet on. Nothing requires
-- it back: lib/pairing-port reaches it through `hyprctl repl`, so it is listed
-- here for `--verify-config` to read it, and it does nothing at load.
require("pairing")

-- After quake and deskbinds, both of which it asks about the session it is
-- writing down.
require("session")

-- Last, so anything it launches sees the environment set above.
require("autostart")
