-- A WebSocket client for the tests of ide.wsserver and ide.share, written on
-- libuv, because it has to be able to send what a well-behaved client never
-- would: a frame that is not masked, a header a browser would add, a message cut
-- into single bytes. The other half of the proof is opencode's own client (Bun's
-- WebSocket), which test_wsserver.lua and test_share.lua run through
-- `opencode -e`; a server that agrees only with the client that tested it agrees
-- with nobody else.
--
--   local ws = dofile(os.getenv('NVIM_TESTS') .. '/wsclient.lua')(T)
--   local c = ws.open(port)         connected, request sent, 101 read
--   c:json()                        the next message, decoded; nil if none came
--   c:send_json({ ... })            a masked text frame
--
-- Not a test: it has no first-line `env:` and test_nvim.sh only runs test_*.lua.

return function(T)
    local uv = vim.uv
    local bit = require('bit')

    local M = {}

    local MASK = '\55\250\33\61'
    M.MASK = MASK

    local function mask(payload)
        local out = {}
        for i = 1, #payload do
            out[i] = string.char(bit.bxor(payload:byte(i), MASK:byte((i - 1) % 4 + 1)))
        end
        return table.concat(out)
    end

    --- A frame as a client sends it: masked, unless opts.unmasked.
    ---@param opcode integer
    ---@param payload string
    ---@param opts? { fin?: boolean, rsv?: integer, unmasked?: boolean }
    ---@return string
    function M.frame(opcode, payload, opts)
        opts = opts or {}
        local first = (opts.fin == false and 0 or 0x80) + (opts.rsv or 0) + opcode
        local flag = opts.unmasked and 0 or 0x80
        local n = #payload
        local header
        if n < 126 then
            header = string.char(first, flag + n)
        elseif n < 65536 then
            header = string.char(first, flag + 126, math.floor(n / 256), n % 256)
        else
            header = string.char(first, flag + 127, 0, 0, 0, 0,
                math.floor(n / 16777216) % 256, math.floor(n / 65536) % 256, math.floor(n / 256) % 256, n % 256)
        end
        if opts.unmasked then
            return header .. payload
        end
        return header .. MASK .. mask(payload)
    end

    --- Connect, optionally from a given local port. Nothing is sent.
    ---@param port integer
    ---@param bind_port? integer
    function M.connect(port, bind_port)
        local c = { data = '', closed = false, connected = false, port = port }
        c.tcp = uv.new_tcp()
        if bind_port then
            c.tcp:bind('127.0.0.1', bind_port)
        end
        c.tcp:connect('127.0.0.1', port, function(err)
            if err then
                c.closed = true
                return
            end
            c.connected = true
            c.tcp:read_start(function(read_err, chunk)
                if read_err or not chunk then
                    c.closed = true
                    return
                end
                c.data = c.data .. chunk
            end)
        end)
        T.wait(2000, function() return c.connected or c.closed end)

        function c:send(raw)
            if not self.tcp:is_closing() then
                self.tcp:write(raw)
            end
        end

        function c:request(extra, opts)
            opts = opts or {}
            local lines = {
                'GET / HTTP/1.1',
                'Host: ' .. (opts.host or ('127.0.0.1:' .. port)),
                'Connection: Upgrade',
                'Upgrade: websocket',
                'Sec-WebSocket-Version: 13',
                'Sec-WebSocket-Key: ' .. (opts.key or 'dGhlIHNhbXBsZSBub25jZQ=='),
            }
            for _, line in ipairs(extra or {}) do
                table.insert(lines, line)
            end
            self:send(table.concat(lines, '\r\n') .. '\r\n\r\n')
        end

        --- The answer to the request: status, and the headers with their names in
        --- lower case. Nil if the connection ended without one.
        function c:response()
            T.wait(2000, function() return self.data:find('\r\n\r\n', 1, true) or self.closed end)
            local finish = self.data:find('\r\n\r\n', 1, true)
            if not finish then
                return nil
            end
            local text = self.data:sub(1, finish + 3)
            self.data = self.data:sub(finish + 4)
            local headers = {}
            for name, value in text:gmatch('\r\n([^:\r\n]+):%s*([^\r\n]*)') do
                headers[name:lower()] = value
            end
            return tonumber(text:match('^HTTP/1.1 (%d+)')), headers
        end

        --- The next frame the server sent: opcode and payload. Nil if none came
        --- within `wait` milliseconds (3000 by default) or the connection ended.
        function c:frame(wait)
            local function whole()
                if #self.data < 2 then
                    return nil
                end
                local length = self.data:byte(2)
                local at = 3
                if length == 126 then
                    if #self.data < 4 then return nil end
                    length, at = self.data:byte(3) * 256 + self.data:byte(4), 5
                elseif length == 127 then
                    if #self.data < 10 then return nil end
                    local b = { self.data:byte(3, 10) }
                    length, at = ((b[5] * 256 + b[6]) * 256 + b[7]) * 256 + b[8], 11
                end
                return #self.data >= at - 1 + length and { length = length, at = at } or nil
            end
            T.wait(wait or 3000, function() return whole() ~= nil or self.closed end)
            local shape = whole()
            if not shape then
                return nil
            end
            local opcode = bit.band(self.data:byte(1), 0x0F)
            local payload = self.data:sub(shape.at, shape.at - 1 + shape.length)
            self.data = self.data:sub(shape.at + shape.length)
            return opcode, payload
        end

        --- The next text message, decoded. Nil if none came within `wait`.
        function c:json(wait)
            local opcode, payload = self:frame(wait)
            if opcode ~= 0x1 then
                return nil
            end
            return vim.json.decode(payload)
        end

        function c:send_json(value)
            self:send(M.frame(0x1, vim.json.encode(value)))
        end

        --- Whether nothing at all arrives for `ms` milliseconds.
        function c:quiet(ms)
            vim.wait(ms)
            return #self.data == 0
        end

        function c:close()
            if not self.tcp:is_closing() then
                self.tcp:close()
            end
        end

        return c
    end

    --- Connect and finish the handshake. `c.status` is what the server said.
    ---@param port integer
    function M.open(port)
        local c = M.connect(port)
        c:request()
        c.status = c:response()
        return c
    end

    return M
end
