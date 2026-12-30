-- Auction house sale history, asked for through the AuctionHistoryBridge plugin. It only reads:
-- nothing here buys, sells or bids. From ValSynth's lib/ah.lua. No game API calls in here; the caller sends the request.
local M = {}

M.PLUGIN = 'AuctionHistoryBridge'
M.REQUEST, M.RESPONSE, M.STATUS = 'auction_history_request', 'auction_history_response', 'auction_history_status'
M.MAX_AGE = 90 * 86400 -- older sales are not used
M.SPACING, M.TIMEOUT, M.MAX_FAILURES = 2, 15, 3

local VERSION, HEADER, ROW = 1, 24, 44
-- Our request numbers start here, so other addons using the bridge do not mistake our answers for theirs.
local FIRST_ID = 0x414B0000

local function le32(out, v)
    for _ = 1, 4 do
        out[#out + 1] = v % 256
        v = math.floor(v / 256)
    end
end

local function read32(s, at)
    local a, b, c, d = s:byte(at + 1, at + 4)
    return a + b * 256 + c * 65536 + d * 16777216
end

-- The bytes of one request.
function M.pack(request, item, stack)
    local out = {}
    le32(out, VERSION)
    le32(out, request)
    le32(out, item)
    le32(out, stack and 1 or 0)
    le32(out, 1) -- ask the server again, not the plugin's cache
    return out
end

-- An answer from the bridge (a string or a byte table): nil when it is too short to read.
function M.parse(data)
    if type(data) == 'table' then
        local chars = {}
        for i, v in ipairs(data) do chars[i] = string.char(v % 256) end
        data = table.concat(chars)
    end
    if type(data) ~= 'string' or #data < HEADER then return nil end
    local out = { version = read32(data, 0), request = read32(data, 4), item = read32(data, 8),
        stack = read32(data, 12) ~= 0, status = read32(data, 16), sales = {} }
    if out.version ~= VERSION or out.status ~= 1 then return out end
    local n = math.min(read32(data, 20), math.floor((#data - HEADER) / ROW), 20)
    for i = 0, n - 1 do
        local at = HEADER + i * ROW
        -- time, quantity, price, then a name we have no use for.
        local price = read32(data, at + 8)
        if price > 0 then out.sales[#out.sales + 1] = { t = read32(data, at), p = price } end
    end
    return out
end

-- The middle and the newest price of the recent sales, how many there were and when the last was.
function M.summary(entry, now)
    if not entry then return nil end
    local prices, last, latest = {}, 0, nil
    for _, sale in ipairs(entry.sales) do
        if now - sale.t <= M.MAX_AGE then
            prices[#prices + 1] = sale.p
            if sale.t >= last then last, latest = sale.t, sale.p end
        end
    end
    local n = #prices
    if n == 0 then return nil end
    table.sort(prices)
    local mid = n % 2 == 1 and prices[(n + 1) / 2] or math.floor((prices[n / 2] + prices[n / 2 + 1]) / 2)
    return { price = mid, latest = latest, n = n, last = last }
end

-- Asks for one history at a time, with a pause between, so the search server is not hammered.
-- o: send(bytes), store(item, stack, sales), done(fetch, why)
local Fetcher = {}
Fetcher.__index = Fetcher

function M.fetcher(o)
    return setmetatable({ o = o, queue = {}, id = FIRST_ID, next_at = 0, got = 0, failures = 0 }, Fetcher)
end

function Fetcher:busy() return self.waiting ~= nil or #self.queue > 0 end
function Fetcher:left() return #self.queue + (self.waiting and 1 or 0) end

-- wants: { { item, stack = bool }, ... }
function Fetcher:add(wants)
    if not self:busy() then self.got, self.failures = 0, 0 end
    local queued = {}
    for _, w in ipairs(self.queue) do queued[w[1] * 2 + (w.stack and 1 or 0)] = true end
    for _, w in ipairs(wants) do
        local key = w[1] * 2 + (w.stack and 1 or 0)
        if not queued[key] then
            queued[key] = true
            self.queue[#self.queue + 1] = w
        end
    end
end

function Fetcher:finish(why)
    self.queue, self.waiting = {}, nil
    self.o.done(self, why)
end

function Fetcher:fail(why)
    self.waiting = nil
    self.failures = self.failures + 1
    if self.failures >= M.MAX_FAILURES or #self.queue == 0 then self:finish(why) end
end

function Fetcher:tick(now)
    local w = self.waiting
    if w then
        if now - w.at > M.TIMEOUT then self:fail('the bridge did not answer') end
        return
    end
    if #self.queue == 0 or now < self.next_at then return end
    local want = table.remove(self.queue, 1)
    self.id = self.id + 1
    self.waiting = { item = want[1], stack = want.stack, request = self.id, at = now }
    self.next_at = now + M.SPACING
    self.o.send(M.pack(self.id, want[1], want.stack))
end

-- data: what came with a RESPONSE or STATUS event.
function Fetcher:receive(data)
    local answer, w = M.parse(data), self.waiting
    if not answer or not w or answer.request ~= w.request then return end
    if answer.version ~= VERSION then return self:finish('the bridge is a different version') end
    -- 3: the server has no sales of it, which is an answer too.
    if answer.status == 1 or answer.status == 3 then
        self.waiting, self.failures, self.got = nil, 0, self.got + 1
        self.o.store(w.item, w.stack, answer.sales)
        if #self.queue == 0 then self:finish() end
    elseif answer.status == 4 then
        self:fail('no connection to the search server; open the auction house or use /sea once, then retry')
    else
        self:fail(('the bridge reported error %d'):format(answer.status))
    end
end

return M
