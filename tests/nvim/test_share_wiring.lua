-- env: full
-- How ide.share is wired into the rest of the config, against the real config:
-- the Visual-mode key, the mark on the statusline, and what happens to the editor
-- when the module itself is broken. The module has its own test (test_share.lua);
-- what is checked here is that the extras are *outside* it, as the header of
-- ide/share.lua says they are.
--
-- That claim is the point of the file. The feature has three extras (a toggle, a
-- statusline mark and a key) and each reaches the module lazily, so that a fault
-- in it is one feature short and not an editor that does not start. A claim like
-- that is only worth anything if the module is broken on purpose and the rest is
-- seen to go on, which is done twice: in this editor, by replacing the module
-- after the fact, and in a second one, booted from a copy of the config in which
-- share.lua raises as it loads.

local T = dofile(os.getenv('NVIM_TESTS') .. '/lib.lua')
local ws = dofile(os.getenv('NVIM_TESTS') .. '/wsclient.lua')(T)

vim.o.showmode = false

local uv = vim.uv
local root = vim.fn.tempname()
vim.fn.mkdir(root, 'p')
root = uv.fs_realpath(root)

-- Not the repository. The harness starts in its root, and this is the real config
-- with autosave and the review mode in it: an earlier version of this file typed
-- <leader>r in Normal mode, which is the review mode, and it reviewed the working
-- tree of the dotfiles and autosave rewrote hypr/hyprland.lua -- the file the
-- compositor watches. Nothing below may be able to reach it, so the directory is
-- a temporary one, and no key of a mode that opens files is typed.
vim.cmd.cd(root)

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

local statusline = require('ide.statusline')
local share = require('ide.share')
local real_share = package.loaded['ide.share']

local function line() return statusline.render(vim.api.nvim_get_current_win()) end

-- The statusline names the file with %f and never spells it out, so a line is the
-- whole one when it has what only the whole one has: %P, the last thing on the
-- right. The line it falls back to when something fails has no %P.
local function whole(text) return text:find('%P', 1, true) ~= nil end

T.async(function()
    T.section('the config loads with the module in it')
    T.check('no module failed', vim.g.ide_failed, {})
    T.check('and ide.share is one that loaded', type(package.loaded['ide.share']), 'table')
    T.check('it does not serve with no screen, which is what every headless run is',
        share.status().listening, false)
    T.ok('and says why', share.describe():find('no screen', 1, true) ~= nil, share.describe())

    ------------------------------------------------------------------------
    T.section('the Visual-mode key')
    local map = vim.fn.maparg(vim.keycode('<Space>r'), 'x', false, true)
    T.ok('<leader>r is mapped in Visual mode', map.callback ~= nil, map)
    T.check('with a description, which is what puts it in the cheatsheet', map.desc,
        'Send these lines to opencode as a reference (@file#12-20)')
    T.check('every key of ours still has one', require('ide.mapped').undescribed(), {})
    T.ok('and the cheatsheet lists it under its mode',
        table.concat(require('ide.palette').key_lines(), '\n'):find('[x] Send these lines to opencode', 1, true) ~= nil)
    T.check('in Normal mode <leader>r is still the review mode',
        vim.fn.maparg(vim.keycode('<Space>r'), 'n', false, true).desc, 'Mode: Review the diff, hunk by hunk')

    local port = free_port()
    T.ok('serving on a port, as a desktop would give it', share.attach(port))
    local file = write('Key.txt', { 'one', 'two', 'three', 'four' })
    vim.cmd.edit(file)
    local c = ws.open(port)
    c:json(1500)
    T.ok('with an opencode connected', T.until_true(1000, share.connected))
    notes = {}

    vim.api.nvim_win_set_cursor(0, { 2, 0 })
    T.keys('Vj')
    while c:json(150) do end
    T.keys('<Space>r')
    local m = c:json(1500)
    T.check('typing it over a selection sends the reference, to the lines selected, from 1',
        m and { m.method, m.params.filePath, m.params.lineStart, m.params.lineEnd }, { 'at_mentioned', file, 2, 3 })
    T.check('and Visual mode is over', vim.api.nvim_get_mode().mode, 'n')
    T.check('and it said what it sent', last_note(), 'share: @Key.txt#2-3 sent to opencode')
    while c:json(200) do end

    vim.cmd('silent! only!')

    ------------------------------------------------------------------------
    T.section('the mark on the statusline')
    local win = vim.api.nvim_get_current_win()
    T.ok('with an opencode connected it says so, in the window being used', line():find('OPENCODE', 1, true) ~= nil, line())
    vim.cmd('vsplit')
    local other = vim.api.nvim_get_current_win()
    vim.cmd.wincmd('h')
    T.ok('and not in the other one: it is about the editor, not about a window',
        statusline.render(other):find('OPENCODE', 1, true) == nil or statusline.render(win):find('OPENCODE', 1, true) == nil)
    local current_has = statusline.render(vim.api.nvim_get_current_win()):find('OPENCODE', 1, true) ~= nil
    local not_current = vim.api.nvim_get_current_win() == win and other or win
    T.check('exactly one window carries it, the current one', {
        current_has, statusline.render(not_current):find('OPENCODE', 1, true) == nil }, { true, true })
    vim.cmd('silent! only!')

    c:close()
    T.ok('when the opencode goes the mark goes', T.until_true(1000, function() return line():find('OPENCODE', 1, true) == nil end), line())

    ------------------------------------------------------------------------
    T.section('a statusline is not spoilt by a fault in the module')
    vim.g.ide_job = 'build'
    T.ok('a job is on the line to begin with', line():find('BUILD', 1, true) ~= nil, line())
    package.loaded['ide.share'] = { connected = function() error('boom') end }
    T.ok('a module whose answer raises costs the mark and nothing else: the rest of the line is the whole line',
        line():find('BUILD', 1, true) ~= nil and whole(line()) and line():find('OPENCODE', 1, true) == nil, line())
    package.loaded['ide.share'] = { connected = function() return true end }
    T.ok('while one that answers yes has the mark', line():find('OPENCODE', 1, true) ~= nil, line())
    package.loaded['ide.share'] = nil
    T.ok('and a module that was never loaded is not loaded for it: the statusline asks for nothing',
        line():find('OPENCODE', 1, true) == nil and package.loaded['ide.share'] == nil)
    package.loaded['ide.share'] = real_share
    vim.g.ide_job = nil

    ------------------------------------------------------------------------
    T.section('a module that will not load is one feature short, in this editor')
    share.stop()
    package.loaded['ide.share'] = nil
    package.preload['ide.share'] = function() error('broken on purpose') end

    local ok, err = pcall(vim.cmd, 'Toggle share off')
    T.ok('the toggle fails, and says why', not ok and tostring(err):find('broken on purpose', 1, true) ~= nil, err)
    T.check('the setting was not changed by a toggle that did not happen', vim.g.ide_share, nil)
    T.ok('it is still in the palette, with the way it is set', table.concat(require('ide.palette').palette_lines(), '\n')
        :find('Toggle: Share with opencode (on)', 1, true) ~= nil)
    vim.cmd('Toggle hints on')
    T.check('the other toggles go on working', vim.lsp.inlay_hint.is_enabled(), true)
    vim.cmd('Toggle hints off')

    vim.cmd.edit(file)
    vim.api.nvim_win_set_cursor(0, { 1, 0 })
    T.keys('V')
    T.keys('<Space>r')
    T.keys('<Esc>')
    T.check('the key raises where it is typed, and the editor takes the next key as ever', vim.api.nvim_get_mode().mode, 'n')
    vim.cmd('messages clear')

    T.ok('the statusline draws, the whole line', whole(line()), line())
    package.preload['ide.share'] = nil
    package.loaded['ide.share'] = real_share
    T.check('and put back, the toggle works again', pcall(vim.cmd, 'Toggle share on'), true)
    share.stop()

    ------------------------------------------------------------------------
    T.section('a module that will not load is one feature short, at startup')
    local config = vim.fn.stdpath('config')
    local copy = root .. '/config/nvim'
    vim.fn.mkdir(root .. '/config', 'p')
    vim.fn.system({ 'cp', '-a', config, copy })
    local broken = copy .. '/lua/ide/share.lua'
    local source = table.concat(vim.fn.readfile(broken), '\n')
    vim.fn.writefile(vim.split("error('broken on purpose, to see what the rest does')\n" .. source, '\n'), broken)

    local probe = write('probe.lua', {
        "local text = {}",
        "local function say(k, v) text[#text + 1] = k .. '=' .. tostring(v) end",
        "say('failed', table.concat(vim.g.ide_failed, ','))",
        "say('leader_ff', vim.fn.maparg(vim.keycode('<Space>ff'), 'n') ~= '')",
        "say('review', vim.fn.maparg(vim.keycode('<Space>r'), 'n', false, true).desc)",
        "say('visual_r', vim.fn.maparg(vim.keycode('<Space>r'), 'x', false, true).desc)",
        "say('toggle', pcall(vim.cmd, 'Toggle hints on'))",
        "say('statusline', require('ide.statusline').render(vim.api.nvim_get_current_win()):find('%P', 1, true) ~= nil)",
        "io.stdout:write(table.concat(text, '\\n') .. '\\n')",
        "vim.cmd('qa!')",
    })
    local probe_file = write('probe.txt', { 'x' })
    local state, cache = root .. '/state', root .. '/cache'
    vim.fn.mkdir(state, 'p')
    vim.fn.mkdir(cache, 'p')
    local env = vim.tbl_extend('force', vim.fn.environ(), {
        XDG_CONFIG_HOME = root .. '/config', XDG_STATE_HOME = state, XDG_CACHE_HOME = cache,
    })
    local nvim = vim.v.progpath
    local done
    vim.system({ nvim, '--headless', '-i', 'NONE', probe_file, '-c', 'autocmd VimEnter * ++once luafile ' .. probe },
        { env = env, cwd = root, text = true, timeout = 60000 }, function(result) done = result end)
    T.ok('the editor started and ended', T.until_true(70000, function() return done ~= nil end))
    local seen = {}
    for key, value in (done.stdout or ''):gmatch('([%w_]+)=([^\n]*)') do
        seen[key] = value
    end
    T.check('exactly share is named as the module that did not load', seen.failed, 'share')
    T.check('every other key is bound', seen.leader_ff, 'true')
    T.check('review is still a mode in Normal mode', seen.review, 'Mode: Review the diff, hunk by hunk')
    T.ok('and the Visual key is bound, to a function that fails when used and not when loaded',
        seen.visual_r ~= nil and seen.visual_r ~= '', seen)
    T.check('toggles work', seen.toggle, 'true')
    T.check('the statusline draws the file', seen.statusline, 'true')
    T.ok('with nothing on stderr that was not the module (' .. tostring(done.code) .. ')', done.code == 0, done.stderr)
end)
