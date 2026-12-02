-- env: bare
-- ide.wsserver, the WebSocket server ide.share talks to opencode over: the hash
-- the handshake needs, who is let in, and what happens to what arrives.
--
-- Most of it is tested against a client written here, on libuv, because that is
-- the only way to send what a well-behaved client never would: a frame that is
-- not masked, a header a browser would add, a message cut into single bytes.
-- That would prove a server agrees with the client that tested it and with
-- nobody else, so the last scenario runs the real thing: opencode's own
-- WebSocket client, which is Bun's, started through `opencode -e` with
-- BUN_BE_BUN=1. It is skipped, loudly, when opencode is not installed.

local T = dofile(os.getenv('NVIM_TESTS') .. '/lib.lua')
package.path = os.getenv('NVIM_LUA') .. '/?.lua;' .. package.path

local uv = vim.uv
local ws = require('ide.wsserver')

local function hex(raw)
    return (raw:gsub('.', function(c) return ('%02x'):format(c:byte()) end))
end

----------------------------------------------------------------------------
-- A client
----------------------------------------------------------------------------

local client = dofile(os.getenv('NVIM_TESTS') .. '/wsclient.lua')(T)
local MASK = client.MASK
local client_frame = client.frame
local connect = client.connect

--- A server that writes down what happens to it.
local function serve(opts)
    local seen = { opened = 0, closed = 0, messages = {}, conns = {} }
    opts = opts or {}
    opts.port = opts.port or 0
    opts.on_open = opts.on_open or function(conn)
        seen.opened = seen.opened + 1
        table.insert(seen.conns, conn)
    end
    opts.on_message = opts.on_message or function(_, text)
        table.insert(seen.messages, text)
    end
    opts.on_close = opts.on_close or function()
        seen.closed = seen.closed + 1
    end
    local server, err = ws.listen(opts)
    assert(server, tostring(err))
    return server, seen
end

--- A client that is connected and has finished the handshake.
local function open(server)
    return client.open(server.port)
end

----------------------------------------------------------------------------
T.section('SHA-1 gives the published answers')
T.check('the empty string', hex(ws.sha1('')), 'da39a3ee5e6b4b0d3255bfef95601890afd80709')
T.check('abc', hex(ws.sha1('abc')), 'a9993e364706816aba3e25717850c26c9cd0d89d')
T.check('the two-block message of RFC 3174',
    hex(ws.sha1('abcdbcdecdefdefgefghfghighijhijkijkljklmklmnlmnomnopnopq')),
    '84983e441c3bd26ebaae4aa1f95129e5e54670f1')
T.check('a million a, which is 15625 blocks', hex(ws.sha1(string.rep('a', 1000000))),
    '34aa973cd4c4daa4f61eeb2bdbad27316534016f')
T.check('the example key of RFC 6455 gets its example answer',
    ws.accept_key('dGhlIHNhbXBsZSBub25jZQ=='), 's3pPLMBiTxaQ9kYGzzhZRbK+xOo=')

if vim.fn.executable('sha1sum') == 1 then
    -- Lengths either side of every padding boundary, and bytes of every value:
    -- the places a hash written by hand goes wrong are the ones the vectors above
    -- do not reach.
    local mismatches = {}
    math.randomseed(42)
    for _, length in ipairs({ 1, 54, 55, 56, 57, 63, 64, 65, 119, 120, 127, 128, 129, 300, 1000 }) do
        local bytes = {}
        for i = 1, length do
            bytes[i] = string.char(math.random(0, 255))
        end
        local message = table.concat(bytes)
        local out = vim.system({ 'sha1sum' }, { stdin = message, text = true }):wait()
        if out.stdout:match('^%x+') ~= hex(ws.sha1(message)) then
            table.insert(mismatches, length)
        end
    end
    T.check('and the same as sha1sum for random bytes at every awkward length', mismatches, {})
else
    print('  SKIPPED: sha1sum is not installed, so the random cross-check did not run')
end

----------------------------------------------------------------------------
T.section('the handshake')
do
    local server, seen = serve()
    local c = connect(server.port)
    c:request({ 'Sec-WebSocket-Extensions: permessage-deflate; client_max_window_bits' })
    local status, headers = c:response()
    T.check('answers 101', status, 101)
    T.check('with the accept key of the RFC example', headers['sec-websocket-accept'], 's3pPLMBiTxaQ9kYGzzhZRbK+xOo=')
    T.check('upgrading to websocket', { headers['upgrade'], headers['connection'] }, { 'websocket', 'Upgrade' })
    T.check('and accepting no extension: frames are plain', headers['sec-websocket-extensions'], nil)
    T.check('and no subprotocol that was not asked for', headers['sec-websocket-protocol'], nil)
    T.ok('the owner is told', T.wait(1000, function() return seen.opened == 1 end))
    T.check('the server lists it', #server:connections(), 1)
    c:close()
    T.ok('and is told when it goes', T.wait(1000, function() return seen.closed == 1 end))
    T.check('the list is empty again', #server:connections(), 0)

    local named = connect(server.port)
    named:request({ 'Sec-WebSocket-Protocol: mcp' })
    local _, named_headers = named:response()
    T.check('mcp, which a client of the Claude Code protocol asks for, is agreed to',
        named_headers['sec-websocket-protocol'], 'mcp')
    named:close()

    local other = connect(server.port)
    other:request({ 'Sec-WebSocket-Protocol: chat' })
    local _, other_headers = other:response()
    T.check('another subprotocol is not echoed', other_headers['sec-websocket-protocol'], nil)
    other:close()

    local localhost = connect(server.port)
    localhost:request({}, { host = 'localhost:' .. server.port })
    T.check('Host may name localhost', (localhost:response()), 101)
    localhost:close()

    local bare = connect(server.port)
    bare:send('GET /anything HTTP/1.1\r\nHost: 127.0.0.1:' .. server.port ..
        '\r\nUpgrade: WebSocket\r\nConnection: keep-alive, Upgrade\r\nSec-WebSocket-Version: 13\r\n' ..
        'Sec-WebSocket-Key: dGhlIHNhbXBsZSBub25jZQ==\r\n\r\n')
    T.check('any path, header names in any case and a Connection of several tokens are accepted',
        (bare:response()), 101)
    bare:close()
    server:close()
end

----------------------------------------------------------------------------
T.section('who is refused')
do
    local server, seen = serve()

    local function refused(label, want, extra, opts)
        local c = connect(server.port)
        c:request(extra, opts)
        local status = c:response()
        T.check(label, status, want)
        c:close()
    end

    refused('a page in a browser, which always sends an Origin', 403, { 'Origin: https://example.com' })
    refused('even an Origin of the local machine: that is a page too', 403, { 'Origin: http://localhost:3000' })
    refused('a request sent to some other name than the loopback address', 403, {}, { host = 'evil.example:' .. server.port })
    refused('or to the right name and the wrong port', 403, {}, { host = '127.0.0.1:1' })
    refused('a bad key', 400, {}, { key = 'not base64!' })
    refused('a key that is base64 but not 16 bytes', 400, {}, { key = 'YWJj' })
    refused('another protocol version, saying which is spoken', 426, { 'Sec-WebSocket-Version: 8' })

    local plain = connect(server.port)
    plain:send('GET / HTTP/1.1\r\nHost: 127.0.0.1:' .. server.port .. '\r\n\r\n')
    T.check('a request that is not an upgrade', (plain:response()), 400)
    plain:close()

    local post = connect(server.port)
    post:send('POST / HTTP/1.1\r\nHost: 127.0.0.1:' .. server.port .. '\r\n\r\n')
    T.check('a POST', (post:response()), 405)
    post:close()

    local old = connect(server.port)
    old:send('GET / HTTP/1.0\r\nHost: 127.0.0.1:' .. server.port .. '\r\n\r\n')
    T.check('HTTP/1.0', (old:response()), 405)
    old:close()

    local junk = connect(server.port)
    junk:send('\0\1\2\3 not http at all\r\n\r\n')
    T.check('something that is not HTTP at all', (junk:response()), 400)
    junk:close()

    local long = connect(server.port)
    long:send('GET / HTTP/1.1\r\nX-Padding: ' .. string.rep('a', 9000))
    T.check('a header that never ends is cut off', (long:response()), 431)
    long:close()

    T.check('none of them was ever opened', seen.opened, 0)
    local c = open(server)
    T.check('and the server is still serving', c.status, 101)
    c:close()
    server:close()
end

----------------------------------------------------------------------------
T.section('who is let in')
do
    local own_uid = tonumber(io.open('/proc/self/status'):read('*a'):match('\nUid:%s+(%d+)'))

    local function free_port()
        local t = uv.new_tcp()
        t:bind('127.0.0.1', 0)
        local port = t:getsockname().port
        t:close()
        return port
    end

    local function proc_file(server_port, client_port, uid)
        local path = vim.fn.tempname()
        vim.fn.writefile({
            '  sl  local_address rem_address   st tx_queue rx_queue tr tm->when retrnsmt   uid  timeout inode',
            '   0: 0100007F:1F90 00000000:0000 0A 00000000:00000000 00:00000000 00000000     0        0 1 1 0000000000000000 100 0 0 10 0',
            ('   1: 0100007F:%04X 0100007F:%04X 01 00000000:00000000 00:00000000 00000000  %d        0 12345 1 0000000000000000 20 4 30 10 -1')
                :format(client_port, server_port, uid),
        }, path)
        return path
    end

    local function connects(opts, uid_in_file)
        local server, seen = serve(opts)
        local client_port = free_port()
        if uid_in_file then
            server.opts.proc_net_tcp = proc_file(server.port, client_port, uid_in_file)
        end
        local c = connect(server.port, client_port)
        c:request()
        local status = c:response()
        c:close()
        server:close()
        return status
    end

    T.check('a connection of this user, by the real /proc/net/tcp', connects({}), 101)
    T.check('one the table says belongs to this user, in the table\'s own format', connects({}, own_uid), 101)
    T.check('one the table says belongs to someone else is closed without an answer',
        connects({}, own_uid + 1), nil)

    local server, seen = serve({ proc_net_tcp = '/nonexistent/net/tcp' })
    local c = connect(server.port)
    c:request()
    T.check('a table that cannot be read lets nobody in', (c:response()), nil)
    c:close()
    server:close()

    server = serve({ uid = own_uid + 1 })
    c = connect(server.port)
    c:request()
    T.check('and a server that runs as someone else lets a connection of this user in no more',
        (c:response()), nil)
    c:close()
    server:close()

    server = serve({ proc_net_tcp = proc_file(1, 1, own_uid) })
    c = connect(server.port)
    c:request()
    T.check('a table with no row for this connection lets nobody in', (c:response()), nil)
    c:close()
    server:close()
end

----------------------------------------------------------------------------
T.section('what a client sends')
do
    local server, seen = serve()
    local c = open(server)
    local function received(n) return T.wait(1000, function() return #seen.messages >= n end) end

    c:send(client_frame(0x1, 'hello'))
    T.ok('a text message arrives', received(1))
    T.check('as it was written', seen.messages[1], 'hello')

    for i, length in ipairs({ 0, 125, 126, 300, 65535 }) do
        local text = string.rep(string.char(65 + i), length)
        c:send(client_frame(0x1, text))
        received(1 + i)
        T.check(('%d bytes, which takes the %s length'):format(length, length < 126 and '7-bit' or '16-bit'),
            seen.messages[1 + i], text)
    end
    local unicode = 'æøå 😀 — ok'
    c:send(client_frame(0x1, unicode))
    received(7)
    T.check('multibyte text is not touched', seen.messages[7], unicode)

    c:send(client_frame(0x1, 'in ', { fin = false }) .. client_frame(0x0, 'three ', { fin = false }) .. client_frame(0x0, 'pieces'))
    received(8)
    T.check('a message in three fragments is one', seen.messages[8], 'in three pieces')

    local framed = client_frame(0x1, 'one byte at a time')
    for i = 1, #framed do
        c:send(framed:sub(i, i))
        vim.wait(2)
    end
    received(9)
    T.check('a frame that arrives a byte at a time is put together', seen.messages[9], 'one byte at a time')

    c:send(client_frame(0x1, 'first') .. client_frame(0x1, 'second'))
    received(11)
    T.check('two frames in one packet are two messages', { seen.messages[10], seen.messages[11] }, { 'first', 'second' })

    c:send(client_frame(0x9, 'are you there'))
    local opcode, payload = c:frame()
    T.check('a ping is answered with a pong', { opcode, payload }, { 0xA, 'are you there' })
    c:send(client_frame(0xA, 'unasked'))
    c:send(client_frame(0x1, 'still open'))
    received(12)
    T.check('a pong nobody asked for is ignored', seen.messages[12], 'still open')

    c:send(client_frame(0x8, '\3\232bye'))
    opcode, payload = c:frame()
    T.check('a close is answered with the same code', { opcode, payload:byte(1) * 256 + payload:byte(2) }, { 0x8, 1000 })
    T.ok('and the connection ends', T.wait(1000, function() return c.closed end))
    T.ok('the owner is told', T.wait(1000, function() return seen.closed == 1 end))
    c:close()

    local function refused_with(label, code, raw)
        local peer = open(server)
        peer:send(raw)
        local op, body = peer:frame()
        T.check(label, { op, body and (body:byte(1) * 256 + body:byte(2)) }, { 0x8, code })
        T.ok('and the connection ends', T.wait(1000, function() return peer.closed end))
        peer:close()
    end
    local before = #seen.messages
    refused_with('a frame that is not masked is a protocol error', 1002, client_frame(0x1, 'x', { unmasked = true }))
    refused_with('so is a reserved bit', 1002, client_frame(0x1, 'x', { rsv = 0x40 }))
    refused_with('a continuation of nothing', 1002, client_frame(0x0, 'x'))
    refused_with('a ping in pieces', 1002, client_frame(0x9, 'x', { fin = false }))
    refused_with('a control frame that is too long', 1002, client_frame(0x9, string.rep('x', 126)))
    refused_with('an opcode that does not exist', 1002, client_frame(0x3, 'x'))
    refused_with('a binary message is not understood', 1003, client_frame(0x2, 'x'))
    refused_with('a message past the limit is too big', 1009, client_frame(0x1, string.rep('x', 65537)))
    refused_with('and so is one that says it will be, before it is sent', 1009,
        string.char(0x81, 0xFF, 0, 0, 0, 0, 0, 1, 0, 1) .. MASK)
    refused_with('a length that does not fit in four bytes', 1009,
        string.char(0x81, 0xFF, 0, 0, 0, 1, 0, 0, 0, 0) .. MASK)
    refused_with('fragments that add up to too much', 1009,
        client_frame(0x1, string.rep('x', 40000), { fin = false }) .. client_frame(0x0, string.rep('x', 40000)))
    T.check('none of that reached the owner as a message', #seen.messages, before)
    server:close()
end

----------------------------------------------------------------------------
T.section('what the server sends')
do
    local server, seen = serve()
    local c = open(server)
    local conn = seen.conns[1]

    for _, length in ipairs({ 0, 5, 125, 126, 65535, 65536, 200000 }) do
        local text = string.rep('s', length)
        conn:send(text)
        local opcode, payload = c:frame()
        T.check(('%d bytes arrive whole, as text'):format(length), { opcode, #payload }, { 0x1, length })
    end
    conn:send('æøå 😀')
    local _, payload = c:frame()
    T.check('multibyte text is not touched', payload, 'æøå 😀')

    local second = open(server)
    T.check('a second client is a second connection', #server:connections(), 2)
    T.check('broadcast reaches both', server:broadcast('to all'), 2)
    local _, first_got = c:frame()
    local _, second_got = second:frame()
    T.check('and each gets it', { first_got, second_got }, { 'to all', 'to all' })
    second:close()
    T.ok('a client that left is not counted', T.wait(1000, function() return #server:connections() == 1 end))
    T.check('broadcast now reaches one', server:broadcast('to one'), 1)

    c:close()
    T.ok('with none left', T.wait(1000, function() return #server:connections() == 0 end))
    T.check('broadcast reaches nobody and says so', server:broadcast('nobody'), 0)
    T.check('sending to a connection that has gone is refused', conn:send('late'), false)
    server:close()
end

----------------------------------------------------------------------------
T.section('closing, and what is held')
do
    local server, seen = serve()
    local c = open(server)
    local port = server.port
    server:close()
    local opcode, payload = c:frame()
    T.check('closing the server tells a client it is going away',
        { opcode, payload and (payload:byte(1) * 256 + payload:byte(2)) }, { 0x8, 1001 })
    T.ok('and ends its connection', T.wait(1000, function() return c.closed end))
    T.ok('the owner is told', T.wait(1000, function() return seen.closed == 1 end))
    c:close()

    local again, err = ws.listen({ port = port })
    T.ok('the port is free to be bound again at once (' .. tostring(err) .. ')', again ~= nil)

    local rival, why = ws.listen({ port = port })
    T.check('a second server on a port in use does not start', rival, nil)
    T.ok('and says why, in libuv\'s words', tostring(why):find('EADDRINUSE', 1, true) ~= nil, why)
    local survivor = open(again)
    T.check('and the first is not disturbed', survivor.status, 101)
    survivor:close()
    again:close()
    again:close()
    T.ok('closing twice is harmless', true)

    local full, full_seen = serve({ max_connections = 2 })
    local one, two = open(full), open(full)
    local three = connect(full.port)
    three:request()
    T.check('a connection past the limit is closed without an answer', (three:response()), nil)
    T.check('the others are untouched', { one.status, two.status }, { 101, 101 })
    one:close()
    T.ok('and a place that is freed can be taken', T.wait(1000, function() return #full:connections() == 1 end))
    local four = open(full)
    T.check('by the next', four.status, 101)
    for _, peer in ipairs({ two, three, four }) do peer:close() end
    full:close()

    local slow, slow_seen = serve({ handshake_ms = 200 })
    local idle = connect(slow.port)
    T.ok('a connection that never sends its request is let go', T.wait(2000, function() return idle.closed end))
    local halting = connect(slow.port)
    halting:send('GET / HTTP/1.1\r\nHost: ')
    T.ok('and so is one that starts and does not finish', T.wait(2000, function() return halting.closed end))
    local prompt = open(slow)
    vim.wait(400)
    T.ok('while one that completed its handshake is kept past that time', not prompt.closed)
    idle:close(); halting:close(); prompt:close()
    slow:close()

    local flood, flood_seen = serve()
    local deaf = open(flood)
    deaf.tcp:read_stop()
    local conn = flood_seen.conns[1]
    local block = string.rep('x', 60000)
    local sent = 0
    while sent < 2000 and not conn.closed do
        conn:send(block)
        sent = sent + 1
        if sent % 20 == 0 then
            vim.wait(1)
        end
    end
    T.ok(('a client that stops reading is dropped, after %d messages of 60 KB'):format(sent), conn.closed == true)
    local healthy = open(flood)
    T.check('and the server serves the next one', healthy.status, 101)
    deaf:close(); healthy:close()
    flood:close()
end

----------------------------------------------------------------------------
T.section("opencode's own client (Bun's WebSocket)")
if vim.fn.executable('opencode') ~= 1 then
    print('  SKIPPED: opencode is not installed, so its own WebSocket client did not run')
else
    -- `seen` is made before the server, so that the handlers close over it: in
    -- `local server, seen = serve({ ... })` a name in the table is not yet the
    -- local being declared, and a handler that used it failed inside the server,
    -- where its error is caught and the test saw only a client that heard nothing.
    local seen = { closed = 0, messages = {} }
    local server = serve({
        on_open = function(conn)
            conn:send('welcome')
            conn:send(string.rep('y', 100000))
        end,
        on_message = function(conn, text)
            table.insert(seen.messages, #text)
            conn:send('got ' .. #text)
        end,
        on_close = function()
            seen.closed = seen.closed + 1
        end,
    })
    local script = [[
const ws = new WebSocket(`ws://127.0.0.1:${process.env.PORT}`)
const events = []
ws.onopen = () => { ws.send(JSON.stringify({ hello: "from bun" })); ws.send("x".repeat(60000)) }
ws.onmessage = (e) => {
  const text = String(e.data)
  events.push(text.length > 200 ? "big:" + text.length : text)
  if (events.length === 4) ws.close(1000)
}
ws.onclose = (e) => { console.log(JSON.stringify({ events, code: e.code })); process.exit(0) }
setTimeout(() => { console.log("timeout " + JSON.stringify(events)); process.exit(2) }, 8000)
]]
    local out = vim.system({ 'opencode', '-e', script }, {
        env = { BUN_BE_BUN = '1', PORT = tostring(server.port) },
        text = true,
    }):wait(15000)
    local ok, result = pcall(vim.json.decode, vim.trim(out.stdout or ''))
    T.ok('the client ran and said what it saw', ok, { out.stdout, out.stderr })
    if ok then
        T.check('welcome, then 100 KB, then an answer to each of its two messages', result.events,
            { 'welcome', 'big:100000', 'got 20', 'got 60000' })
        T.check('it closed with 1000, and was answered', result.code, 1000)
    end
    T.check('the server read both of its messages, one of them 60 KB', seen.messages, { 20, 60000 })
    T.ok('and was told it had gone', T.wait(1000, function() return seen.closed == 1 end))
    server:close()
end

T.finish()
