-- Telling the opencode on this desktop what you are looking at: the file, and
-- the text you have selected in it.
--
-- opencode's TUI has the other half built in. Given a port in
-- OPENCODE_EDITOR_SSE_PORT it connects to ws://127.0.0.1:<port> and listens for
-- two JSON-RPC notifications, the ones Claude Code's editor integrations send:
-- `selection_changed`, which becomes the file name in the prompt's footer
-- ("Foo.cs", or "Foo.cs#12-20" with a selection) and, with the next prompt sent,
-- a note to the model that the file was opened or this text was selected; and
-- `at_mentioned`, which puts @Foo.cs#12-20 into the prompt where the cursor is.
-- Nothing of that is in opencode's documentation: it was read out of the binary
-- (`strings /usr/bin/opencode`) and then checked by running the real TUI against
-- this module. Only `prompt.editor` in cli.json, which turns it off, is
-- documented. It is a version-specific thing to lean on; autoupdate is off here.
--
-- WHAT TO RUN AFTER OPENCODE IS UPDATED is tests/test_share_opencode.sh, which
-- starts the real TUI and reads its footer and the requests it makes of a model.
-- The tests in tests/nvim talk to clients written here and stay green whatever
-- opencode does. The things that run found out, and that the skill for this config
-- (neovim-config) lists with the rest: nothing can clear a selection from the
-- server's side; opencode flags a selection as unsent on every change, so Visual
-- mode and back repeats the "opened" note once; and one that is started before the
-- editor looks for it again after 1, 2, 4, 8 and then every 10 seconds.
--
-- This is the server's half. ide.wsserver is the transport; what is said over it
-- is here. Which desktop this is, and so which port, is hypr/pairing.lua's
-- business, asked through lib/pairing-port: the nvim and the opencode of one
-- desktop meet on one port, and an nvim moved to another desktop meets that
-- desktop's. Nothing here knows what a desktop is.
--
-- WHAT IS SENT. The file of the current window, and while Visual mode is on the
-- selection, live; leaving Visual mode takes it back to the file alone. A window
-- that is not a file (a picker, a terminal, a help page) changes nothing: the
-- file last looked at stays the context, which is what is wanted when you go to
-- the terminal below to run something and then ask about the file above.
--
-- A file with no selection is sent at a fixed position, line 1, rather than at
-- the cursor. opencode counts a selection as changed when anything about it
-- differs, the cursor included, and sends its note once per change: a cursor
-- position would have every prompt carry "the user opened the file" again for
-- each line moved over since the last one. It reads a start that equals the end
-- as no selection at all, so the fixed position is also what makes it say "opened"
-- and not "selected".
--
-- Lines are counted from 1, as they are written, because opencode prints the
-- numbers as they arrive (its own Zed support counts from 1 as well). Columns
-- are UTF-16 units from 1 with the end one past the last character, the way an
-- editor protocol says it; opencode only compares them, and uses them to tell a
-- selection of one character from none.
--
-- A selection is cut at 20,000 characters, at the end of a line, with a line
-- saying how much was left out. It goes into the conversation as text, and it is
-- the one thing here that the model pays for: a stray `ggVG` in a generated file
-- would otherwise be most of a context window. The range stays whole, so the
-- model still knows what was selected and can read it.
--
-- <leader>r in Visual mode sends `at_mentioned` for the lines selected, and
-- leaves Visual mode. A reference stays where it was put, in the prompt, where
-- the automatic selection is replaced by whatever is selected next; it is how
-- several pieces of code go into one question. Leaving Visual mode is not
-- optional: it would otherwise be sent twice, as the reference and as the live
-- selection, and "the user selected these lines" is not what happened.
--
-- WHO SERVES. Every nvim on a desktop asks for the same port and the first gets
-- it. The others keep asking, every ten seconds and whenever focus comes back,
-- so when the first one quits the next takes over, and opencode, which
-- reconnects on its own, finds it. An nvim does not serve at all when it has no
-- screen (a test, a headless run) or when OPENCODE_EDITOR_SSE_PORT is in its own
-- environment: that is how an nvim started *by* opencode -- /editor opens the
-- prompt in $EDITOR -- looks, and it is the one nvim that must never take the
-- port, being a scratch file in front of the real one. Setting the variable is
-- also the way to keep one nvim out of it by hand.
--
-- A port that cannot be had is not an error and says nothing: it is held by the
-- first nvim of the desktop, or by something else, and either way asking again
-- later is the whole remedy. `:Toggle share off` stops serving at once, which
-- frees the port for another nvim to take. What opencode already has stays in
-- its footer; it cannot be told to forget, and (Ctrl+P, "Remove editor context")
-- is how to drop it for a prompt.
--
-- This module calls nothing of the rest of the config, and the rest of it calls
-- this lazily: :Toggle share, the statusline mark and the Visual-mode key each
-- ask for it when they run, so that a fault here is one feature short and not an
-- editor that does not start. Every handler is wrapped for the same reason --
-- CursorMoved fires on every movement, and an error in it would be one per key.
-- The first is said, the rest are not.

local group = require('ide.group')
local wsserver = require('ide.wsserver')

local uv = vim.uv

local M = {}

M.options = {
    -- The program that says which port this is, as an argv. Nil finds
    -- lib/pairing-port next to this config's real directory, which is nothing in
    -- the copy the tests run in.
    command = nil,
    -- Serve even with no screen. The tests only.
    force = false,
    debounce_ms = 60,
    retry_ms = 10000,
    -- How often focus coming back may ask which desktop this is.
    refresh_ms = 500,
}

local MAX_CHARS = 20000

local S = {
    server = nil,
    port = nil,
    wanted = nil,
    clients = 0,
    file = nil,
    last = nil,
    error = nil,
    complained = false,
    -- Counted up by stop(). Asking which desktop this is takes a moment, and an
    -- answer that arrives after the server was stopped must not start it again.
    generation = 0,
}

----------------------------------------------------------------------------
-- Faults
----------------------------------------------------------------------------

local function complain(err)
    if S.complained then
        return
    end
    S.complained = true
    vim.schedule(function()
        vim.notify('ide.share: ' .. tostring(err) .. ' (said once)', vim.log.levels.WARN)
    end)
end

local function safely(fn)
    return function(...)
        local ok, err = pcall(fn, ...)
        if not ok then
            complain(err)
        end
    end
end

----------------------------------------------------------------------------
-- What is looked at
----------------------------------------------------------------------------

local function file_of(buf)
    if vim.bo[buf].buftype ~= '' then
        return nil
    end
    local name = vim.api.nvim_buf_get_name(buf)
    if name == '' or name:find('^%a[%w+.-]*://') then
        return nil
    end
    -- Where the file really is. This config is edited through links
    -- (~/.config/nvim is neovim/ in the dotfiles), and an agent started in the
    -- repository works on the real paths: an edit through the link is outside its
    -- project, which is a permission prompt, and the same file under two names is
    -- something the model has to work out for itself.
    local full = vim.fn.fnamemodify(name, ':p')
    return uv.fs_realpath(full) or full
end

-- Text that is valid UTF-8, which is what a WebSocket text message has to be: a
-- client is entitled to drop the connection over a byte that is not, and
-- vim.json.encode passes one straight through (checked), as it would for a file
-- in some other encoding that is selected. Each bad byte becomes U+FFFD. Done in
-- Lua with the exact ranges of RFC 3629, since Vim's own check is looser about
-- overlong forms and surrogates than a strict peer is; text that is all ASCII,
-- which is most of it, is not looked at.
local function sequence(text, i)
    local c = text:byte(i)
    if c < 0x80 then
        return 1
    end
    local b2, b3, b4 = text:byte(i + 1, i + 3)
    local function tail(b)
        return b ~= nil and b >= 0x80 and b <= 0xBF
    end
    local function within(b, low, high)
        return b ~= nil and b >= low and b <= high
    end
    if c >= 0xC2 and c <= 0xDF then
        return tail(b2) and 2
    elseif c == 0xE0 then
        return within(b2, 0xA0, 0xBF) and tail(b3) and 3
    elseif c == 0xED then
        return within(b2, 0x80, 0x9F) and tail(b3) and 3
    elseif (c >= 0xE1 and c <= 0xEF) then
        return tail(b2) and tail(b3) and 3
    elseif c == 0xF0 then
        return within(b2, 0x90, 0xBF) and tail(b3) and tail(b4) and 4
    elseif c >= 0xF1 and c <= 0xF3 then
        return tail(b2) and tail(b3) and tail(b4) and 4
    elseif c == 0xF4 then
        return within(b2, 0x80, 0x8F) and tail(b3) and tail(b4) and 4
    end
    return false
end

local function scrubbed(text)
    if not text:find('[\128-\255]') then
        return text
    end
    local out, i = {}, 1
    while i <= #text do
        local length = sequence(text, i)
        if length then
            table.insert(out, text:sub(i, i + length - 1))
            i = i + length
        else
            table.insert(out, '\239\191\189')
            i = i + 1
        end
    end
    return table.concat(out)
end
M._scrubbed = scrubbed

-- The character a byte offset (from 0) is at, counted in UTF-16 units from 1.
local function column(line, offset)
    offset = math.max(0, math.min(offset, #line))
    local ok, units = pcall(vim.str_utfindex, line, 'utf-16', offset)
    return (ok and units or offset) + 1
end

local function shortened(text)
    if vim.fn.strchars(text) <= MAX_CHARS then
        return text
    end
    local head = vim.fn.strcharpart(text, 0, MAX_CHARS)
    head = head:match('^(.*)\n') or head
    local left = #vim.split(text:sub(#head + 1), '\n', { plain = true }) - 1
    if left < 1 then
        return head .. '\n… [the rest of the line was not sent: the selection is too large; read the file for it]'
    end
    return head .. ('\n… [%d more lines not sent: the selection is too large; read the file for them]'):format(left)
end

--- The selection in the current buffer, while Visual mode is on: its text and
--- where it starts and ends, or nil.
---@return { text: string, sl: integer, sc: integer, el: integer, ec: integer }?
local function visual()
    local mode = vim.api.nvim_get_mode().mode
    if mode ~= 'v' and mode ~= 'V' and mode ~= '\22' then
        return nil
    end
    local from, to = vim.fn.getpos('v'), vim.fn.getpos('.')
    local ok, segments = pcall(vim.fn.getregionpos, from, to, { type = mode, exclusive = false })
    if not ok or #segments == 0 then
        return nil
    end
    local text = table.concat(vim.fn.getregion(from, to, { type = mode, exclusive = false }), '\n')
    local buf = vim.api.nvim_get_current_buf()

    local first, last = segments[1][1], segments[#segments][2]
    local sl, el = first[2], last[2]
    local first_line = vim.api.nvim_buf_get_lines(buf, sl - 1, sl, false)[1] or ''
    local last_line = vim.api.nvim_buf_get_lines(buf, el - 1, el, false)[1] or ''

    local sc, ec
    if mode == 'V' then
        sc, ec = 1, column(last_line, #last_line)
    else
        -- A segment's end is the last *byte* of its last character, which as an
        -- offset from 0 is already one past that character.
        sc, ec = column(first_line, first[3] - 1), column(last_line, last[3])
    end
    return { text = text, sl = sl, sc = sc, el = el, ec = ec }
end

--- What selection_changed would carry now, or nil when there is no file yet. A
--- window that is a file is remembered as the file to go on reporting, which is
--- how a picker or a terminal being current leaves the context as it was.
---@return table?
function M.selection()
    local path = file_of(vim.api.nvim_get_current_buf())
    if path then
        S.file = path
    end
    if not S.file then
        return nil
    end
    local selected = path and visual() or nil
    if not selected then
        return {
            filePath = scrubbed(S.file),
            ranges = { { text = '', selection = { start = { line = 1, character = 1 }, ['end'] = { line = 1, character = 1 } } } },
        }
    end
    return {
        filePath = scrubbed(S.file),
        ranges = { {
            text = scrubbed(shortened(selected.text)),
            selection = {
                start = { line = selected.sl, character = selected.sc },
                ['end'] = { line = selected.el, character = selected.ec },
            },
        } },
    }
end

local function key_of(params)
    local range = params.ranges[1]
    local from, to = range.selection.start, range.selection['end']
    return table.concat({ params.filePath, from.line, from.character, to.line, to.character, range.text }, '\0')
end

local function message(method, params)
    return vim.json.encode({ jsonrpc = '2.0', method = method, params = params })
end

----------------------------------------------------------------------------
-- Telling opencode
----------------------------------------------------------------------------

--- Send the current state to everyone listening, if it is not what they were
--- last sent.
function M.flush()
    if not S.server or S.clients == 0 then
        return
    end
    local params = M.selection()
    if not params then
        return
    end
    local key = key_of(params)
    if key == S.last then
        return
    end
    S.last = key
    S.server:broadcast(message('selection_changed', params))
end

local timer

local function soon(delay)
    if not S.server then
        return
    end
    timer = timer or uv.new_timer()
    timer:stop()
    timer:start(delay or M.options.debounce_ms, 0, vim.schedule_wrap(safely(M.flush)))
end

local function answer(conn, text)
    local ok, request = pcall(vim.json.decode, text, { luanil = { object = true, array = true } })
    if not ok or type(request) ~= 'table' or request.id == nil or type(request.method) ~= 'string' then
        -- A notification, a reply, or nonsense: nothing was asked.
        return
    end
    local reply
    if request.method == 'initialize' then
        local asked = type(request.params) == 'table' and request.params.protocolVersion
        reply = {
            protocolVersion = type(asked) == 'string' and asked or '2025-11-25',
            capabilities = vim.empty_dict(),
            serverInfo = { name = 'neovim', version = tostring(vim.version()) },
        }
    elseif request.method == 'ping' then
        reply = vim.empty_dict()
    end
    if reply then
        conn:send(vim.json.encode({ jsonrpc = '2.0', id = request.id, result = reply }))
    else
        conn:send(vim.json.encode({ jsonrpc = '2.0', id = request.id, error = { code = -32601, message = 'Method not found' } }))
    end
end

local function counted()
    S.clients = #(S.server and S.server:connections() or {})
    vim.cmd.redrawstatus({ mods = { silent = true } })
end

local function opened(conn)
    counted()
    -- Whoever has just connected is told where things stand, whether or not it is
    -- what the others were last sent: it has heard nothing.
    local params = M.selection()
    if params then
        conn:send(message('selection_changed', params))
        S.last = key_of(params)
    end
end

----------------------------------------------------------------------------
-- Listening
----------------------------------------------------------------------------

local retry

local function stop_retrying()
    if retry then
        retry:stop()
        retry:close()
        retry = nil
    end
end

local function detach()
    stop_retrying()
    if S.server then
        S.server:close()
    end
    S.server, S.port, S.clients, S.last = nil, nil, 0, nil
end

local attach

local function retry_later()
    if retry or not S.wanted then
        return
    end
    retry = uv.new_timer()
    retry:start(M.options.retry_ms, M.options.retry_ms, vim.schedule_wrap(safely(function()
        if S.server or not S.wanted then
            return stop_retrying()
        end
        attach(S.wanted)
    end)))
end

--- Listen on a port. A busy one is asked for again later.
---@param port integer
---@return boolean listening
function attach(port)
    S.wanted = port
    if S.server and S.port == port then
        return true
    end
    detach()

    local server, err = wsserver.listen({
        port = port,
        on_open = function(conn)
            vim.schedule(safely(function() opened(conn) end))
        end,
        on_message = function(conn, text)
            vim.schedule(safely(function() answer(conn, text) end))
        end,
        on_close = function()
            vim.schedule(safely(counted))
        end,
    })
    if not server then
        S.error = err
        retry_later()
        return false
    end
    S.server, S.port, S.error = server, port, nil
    stop_retrying()
    return true
end
M.attach = attach

-- Not in a Hyprland session there is no desktop to be on, and so nothing to ask
-- and nothing to complain about: this config is also used over ssh, where
-- lib/pairing-port may not even have been copied.
local function in_hyprland()
    return os.getenv('HYPRLAND_INSTANCE_SIGNATURE') ~= nil
end

-- The program that says which port this desktop has: lib/pairing-port, in the
-- repository this file is in. Found from where this file really is, and not from
-- stdpath('config'): the config is reached through a link (~/.config/nvim is
-- neovim/ in the repository), and the helper is beside neovim/, not inside it.
local function command()
    if M.options.command then
        return M.options.command
    end
    if not in_hyprland() then
        return nil
    end
    local source = debug.getinfo(1, 'S').source
    local real = source:sub(1, 1) == '@' and uv.fs_realpath(source:sub(2)) or nil
    local root = real and vim.fs.dirname(vim.fs.dirname(vim.fs.dirname(vim.fs.dirname(real))))
    local script = root and vim.fs.joinpath(root, 'lib', 'pairing-port')
    if not script or vim.fn.executable(script) ~= 1 then
        -- Said, because the alternative is an editor that never shares and gives
        -- no reason: a checkout that lost the executable bit does exactly that.
        complain(('%s is missing or is not executable, so this nvim cannot tell which desktop it is on')
            :format(script or 'lib/pairing-port'))
        return nil
    end
    return { script, tostring(uv.os_getpid()) }
end
M._command = command

-- os.getenv, not vim.env: Neovim reads an empty variable as no variable at all
-- (its own getenv treats "" as unset, so vim.env.X is nil for X=""), and an empty
-- OPENCODE_EDITOR_SSE_PORT is how one opencode is told to follow nobody. An nvim
-- under that opencode should stay out of it just the same.
local function in_environment()
    return os.getenv('OPENCODE_EDITOR_SSE_PORT') ~= nil
end

local function eligible()
    if vim.g.ide_share == false or in_environment() then
        return false
    end
    return M.options.force or #vim.api.nvim_list_uis() > 0
end

local asking = false

--- Ask which desktop this is, and listen on its port. Nothing changes when the
--- answer is none: a desktop that cannot be told is not a reason to drop the
--- one that was.
---@param after? fun(port: integer?)
function M.refresh(after)
    local argv = eligible() and command() or nil
    if not argv or asking then
        return after and after(S.port)
    end
    asking = true
    local generation = S.generation
    local started, handle = pcall(vim.system, argv, { text = true, timeout = 3000 }, function(done)
        vim.schedule(safely(function()
            if generation ~= S.generation then
                -- stop() has been called since, and has already settled `asking`.
                return
            end
            asking = false
            local port = done.code == 0 and tonumber((done.stdout or ''):match('^(%d+)%s*$')) or nil
            if port and port >= 1024 and port <= 65535 and eligible() then
                attach(port)
            end
            if after then
                after(S.port)
            end
        end))
    end)
    if not started or not handle then
        asking = false
        complain(handle)
    end
end

--- Begin: find the port and listen on it, and keep trying for a few seconds if
--- the window has not been made yet.
function M.start()
    local tries = 3
    local generation = S.generation
    local function attempt()
        if generation ~= S.generation then
            return
        end
        M.refresh(function(port)
            if not port and tries > 0 and eligible() then
                tries = tries - 1
                vim.defer_fn(attempt, 1000)
            end
        end)
    end
    attempt()
end

--- Stop listening. Clients are told, and the port is free for another nvim. What
--- was being asked of lib/pairing-port, and the attempts start() had left, are
--- called off with it; the next refresh() is a fresh start.
function M.stop()
    S.generation = S.generation + 1
    asking = false
    S.wanted = nil
    detach()
    if timer then
        timer:stop()
    end
    vim.cmd.redrawstatus({ mods = { silent = true } })
end

--- The `:Toggle share` switch: sets it, and starts or stops serving to match.
---@param on boolean
function M.set_enabled(on)
    vim.g.ide_share = on
    if on then
        -- Switching it on is trying again, and a fault that is still there
        -- should be said again for it.
        S.complained = false
        M.start()
    else
        M.stop()
    end
end

--- Where things stand, for the statusline and the tests.
---@return { enabled: boolean, listening: boolean, port: integer?, clients: integer, error: string? }
function M.status()
    return {
        enabled = vim.g.ide_share ~= false,
        listening = S.server ~= nil,
        port = S.port,
        clients = S.clients,
        error = S.error,
    }
end

--- One line on why this nvim is, or is not, serving. It is what `:Share` says,
--- and the thing to read first when the file does not appear in opencode.
---@return string
function M.describe()
    if vim.g.ide_share == false then
        return 'share: off (:Toggle share on)'
    end
    if in_environment() then
        return 'share: not serving, because OPENCODE_EDITOR_SSE_PORT is set in this nvim\'s environment: '
            .. 'it was started by an opencode, or told to stay out of it'
    end
    if S.server then
        return ('share: serving port %d, %s'):format(S.port,
            S.clients > 0 and ('%d opencode connected'):format(S.clients) or 'no opencode connected')
    end
    if #vim.api.nvim_list_uis() == 0 and not M.options.force then
        return 'share: not serving, because this nvim has no screen'
    end
    if not M.options.command and not in_hyprland() then
        return 'share: not serving, because this is not a Hyprland session, so there is no desktop to pair with'
    end
    if S.error then
        return ('share: port %s is not available (%s); another nvim on this desktop has it, and this one asks again every %d s')
            :format(tostring(S.wanted), tostring(S.error), M.options.retry_ms / 1000)
    end
    return 'share: not serving: no desktop with a port was found for this window (lib/pairing-port said none)'
end

--- Whether an opencode is connected, which is cheap enough to ask every redraw.
---@return boolean
function M.connected()
    return S.clients > 0
end

----------------------------------------------------------------------------
-- The reference
----------------------------------------------------------------------------

--- Put a reference to the selected lines in the opencode prompt, and leave
--- Visual mode. False, with the reason said, when it did not.
---@return boolean
function M.reference()
    local function refuse(why)
        vim.notify('share: ' .. why, vim.log.levels.INFO)
        return false
    end
    if vim.g.ide_share == false then
        return refuse('sharing is off (:Toggle share on)')
    end
    local selected = visual()
    local path = file_of(vim.api.nvim_get_current_buf())
    if not selected or not path then
        return refuse('select lines in a file first')
    end
    if not S.server or S.clients == 0 then
        return refuse('no opencode is connected on this desktop')
    end

    S.server:broadcast(message('at_mentioned', { filePath = scrubbed(path), lineStart = selected.sl, lineEnd = selected.el }))
    vim.cmd.normal({ args = { vim.keycode('<Esc>') }, bang = true })
    vim.notify(('share: @%s#%d%s sent to opencode'):format(vim.fn.fnamemodify(path, ':t'), selected.sl,
        selected.el > selected.sl and ('-' .. selected.el) or ''), vim.log.levels.INFO)
    soon(0)
    return true
end

require('ide.registry').command('Share', function()
    vim.notify(M.describe(), vim.log.levels.INFO)
end, { desc = 'Say whether this nvim is sharing what is open with the opencode on this desktop, and why not' })

----------------------------------------------------------------------------
-- Events
----------------------------------------------------------------------------

local function in_visual()
    local mode = vim.api.nvim_get_mode().mode
    return mode == 'v' or mode == 'V' or mode == '\22'
end

vim.api.nvim_create_autocmd({ 'BufEnter', 'WinEnter', 'BufFilePost' }, {
    group = group,
    callback = safely(function() soon() end),
})

vim.api.nvim_create_autocmd('CursorMoved', {
    group = group,
    callback = safely(function()
        if S.server and in_visual() then
            soon()
        end
    end),
})

vim.api.nvim_create_autocmd('ModeChanged', {
    group = group,
    callback = safely(function() soon() end),
})

-- The moment attention goes to opencode: whatever was waiting for the debounce
-- goes now, so the prompt typed next has the selection it was typed about.
vim.api.nvim_create_autocmd('FocusLost', {
    group = group,
    callback = safely(function()
        if timer then
            timer:stop()
        end
        M.flush()
    end),
})

local last_refresh = 0
vim.api.nvim_create_autocmd('FocusGained', {
    group = group,
    callback = safely(function()
        local now = uv.now()
        if now - last_refresh >= M.options.refresh_ms then
            last_refresh = now
            M.refresh()
        end
    end),
})

vim.api.nvim_create_autocmd('UIEnter', {
    group = group,
    once = true,
    callback = safely(function() M.start() end),
})

vim.api.nvim_create_autocmd('VimLeavePre', {
    group = group,
    callback = safely(function() M.stop() end),
})

return M
