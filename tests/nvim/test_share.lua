-- env: bare
-- ide.share: what the opencode on this desktop is told about the file and the
-- selection, when, and when it is not.
--
-- A client written here stands in for opencode (tests/nvim/wsclient.lua), and the
-- program that says which port this desktop is -- lib/pairing-port, which needs a
-- compositor -- is a one-line stand-in that prints what is in a file, so that "the
-- window was moved to another desktop" is a file being rewritten. What it cannot
-- check is what opencode makes of the messages. That was checked by running the
-- real TUI against this module and reading its screen, and is written down at the
-- top of ide/share.lua; the transport has its own test against opencode's own
-- WebSocket client (test_wsserver.lua).
--
-- Visual mode is entered by typing, with nvim_input: that is what makes
-- ModeChanged and CursorMoved fire as they do for a person, and it is why this is
-- a T.async test.

local T = dofile(os.getenv('NVIM_TESTS') .. '/lib.lua')
package.path = os.getenv('NVIM_LUA') .. '/?.lua;' .. package.path

vim.o.showmode = false

local uv = vim.uv
local ws = dofile(os.getenv('NVIM_TESTS') .. '/wsclient.lua')(T)

local root = vim.fn.tempname()
vim.fn.mkdir(root, 'p')
root = uv.fs_realpath(root)

local function write(name, lines)
    local path = root .. '/' .. name
    vim.fn.writefile(lines, path)
    return path
end

local function free_port()
    local t = uv.new_tcp()
    t:bind('127.0.0.1', 0)
    local port = t:getsockname().port
    t:close()
    return port
end

local notes = {}
vim.notify = function(message, level) table.insert(notes, { message = message, level = level }) end
local function last_note() return notes[#notes] and notes[#notes].message end

local a = write('a.txt', {
    'hello world',
    'second \195\182 line',
    '\240\159\152\128 emoji line',
    'last line',
})
local b = write('b.txt', { 'bee' })
local big_lines = {}
for i = 1, 3000 do
    big_lines[i] = ('line %04d of the big file'):format(i)
end
local big = write('big.txt', big_lines)

local port_file = root .. '/port'
local function answer_with(text) vim.fn.writefile({ text }, port_file) end

local share = require('ide.share')
share.options.force = true
share.options.debounce_ms = 20
share.options.retry_ms = 150
share.options.refresh_ms = 0
share.options.command = { 'sh', '-c', 'cat ' .. port_file }

local function selection_params(m) return m and m.params end
local function range_of(m)
    local r = m.params.ranges[1]
    return {
        m.params.filePath:match('[^/]+$'),
        r.selection.start.line, r.selection.start.character,
        r.selection['end'].line, r.selection['end'].character,
    }
end

--- Wait for the server to be listening on `port`.
local function listening_on(port)
    return T.until_true(3000, function()
        local status = share.status()
        return status.listening and status.port == port
    end)
end

T.async(function()
    ------------------------------------------------------------------------
    T.section('nothing is served until it is asked, and nothing is said with no file')
    T.check('not listening', share.status().listening, false)
    T.check('no file, no selection', share.selection(), nil)
    T.check('no opencode connected', share.connected(), false)

    ------------------------------------------------------------------------
    T.section('a file, and nothing selected')
    vim.cmd.edit(a)
    local params = share.selection()
    T.check('the file is the real path of the buffer', params.filePath, a)
    T.check('at a fixed position, which is what opencode reads as "opened" and not "selected"',
        { params.ranges[1].selection.start, params.ranges[1].selection['end'], params.ranges[1].text },
        { { line = 1, character = 1 }, { line = 1, character = 1 }, '' })

    -- A file that is not open yet: `:edit` of a link to a file that already has a
    -- buffer goes to that buffer, under its real name, and would test nothing.
    local target = write('target.txt', { 'reached through a link' })
    local link = root .. '/link.txt'
    uv.fs_symlink(target, link)
    vim.cmd.edit(link)
    T.check('the buffer is named by the link, as the editor shows it', vim.fn.fnamemodify(vim.api.nvim_buf_get_name(0), ':t'), 'link.txt')
    T.check('and a file reached through a link is reported by where it is, not by the link',
        share.selection().filePath, target)
    vim.cmd.edit(a)

    ------------------------------------------------------------------------
    T.section('it listens on the port the desktop has, and tells a client where things stand')
    local port, other_port = free_port(), free_port()
    answer_with(tostring(port))
    share.refresh()
    T.ok('listening on that port', listening_on(port), share.status())
    local c = ws.open(port)
    T.check('a client is let in', c.status, 101)
    local m = c:json()
    T.check('and is sent the file at once, as the notification opencode listens for',
        { m.jsonrpc, m.method, m.params.filePath }, { '2.0', 'selection_changed', a })
    T.check('with nothing selected', range_of(m), { 'a.txt', 1, 1, 1, 1 })
    T.ok('the editor knows an opencode is connected', T.until_true(1000, share.connected), share.status())
    T.check('and how many', share.status().clients, 1)

    ------------------------------------------------------------------------
    T.section('what opencode asks of a server')
    c:send_json({ jsonrpc = '2.0', id = 1, method = 'initialize',
        params = { protocolVersion = '2025-11-25', capabilities = {}, clientInfo = { name = 'opencode', version = '0.0.0' } } })
    local reply = c:json()
    T.check('initialize is answered, to the same id', { reply.id, reply.result.protocolVersion, reply.result.serverInfo.name },
        { 1, '2025-11-25', 'neovim' })
    c:send_json({ jsonrpc = '2.0', method = 'notifications/initialized' })
    T.ok('the notification that follows is not answered', c:quiet(150))
    c:send_json({ jsonrpc = '2.0', id = 2, method = 'ping' })
    reply = c:json()
    T.check('ping is answered', { reply.id, reply.result }, { 2, {} })
    c:send_json({ jsonrpc = '2.0', id = 3, method = 'tools/list' })
    reply = c:json()
    T.check('a request it does not know is an error, not silence', { reply.id, reply.error.code }, { 3, -32601 })
    c:send(ws.frame(0x1, 'not json at all'))
    c:send(ws.frame(0x1, '[1,2,3]'))
    c:send(ws.frame(0x1, 'null'))
    c:send_json({ id = 4 })
    c:send_json({ id = 4, method = 17 })
    T.ok('nonsense, in messages that are well formed as far as WebSocket goes, is ignored', c:quiet(150))
    c:send_json({ jsonrpc = '2.0', id = 5, method = 'ping' })
    T.check('and the server is still there', (c:json() or {}).id, 5)

    ------------------------------------------------------------------------
    T.section('moving between files')
    vim.cmd.edit(b)
    m = c:json(1500)
    T.check('a new file is sent', m and range_of(m), { 'b.txt', 1, 1, 1, 1 })
    vim.cmd.edit(b)
    vim.cmd('doautocmd BufEnter')
    T.ok('the same file again is not', c:quiet(200))
    vim.cmd.edit(a)
    m = c:json(1500)
    T.check('going back is', m and range_of(m), { 'a.txt', 1, 1, 1, 1 })

    ------------------------------------------------------------------------
    T.section('a selection, live, in characters')
    vim.api.nvim_win_set_cursor(0, { 1, 6 })
    T.keys('v')
    m = c:json(1500)
    T.check('it is sent as soon as Visual mode starts: one character', m and range_of(m), { 'a.txt', 1, 7, 1, 8 })
    T.keys('jl')
    while true do
        local more = c:json(150)
        if not more then break end
        m = more
    end
    T.check('and as it grows, to the ö, which is two bytes and one character: lines and columns count from 1',
        range_of(m), { 'a.txt', 1, 7, 2, 9 })
    T.check('with the text between, joined by newlines', m.params.ranges[1].text, 'world\nsecond \195\182')
    T.keys('<Esc>')
    m = c:json(1500)
    T.check('leaving Visual mode takes it back to the file alone', m and { range_of(m), m.params.ranges[1].text },
        { { 'a.txt', 1, 1, 1, 1 }, '' })

    ------------------------------------------------------------------------
    T.section('a selection, by lines')
    vim.api.nvim_win_set_cursor(0, { 1, 3 })
    T.keys('Vj')
    m = c:json(1500)
    while true do
        local more = c:json(150)
        if not more then break end
        m = more
    end
    T.check('starts at the first column and ends past the last character of the last line',
        range_of(m), { 'a.txt', 1, 1, 2, 14 })
    T.check('and the text is the whole lines', m.params.ranges[1].text, 'hello world\nsecond \195\182 line')
    T.keys('<Esc>')
    c:json(1500)

    ------------------------------------------------------------------------
    T.section('columns count what an editor protocol counts: UTF-16 units')
    vim.api.nvim_win_set_cursor(0, { 3, 0 })
    T.keys('v')
    m = c:json(1500)
    T.check('one emoji, which is four bytes and two units, ends two columns on', m and range_of(m), { 'a.txt', 3, 1, 3, 3 })
    T.keys('<Esc>')
    c:json(1500)

    vim.api.nvim_win_set_cursor(0, { 4, 0 })
    T.keys('v')
    m = c:json(1500)
    T.check('one ASCII character ends one column on', m and range_of(m), { 'a.txt', 4, 1, 4, 2 })
    T.keys('<Esc>')
    c:json(1500)

    ------------------------------------------------------------------------
    T.section('nothing is sent for what changes nothing')
    T.keys('j')
    T.keys('k')
    T.keys('l')
    T.ok('moving about in Normal mode says nothing', c:quiet(200))
    T.keys('v')
    c:json(1500)
    T.keys('o')
    T.ok('swapping the ends of the same selection says nothing', c:quiet(200))
    T.keys('<Esc>')
    c:json(1500)

    local before = #vim.api.nvim_list_wins()
    T.keys('V')
    c:json(1500)
    T.keys('jjj')
    T.keys('<Esc>')
    local count = 0
    while c:json(300) do count = count + 1 end
    T.ok('a burst of movement is a few messages and not one for each line (' .. count .. ')', count <= 3, count)
    T.check('no window was made by any of it', #vim.api.nvim_list_wins(), before)

    ------------------------------------------------------------------------
    T.section('a window that is not a file leaves the context where it was')
    vim.cmd('new')
    vim.bo.buftype = 'nofile'
    vim.api.nvim_buf_set_lines(0, 0, -1, false, { 'a picker', 'with items' })
    T.ok('opening one says nothing', c:quiet(200))
    T.keys('Vj')
    T.ok('nor does selecting in it', c:quiet(200))
    T.keys('<Esc>')
    T.check('and the file it reports is still the last one', share.selection().filePath, a)
    vim.cmd('close')
    T.ok('closing it says nothing: the same file is back', c:quiet(200))

    vim.cmd.edit('term://sh')
    T.ok('a terminal is no file either', c:quiet(200))
    vim.cmd('bwipeout!')
    vim.cmd.edit(a)
    c:json(150)

    ------------------------------------------------------------------------
    T.section('a selection too large to send is cut at the end of a line')
    vim.cmd.edit(big)
    c:json(1500)
    T.keys('ggVG')
    m = c:json(1500)
    while true do
        local more = c:json(300)
        if not more then break end
        m = more
    end
    local text = m.params.ranges[1].text
    T.check('the range is the whole selection', range_of(m), { 'big.txt', 1, 1, 3000, 26 })
    T.ok('the text is cut to about 20,000 characters (' .. #text .. ')', #text > 19000 and #text < 21000)
    T.ok('at the end of a line, with a line saying how much is missing',
        text:match('\n… %[%d+ more lines not sent') ~= nil, text:sub(-120))
    T.check('and what is there is the start of the file', text:sub(1, 25), 'line 0001 of the big file')
    T.keys('<Esc>')
    c:json(1500)

    vim.cmd.edit(write('wide.txt', { string.rep('w', 25000) }))
    c:json(1500)
    T.keys('V')
    m = c:json(1500)
    local wide = m.params.ranges[1].text
    T.ok('one line that is too long is cut too, and says so', #wide < 20500 and wide:find('rest of the line was not sent', 1, true) ~= nil,
        wide:sub(-100))
    T.keys('<Esc>')
    c:json(1500)

    ------------------------------------------------------------------------
    T.section('text that is not UTF-8 is not sent as it is')
    local raw = root .. '/latin.txt'
    local f = io.open(raw, 'wb')
    f:write('caf\233 and \255 and \237\160\128 end\n')
    f:close()
    vim.cmd('edit ++enc=utf-8 ++bad=keep ' .. raw)
    c:json(1500)
    T.keys('V')
    m = c:json(1500)
    T.ok('the message arrives and is valid text', m ~= nil and vim.fn.json_encode(m.params.ranges[1].text) ~= nil)
    T.check('each bad byte is a replacement character; good text is untouched',
        m and m.params.ranges[1].text, 'caf\239\191\189 and \239\191\189 and \239\191\189\239\191\189\239\191\189 end')
    T.keys('<Esc>')
    c:json(1500)

    local scrub = share._scrubbed
    T.check('all-ASCII text is returned as it is', scrub('plain'), 'plain')
    T.check('multibyte text is returned as it is', scrub('æøå 😀 — ok'), 'æøå 😀 — ok')
    T.check('an overlong form of a slash is refused', scrub('\192\175'), '\239\191\189\239\191\189')
    T.check('a surrogate is refused', scrub('\237\160\128'), '\239\191\189\239\191\189\239\191\189')
    T.check('past U+10FFFF is refused', scrub('\244\144\128\128'), string.rep('\239\191\189', 4))
    T.check('a sequence cut short is refused, and what follows survives', scrub('\226\130x'), '\239\191\189\239\191\189x')
    T.check('the last code point is accepted', scrub('\244\143\191\191'), '\244\143\191\191')

    vim.cmd.edit(a)
    c:json(1500)

    ------------------------------------------------------------------------
    T.section('<leader>r: a reference to the lines, and Visual mode is left')
    notes = {}
    T.check('with no selection it does nothing and says why', { share.reference(), last_note() },
        { false, 'share: select lines in a file first' })
    T.ok('and sends nothing', c:quiet(150))

    vim.api.nvim_win_set_cursor(0, { 2, 0 })
    T.keys('Vj')
    while c:json(150) do end
    T.check('with lines selected it sends', share.reference(), true)
    T.check('and leaves Visual mode', vim.api.nvim_get_mode().mode, 'n')
    m = c:json(1500)
    T.check('the lines of the selection, as opencode reads them, from 1',
        m and { m.method, m.params.filePath, m.params.lineStart, m.params.lineEnd }, { 'at_mentioned', a, 2, 3 })
    m = c:json(1500)
    T.check('then the selection is back to the file alone, so it is not said twice',
        m and { m.method, range_of(m) }, { 'selection_changed', { 'a.txt', 1, 1, 1, 1 } })
    T.check('and the editor says what it did', last_note(), 'share: @a.txt#2-3 sent to opencode')

    vim.api.nvim_win_set_cursor(0, { 4, 0 })
    T.keys('V')
    while c:json(150) do end
    share.reference()
    m = c:json(1500)
    T.check('one line is a reference to one line', m and { m.params.lineStart, m.params.lineEnd }, { 4, 4 })
    T.check('and is named without a range', last_note(), 'share: @a.txt#4 sent to opencode')
    while c:json(150) do end

    ------------------------------------------------------------------------
    T.section('<leader>r with nobody to send it to')
    local lonely_port = free_port()
    share.stop()
    T.ok('the client is told the server is going away', (function()
        local opcode, payload = c:frame()
        return opcode == 0x8 and payload:byte(1) * 256 + payload:byte(2) == 1001
    end)())
    c:close()
    answer_with(tostring(lonely_port))
    share.set_enabled(true)
    T.ok('listening again', listening_on(lonely_port), share.status())
    T.check('with no client', share.connected(), false)
    vim.api.nvim_win_set_cursor(0, { 1, 0 })
    T.keys('V')
    notes = {}
    T.check('it says so and does not pretend', { share.reference(), last_note() },
        { false, 'share: no opencode is connected on this desktop' })
    T.check('and leaves Visual mode alone, so nothing is lost', vim.api.nvim_get_mode().mode, 'V')
    T.keys('<Esc>')

    ------------------------------------------------------------------------
    T.section(':Toggle share off and on')
    c = ws.open(lonely_port)
    c:json(1500)
    T.ok('connected', T.until_true(1000, share.connected))
    share.set_enabled(false)
    T.check('off is remembered', vim.g.ide_share, false)
    local opcode, payload = c:frame()
    T.check('the client is told the server is going away', { opcode, payload and payload:byte(1) * 256 + payload:byte(2) }, { 0x8, 1001 })
    T.check('nothing is listening', share.status().listening, false)
    T.check('and the port is free for another nvim to take', (function()
        local t = uv.new_tcp()
        local ok = t:bind('127.0.0.1', lonely_port)
        local listened = ok and t:listen(1, function() end)
        t:close()
        return listened == 0
    end)(), true)
    share.refresh()
    T.ok('while it is off, asking which desktop this is does not start it again', not T.until_true(300, function()
        return share.status().listening
    end))
    notes = {}
    vim.cmd.edit(b)
    T.ok('and what is open is told to nobody', not share.connected())
    T.check('<leader>r says it is off', { share.reference(), last_note() }, { false, 'share: sharing is off (:Toggle share on)' })
    c:close()

    share.set_enabled(true)
    T.check('on is remembered', vim.g.ide_share, true)
    T.ok('and it listens again', listening_on(lonely_port), share.status())
    c = ws.open(lonely_port)
    m = c:json(1500)
    T.check('and a client is told what is open now', m and range_of(m), { 'b.txt', 1, 1, 1, 1 })

    ------------------------------------------------------------------------
    T.section('the window moves to another desktop')
    answer_with(tostring(other_port))
    share.refresh()
    T.ok('it serves the other desktop\'s port', listening_on(other_port), share.status())
    opcode, payload = c:frame()
    T.check('the opencode of the desktop it left is told the server is going away',
        { opcode, payload and payload:byte(1) * 256 + payload:byte(2) }, { 0x8, 1001 })
    c:close()
    local c2 = ws.open(other_port)
    m = c2:json(1500)
    T.check('and the other one is told what is open', m and range_of(m), { 'b.txt', 1, 1, 1, 1 })
    T.check('the old port is free', (function()
        local t = uv.new_tcp()
        local ok = t:bind('127.0.0.1', lonely_port)
        local listened = ok and t:listen(1, function() end)
        t:close()
        return listened == 0
    end)(), true)

    for label, text in pairs({
        ['an empty answer'] = '',
        ['nil, which is what the compositor says for no such window'] = 'nil',
        ['a port a user could not bind'] = '80',
        ['a port that is not one'] = '99999',
        ['words'] = 'not a port',
        ['a port with something after it'] = tostring(lonely_port) .. ' extra',
    }) do
        answer_with(text)
        share.refresh()
        vim.wait(150)
        T.check(label .. ' changes nothing', { share.status().listening, share.status().port }, { true, other_port })
    end
    share.options.command = { 'sh', '-c', 'exit 1' }
    share.refresh()
    vim.wait(150)
    T.check('a program that fails changes nothing', { share.status().listening, share.status().port }, { true, other_port })
    share.options.command = { '/nonexistent/pairing-port' }
    notes = {}
    share.refresh()
    vim.wait(150)
    T.check('one that does not exist changes nothing', { share.status().listening, share.status().port }, { true, other_port })
    T.ok('but is said, once, because it is a setup that is wrong',
        #notes == 1 and notes[1].message:find('/nonexistent/pairing-port', 1, true) ~= nil, notes)
    share.options.command = { 'sh', '-c', 'cat ' .. port_file }
    c2:close()

    ------------------------------------------------------------------------
    T.section('another nvim has the port, and gives it up')
    share.stop()
    notes = {}
    local rival = require('ide.wsserver').listen({ port = lonely_port })
    answer_with(tostring(lonely_port))
    share.set_enabled(true)
    T.ok('it does not serve, and says why in the status and nowhere else',
        T.until_true(1000, function() return share.status().error ~= nil end), share.status())
    T.ok('the error is the port being taken', tostring(share.status().error):find('EADDRINUSE', 1, true) ~= nil, share.status())
    T.check('not listening', share.status().listening, false)
    T.check('and nothing was shown to the user', #notes, 0)
    rival:close()
    T.ok('when the other one quits it takes over', listening_on(lonely_port), share.status())
    T.check('with no error left', share.status().error, nil)
    c = ws.open(lonely_port)
    T.check('and a client finds it', c.status, 101)
    c:close()

    ------------------------------------------------------------------------
    T.section('when it must not serve')
    share.stop()
    vim.env.OPENCODE_EDITOR_SSE_PORT = '31000'
    share.refresh()
    T.ok('an nvim started by opencode (it is in the environment) never takes the port',
        not T.until_true(300, function() return share.status().listening end))
    vim.env.OPENCODE_EDITOR_SSE_PORT = ''
    share.refresh()
    T.ok('not even when it is empty: that is how it is kept out by hand',
        not T.until_true(300, function() return share.status().listening end))
    vim.env.OPENCODE_EDITOR_SSE_PORT = nil
    share.options.force = false
    share.refresh()
    T.ok('an nvim with no screen never does either (a test, a headless run)',
        not T.until_true(300, function() return share.status().listening end))
    share.options.force = true
    share.refresh()
    T.ok('and when none of that is so it does', listening_on(lonely_port), share.status())

    ------------------------------------------------------------------------
    T.section('a fault in here is said once and is not the editor\'s')
    share.stop()
    share.set_enabled(true)
    listening_on(lonely_port)
    vim.cmd.edit(b)
    c = ws.open(lonely_port)
    c:json(1500)
    local real = share.selection
    share.selection = function() error('boom') end
    notes = {}
    vim.cmd.edit(a)
    vim.cmd.edit(b)
    vim.cmd.edit(a)
    vim.wait(200)
    share.selection = real
    local faults = vim.tbl_filter(function(n) return n.message:find('ide.share:', 1, true) end, notes)
    T.check('three events that fail are one complaint', #faults, 1)
    T.ok('which says what it was', faults[1] and faults[1].message:find('boom', 1, true) ~= nil, faults[1])
    T.check('and the editor goes on', vim.api.nvim_buf_get_name(0), a)
    T.ok('what the client was last sent is what it has, since nothing could be sent meanwhile', c:quiet(100))
    vim.cmd.edit(b)
    vim.cmd.edit(a)
    m = c:json(1500)
    T.check('and the server goes on once the fault is gone', m and range_of(m), { 'a.txt', 1, 1, 1, 1 })
    c:close()

    ------------------------------------------------------------------------
    T.section(':Share says why it is not serving')
    local function said()
        notes = {}
        vim.cmd.Share()
        return last_note()
    end
    c = ws.open(lonely_port)
    c:json(1500)
    T.ok('connected', T.until_true(1000, share.connected))
    T.check('serving, and who is listening', said(), ('share: serving port %d, 1 opencode connected'):format(lonely_port))
    c:close()
    T.ok('and when they go', T.until_true(1000, function() return not share.connected() end))
    T.check('still serving, and nobody is', said(), ('share: serving port %d, no opencode connected'):format(lonely_port))
    share.set_enabled(false)
    T.check('switched off', said(), 'share: off (:Toggle share on)')
    share.set_enabled(true)
    share.stop()
    vim.g.ide_share = nil
    vim.env.OPENCODE_EDITOR_SSE_PORT = '31000'
    T.ok('started by an opencode', said():find('OPENCODE_EDITOR_SSE_PORT is set', 1, true) ~= nil, last_note())
    vim.env.OPENCODE_EDITOR_SSE_PORT = nil
    share.options.force = false
    T.check('no screen', said(), 'share: not serving, because this nvim has no screen')
    share.options.force = true
    share.options.command = { 'sh', '-c', 'echo nil' }
    share.refresh()
    vim.wait(200)
    T.ok('no desktop found', said():find('no desktop with a port was found', 1, true) ~= nil, last_note())
    share.options.command = { 'sh', '-c', 'cat ' .. port_file }
    local holder = require('ide.wsserver').listen({ port = lonely_port })
    share.refresh()
    T.ok('the port is somebody else\'s', T.until_true(1000, function() return share.status().error ~= nil end))
    local why = said()
    T.ok('and it says which, and that it will ask again',
        why:find(tostring(lonely_port), 1, true) and why:find('EADDRINUSE', 1, true) and why:find('asks again', 1, true), why)
    holder:close()
    T.ok('until it can', listening_on(lonely_port), share.status())

    ------------------------------------------------------------------------
    T.section('where the program that names the port is looked for')
    local given = share.options.command
    share.stop()
    share.options.command = nil
    local was = os.getenv('HYPRLAND_INSTANCE_SIGNATURE')
    vim.env.HYPRLAND_INSTANCE_SIGNATURE = nil
    T.check('outside a Hyprland session there is nothing to ask', share._command(), nil)
    notes = {}
    T.check('and it is not a complaint: this config is used over ssh too', #notes, 0)
    T.ok(':Share says that is why', share.describe():find('not a Hyprland session', 1, true) ~= nil, share.describe())
    vim.env.HYPRLAND_INSTANCE_SIGNATURE = 'a-session'
    local found = share._command()
    local expected = uv.fs_realpath(os.getenv('NVIM_ROOT') .. '/lib/pairing-port')
    T.check('inside one it is the repository\'s lib/pairing-port, found from this file\'s real place',
        found and found[1], expected)
    T.check('asked about this process, so that its own windows are the ones looked for',
        found and found[2], tostring(uv.os_getpid()))
    vim.env.HYPRLAND_INSTANCE_SIGNATURE = was
    share.options.command = given
    share.refresh()
    T.ok('and with the program put back it serves again', listening_on(lonely_port), share.status())

    ------------------------------------------------------------------------
    T.section('FocusLost sends what is waiting at once')
    c = ws.open(lonely_port)
    c:json(1500)
    share.options.debounce_ms = 5000
    vim.cmd.edit(b)
    T.ok('with a long debounce nothing is sent yet', c:quiet(150))
    vim.cmd('doautocmd FocusLost')
    m = c:json(500)
    T.check('but leaving the window sends it now: the prompt typed next is about this', m and range_of(m),
        { 'b.txt', 1, 1, 1, 1 })
    share.options.debounce_ms = 20
    c:close()

    share.stop()
    T.check('stopping leaves nothing listening', share.status().listening, false)
end)
