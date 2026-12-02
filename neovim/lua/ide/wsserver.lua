-- A WebSocket server, and nothing else: the transport ide.share talks to
-- opencode over. It knows the handshake, framing, ping and close, and has no
-- idea what is said over it.
--
-- It is written here because nothing Neovim ships has one, and what it needs is
-- small. The messages are a line of JSON each and the one client is opencode's
-- TUI; the plugins that serve this protocol are written for Claude Code's way of
-- finding an editor, a lock file in ~/.claude/ide, which is the by-directory
-- route that cannot be tied to one desktop (hypr/pairing.lua has the story).
-- Neither socat nor a script on the side would do either: the selection has to
-- come out of the editor's own state as it changes, so the server has to be the
-- editor's.
--
-- SHA-1 is here too, which is the odd part. The handshake answers a key with
-- the SHA-1 of it, and Neovim has sha256() and no sha1. Shelling out to sha1sum
-- or openssl was the other way, and was left: a handshake that waits on a
-- process is a handshake with a second thing that can fail, and the hash is
-- forty lines over LuaJIT's `bit`, checked against the published vectors and
-- against sha1sum itself (tests/nvim/test_wsserver.lua).
--
-- WHO MAY CONNECT is decided here, because anything that can open a TCP
-- connection to 127.0.0.1 can open this one, and what it would hear is the file
-- you are editing and the text you have selected. opencode sends no credentials
-- when it is told the port by the environment (its client only sends a token
-- read from a lock file), so there is no token to ask for. Three things stand
-- in for it:
--
--   * Only the address 127.0.0.1 is bound, so nothing off the machine connects.
--   * A browser always sends an Origin header with a WebSocket, and a page you
--     are looking at can open a WebSocket to localhost: no Origin is the
--     difference between opencode's client (checked: it sends none) and any
--     web page, so a handshake that has one is refused. A page reaching the
--     server through a DNS name that resolves to 127.0.0.1 is caught the same
--     way, and by the Host header, which must name the loopback address.
--   * The user the other end runs as must be this one. The kernel says who owns
--     either end of a loopback connection in /proc/net/tcp, which is read on
--     every accept; a connection it cannot find there is refused too, since
--     "could not check" is not a reason to let someone in.
--
-- A peer that is refused is simply closed, with no HTTP answer: it has told us
-- nothing worth replying to. A handshake that is wrong in some other way gets
-- the status it deserves.
--
-- The server only ever *sends* what its owner gives it, and what arrives is
-- passed up as text for the owner to read. Frames from the client must be masked
-- and must not use extensions, as the standard says; anything else closes the
-- connection with the code the standard names. A message is limited to 64 KiB,
-- far above anything opencode says to an editor, so a peer cannot grow the
-- buffer without bound, and a client that stops reading is dropped once a
-- megabyte of output is waiting for it, since the selection changes every few
-- tens of milliseconds while the cursor moves and a dead client never drains.
--
-- Everything here runs in libuv callbacks, where the editor's API is closed to
-- us. The server uses none of it (vim.base64 and vim.uv are open), and the
-- owner's handlers are called as they are: they have to vim.schedule whatever
-- touches a buffer.

local uv = vim.uv
local bit = require('bit')
local band, bor, bxor, bnot, lshift, rshift, rol, tobit =
    bit.band, bit.bor, bit.bxor, bit.bnot, bit.lshift, bit.rshift, bit.rol, bit.tobit

local M = {}

local GUID = '258EAFA5-E914-47DA-95CA-C5AB0DC85B11'
local MAX_MESSAGE = 64 * 1024
local MAX_HEADER = 8 * 1024
local MAX_QUEUED = 1024 * 1024
local HANDSHAKE_MS = 5000
local MAX_CONNECTIONS = 8

----------------------------------------------------------------------------
-- SHA-1
----------------------------------------------------------------------------

--- The SHA-1 of a string, as 20 raw bytes.
---@param message string
---@return string
function M.sha1(message)
    local length = #message
    local bits = length * 8
    local high = math.floor(bits / 2 ^ 32)
    local low = bits % 2 ^ 32
    local padded = message .. '\128' .. string.rep('\0', (55 - length) % 64) .. string.char(
        band(rshift(high, 24), 255), band(rshift(high, 16), 255), band(rshift(high, 8), 255), band(high, 255),
        band(rshift(low, 24), 255), band(rshift(low, 16), 255), band(rshift(low, 8), 255), band(low, 255))

    local h0, h1, h2, h3, h4 = tobit(0x67452301), tobit(0xEFCDAB89), tobit(0x98BADCFE), tobit(0x10325476), tobit(0xC3D2E1F0)
    local w = {}
    for chunk = 1, #padded, 64 do
        for i = 0, 15 do
            local a, b, c, d = padded:byte(chunk + i * 4, chunk + i * 4 + 3)
            w[i] = bor(lshift(a, 24), lshift(b, 16), lshift(c, 8), d)
        end
        for i = 16, 79 do
            w[i] = rol(bxor(w[i - 3], w[i - 8], w[i - 14], w[i - 16]), 1)
        end

        local a, b, c, d, e = h0, h1, h2, h3, h4
        for i = 0, 79 do
            local f, k
            if i < 20 then
                f, k = bor(band(b, c), band(bnot(b), d)), tobit(0x5A827999)
            elseif i < 40 then
                f, k = bxor(b, c, d), tobit(0x6ED9EBA1)
            elseif i < 60 then
                f, k = bor(band(b, c), band(b, d), band(c, d)), tobit(0x8F1BBCDC)
            else
                f, k = bxor(b, c, d), tobit(0xCA62C1D6)
            end
            -- Five 32-bit values add up to well under 2^53, so the sum is exact
            -- in a double and tobit wraps it the way a 32-bit add would.
            local temp = tobit(rol(a, 5) + f + e + k + w[i])
            e, d, c, b, a = d, c, rol(b, 30), a, temp
        end
        h0, h1, h2, h3, h4 = tobit(h0 + a), tobit(h1 + b), tobit(h2 + c), tobit(h3 + d), tobit(h4 + e)
    end

    local out = {}
    for _, h in ipairs({ h0, h1, h2, h3, h4 }) do
        table.insert(out, string.char(band(rshift(h, 24), 255), band(rshift(h, 16), 255), band(rshift(h, 8), 255), band(h, 255)))
    end
    return table.concat(out)
end

--- The Sec-WebSocket-Accept that answers a Sec-WebSocket-Key.
---@param key string
---@return string
function M.accept_key(key)
    return vim.base64.encode(M.sha1(key .. GUID))
end

----------------------------------------------------------------------------
-- Frames
----------------------------------------------------------------------------

local function frame(opcode, payload)
    local n = #payload
    local header
    if n < 126 then
        header = string.char(0x80 + opcode, n)
    elseif n < 65536 then
        header = string.char(0x80 + opcode, 126, rshift(n, 8), band(n, 255))
    else
        header = string.char(0x80 + opcode, 127, 0, 0, 0, 0,
            band(rshift(n, 24), 255), band(rshift(n, 16), 255), band(rshift(n, 8), 255), band(n, 255))
    end
    return header .. payload
end

local function close_frame(code, reason)
    return frame(0x8, string.char(rshift(code, 8), band(code, 255)) .. (reason or ''):sub(1, 123))
end

-- In pieces, because string.char takes its arguments from the stack and a
-- payload of 64 KiB is more than that holds.
local function unmask(payload, mask)
    local keys = { mask:byte(1, 4) }
    local out = {}
    for start = 1, #payload, 2048 do
        local bytes = { payload:byte(start, math.min(start + 2047, #payload)) }
        for i = 1, #bytes do
            bytes[i] = bxor(bytes[i], keys[(start + i - 2) % 4 + 1])
        end
        table.insert(out, string.char(unpack(bytes)))
    end
    return table.concat(out)
end

----------------------------------------------------------------------------
-- The handshake
----------------------------------------------------------------------------

local function respond(status, extra)
    local text = {
        'HTTP/1.1 ' .. status,
        'Connection: close',
        'Content-Length: 0',
    }
    for _, line in ipairs(extra or {}) do
        table.insert(text, line)
    end
    return table.concat(text, '\r\n') .. '\r\n\r\n'
end

local function has_token(value, token)
    for part in (value or ''):gmatch('[^,]+') do
        if vim.trim(part):lower() == token then
            return true
        end
    end
    return false
end

--- Read a request that ends in a blank line. Returns the answer to write, and
--- whether the connection is accepted.
---@param text string
---@param port integer
---@return string answer
---@return boolean accepted
local function handshake(text, port)
    local request_line, rest = text:match('^([^\r\n]*)\r\n(.*)$')
    if not request_line then
        return respond('400 Bad Request'), false
    end
    local method, version = request_line:match('^(%u+) %S+ HTTP/(1%.[01])$')
    if not method then
        return respond('400 Bad Request'), false
    end
    if method ~= 'GET' or version ~= '1.1' then
        return respond('405 Method Not Allowed', { 'Allow: GET' }), false
    end

    local headers = {}
    for name, value in rest:gmatch('([^:\r\n]+):[ \t]*([^\r\n]*)\r\n') do
        name = name:lower()
        headers[name] = headers[name] and (headers[name] .. ', ' .. value) or value
    end

    -- A browser's, which is the one thing that tells it from opencode's client.
    if headers['origin'] then
        return respond('403 Forbidden'), false
    end
    -- And the name the request was sent to, for a page that got here by a DNS
    -- name of its own.
    local host = (headers['host'] or ''):lower()
    if host ~= ('127.0.0.1:%d'):format(port) and host ~= ('localhost:%d'):format(port) then
        return respond('403 Forbidden'), false
    end

    if not (has_token(headers['upgrade'], 'websocket') and has_token(headers['connection'], 'upgrade')) then
        return respond('400 Bad Request'), false
    end
    if headers['sec-websocket-version'] ~= '13' then
        return respond('426 Upgrade Required', { 'Sec-WebSocket-Version: 13' }), false
    end
    local key = headers['sec-websocket-key']
    local decoded_ok, decoded = pcall(vim.base64.decode, key or '')
    if not key or not decoded_ok or #decoded ~= 16 then
        return respond('400 Bad Request'), false
    end

    local answer = {
        'HTTP/1.1 101 Switching Protocols',
        'Upgrade: websocket',
        'Connection: Upgrade',
        'Sec-WebSocket-Accept: ' .. M.accept_key(key),
    }
    -- A client that asks for a subprotocol and is given none may drop the
    -- connection, and the one the Claude Code protocol asks for is `mcp`.
    if has_token(headers['sec-websocket-protocol'], 'mcp') then
        table.insert(answer, 'Sec-WebSocket-Protocol: mcp')
    end
    return table.concat(answer, '\r\n') .. '\r\n\r\n', true
end

----------------------------------------------------------------------------
-- Who is on the other end
----------------------------------------------------------------------------

local function own_uid()
    local file = io.open('/proc/self/status', 'r')
    if not file then
        return nil
    end
    local text = file:read('*a')
    file:close()
    return tonumber(text:match('\nUid:%s+(%d+)'))
end

-- The user who owns the socket at the other end of a loopback connection:
-- the row of /proc/net/tcp whose local side is the peer's port and whose remote
-- side is ours. Nil when there is no such row, or nothing to read it from.
local function peer_uid(path, peer_port, own_port)
    local file = io.open(path, 'r')
    if not file then
        return nil
    end
    local want_local = ('0100007F:%04X'):format(peer_port)
    local want_remote = ('0100007F:%04X'):format(own_port)
    for line in file:lines() do
        local from, to, uid = line:match('^%s*%d+:%s+(%x+:%x+)%s+(%x+:%x+)%s+%x+%s+%S+%s+%S+%s+%S+%s+(%d+)')
        if from == want_local and to == want_remote then
            file:close()
            return tonumber(uid)
        end
    end
    file:close()
    return nil
end

----------------------------------------------------------------------------
-- A connection
----------------------------------------------------------------------------

local Conn = {}
Conn.__index = Conn

function Conn:write(data, after)
    if self.closed or self.tcp:is_closing() then
        return false
    end
    if self.tcp:get_write_queue_size() > MAX_QUEUED then
        self:destroy()
        return false
    end
    self.tcp:write(data, function(err)
        if err then
            self:destroy()
        elseif after then
            after()
        end
    end)
    return true
end

--- Send a text message. False if the connection is not open.
---@param text string
---@return boolean
function Conn:send(text)
    if self.state ~= 'open' then
        return false
    end
    return self:write(frame(0x1, text))
end

--- Say goodbye with a status code, and close when it has been sent.
---@param code? integer  1000 by default
---@param reason? string
function Conn:close(code, reason)
    if self.closed then
        return
    end
    if self.state ~= 'open' then
        return self:destroy()
    end
    self.state = 'closing'
    if not self:write(close_frame(code or 1000, reason), function() self:destroy() end) then
        self:destroy()
    end
end

function Conn:destroy()
    if self.closed then
        return
    end
    self.closed = true
    if self.timer then
        self.timer:stop()
        self.timer:close()
        self.timer = nil
    end
    pcall(self.tcp.read_stop, self.tcp)
    if not self.tcp:is_closing() then
        self.tcp:close()
    end
    self.server.conns[self] = nil
    if self.opened then
        self.server:emit('on_close', self)
    end
end

local function process_frames(conn)
    while not conn.closed and conn.state == 'open' do
        local buffer = conn.buffer
        if #buffer < 2 then
            return
        end
        local b1, b2 = buffer:byte(1, 2)
        local fin = band(b1, 0x80) ~= 0
        local opcode = band(b1, 0x0F)
        local length = band(b2, 0x7F)
        local at = 3

        if band(b1, 0x70) ~= 0 or band(b2, 0x80) == 0 then
            -- An extension nobody agreed to, or a client frame that is not masked.
            return conn:close(1002, 'protocol error')
        end
        if length == 126 then
            if #buffer < 4 then
                return
            end
            local hi, lo = buffer:byte(3, 4)
            length, at = hi * 256 + lo, 5
        elseif length == 127 then
            if #buffer < 10 then
                return
            end
            local bytes = { buffer:byte(3, 10) }
            if bytes[1] ~= 0 or bytes[2] ~= 0 or bytes[3] ~= 0 or bytes[4] ~= 0 then
                return conn:close(1009, 'too big')
            end
            length, at = ((bytes[5] * 256 + bytes[6]) * 256 + bytes[7]) * 256 + bytes[8], 11
        end
        if length > MAX_MESSAGE then
            return conn:close(1009, 'too big')
        end
        if opcode >= 0x8 and (not fin or length > 125) then
            return conn:close(1002, 'protocol error')
        end
        if #buffer < at + 3 + length then
            return
        end

        local payload = unmask(buffer:sub(at + 4, at + 3 + length), buffer:sub(at, at + 3))
        conn.buffer = buffer:sub(at + 4 + length)

        if opcode == 0x8 then
            return conn:close(#payload >= 2 and (payload:byte(1) * 256 + payload:byte(2)) or 1000)
        elseif opcode == 0x9 then
            conn:write(frame(0xA, payload))
        elseif opcode == 0xA then
            -- An unsolicited pong is allowed, and means nothing.
        elseif opcode == 0x1 or opcode == 0x0 then
            if opcode == 0x1 then
                conn.fragments = { payload }
                conn.fragment_size = #payload
            elseif conn.fragments then
                table.insert(conn.fragments, payload)
                conn.fragment_size = conn.fragment_size + #payload
            else
                return conn:close(1002, 'protocol error')
            end
            if conn.fragment_size > MAX_MESSAGE then
                return conn:close(1009, 'too big')
            end
            if fin then
                local text = table.concat(conn.fragments)
                conn.fragments = nil
                conn.server:emit('on_message', conn, text)
            end
        else
            -- Binary, or an opcode that does not exist.
            return conn:close(opcode == 0x2 and 1003 or 1002, 'unsupported')
        end
    end
end

local function on_data(conn, chunk)
    -- A connection that is being refused or closed has said all it is going to
    -- be listened to for, and its buffer should not keep growing meanwhile.
    if conn.state ~= 'handshake' and conn.state ~= 'open' then
        return
    end
    conn.buffer = conn.buffer .. chunk

    if conn.state == 'handshake' then
        local finish = conn.buffer:find('\r\n\r\n', 1, true)
        if not finish then
            if #conn.buffer > MAX_HEADER then
                conn:write(respond('431 Request Header Fields Too Large'), function() conn:destroy() end)
                conn.state = 'refused'
            end
            return
        end
        local request = conn.buffer:sub(1, finish + 3)
        conn.buffer = conn.buffer:sub(finish + 4)

        local answer, accepted = handshake(request, conn.server.port)
        if not accepted then
            conn.state = 'refused'
            conn:write(answer, function() conn:destroy() end)
            return
        end

        if conn.timer then
            conn.timer:stop()
        end
        conn.state = 'open'
        conn.opened = true
        conn:write(answer)
        conn.server:emit('on_open', conn)
    end

    if conn.state == 'open' then
        process_frames(conn)
    end
end

----------------------------------------------------------------------------
-- The server
----------------------------------------------------------------------------

local Server = {}
Server.__index = Server

function Server:emit(name, ...)
    local handler = self.opts[name]
    if not handler then
        return
    end
    local ok, err = pcall(handler, ...)
    if not ok then
        vim.schedule(function()
            vim.notify(('ide.wsserver: %s raised: %s'):format(name, tostring(err)), vim.log.levels.ERROR)
        end)
    end
end

local function accept(server)
    local tcp = uv.new_tcp()
    if not server.tcp:accept(tcp) then
        tcp:close()
        return
    end

    local peer, own = tcp:getpeername(), tcp:getsockname()
    local count = 0
    for _ in pairs(server.conns) do
        count = count + 1
    end

    local refuse = count >= (server.opts.max_connections or MAX_CONNECTIONS)
        or not (peer and own and peer.ip == '127.0.0.1')
    if not refuse then
        local uid = peer_uid(server.opts.proc_net_tcp or '/proc/net/tcp', peer.port, own.port)
        refuse = uid == nil or uid ~= server.uid
    end
    if refuse then
        tcp:close()
        return
    end

    tcp:nodelay(true)
    local conn = setmetatable({
        server = server,
        tcp = tcp,
        peer = peer,
        state = 'handshake',
        buffer = '',
    }, Conn)
    server.conns[conn] = true

    -- A connection that never finishes its request is a descriptor held for
    -- nothing; there are only a handful to hand out.
    conn.timer = uv.new_timer()
    conn.timer:start(server.opts.handshake_ms or HANDSHAKE_MS, 0, function()
        if conn.state == 'handshake' then
            conn:destroy()
        end
    end)

    tcp:read_start(function(err, chunk)
        if err or not chunk then
            return conn:destroy()
        end
        on_data(conn, chunk)
    end)
end

--- Every connection that has finished its handshake.
---@return table[]
function Server:connections()
    local open = {}
    for conn in pairs(self.conns) do
        if conn.state == 'open' then
            table.insert(open, conn)
        end
    end
    return open
end

--- Send a text message to every open connection. Returns how many it went to.
---@param text string
---@return integer
function Server:broadcast(text)
    local sent = 0
    for _, conn in ipairs(self:connections()) do
        if conn:send(text) then
            sent = sent + 1
        end
    end
    return sent
end

--- Stop listening and tell every client it is going away.
function Server:close()
    if self.closed then
        return
    end
    self.closed = true
    if not self.tcp:is_closing() then
        self.tcp:close()
    end
    for conn in pairs(self.conns) do
        conn:close(1001, 'going away')
    end
end

--- Start listening. `opts.port` may be 0 for any free one, and is then in
--- `server.port`. The handlers are `on_open(conn)`, `on_message(conn, text)` and
--- `on_close(conn)`, each called from a libuv callback.
---
--- Returns the server, or nil and why: "EADDRINUSE: address already in use" is
--- the one to expect, since libuv reports a busy port from listen and not bind.
---@param opts { port: integer, host?: string, on_open?: function, on_message?: function, on_close?: function, max_connections?: integer, handshake_ms?: integer, proc_net_tcp?: string, uid?: integer }
---@return table? server
---@return string? err
function M.listen(opts)
    local uid = opts.uid or own_uid()
    if not uid then
        return nil, 'could not tell which user this is'
    end

    local tcp = uv.new_tcp()
    local bound, bind_err = tcp:bind(opts.host or '127.0.0.1', opts.port)
    if not bound then
        tcp:close()
        return nil, bind_err
    end

    local server = setmetatable({ opts = opts, tcp = tcp, conns = {}, uid = uid }, Server)
    local listening, listen_err = tcp:listen(16, function(err)
        if not err then
            accept(server)
        end
    end)
    if not listening then
        tcp:close()
        return nil, listen_err
    end
    server.port = tcp:getsockname().port
    return server
end

return M
