-- Buys catalysts on the auction house, one confirmed order at a time.
--
-- Nothing is sent until an order made by buyer.order is handed to :start, which the window only does
-- from its Confirm button. A run never makes more purchases than the order shows, never bids above
-- a line's highest price, never spends past the order's budget, sends one bid and waits for the
-- answer before the next, and stops on anything unexpected. An unanswered bid is never sent again.
--
-- Request (0x04E) and reply (0x04C) layouts are from the server's handler (packet_system.cpp,
-- SmallPacket0x04E), as used by the ValSynth and GardenKeeper addons. The server charges the price
-- bid, not the price the seller asked, which is why bidding starts low.
local buyer = {};

buyer.GAP = 3;        -- seconds between bids
buyer.WAIT = 15;      -- seconds to wait for a reply
buyer.STEPS = 5;      -- price tiers
buyer.MAX_BUY = 99;   -- purchases for one line
buyer.RANGE = 6;      -- yalms from where the auction house menu was opened
buyer.MAX_PRICE = 999999999;

local OPEN, BID = 0x02, 0x0E;
local SOLD, NO_SALE = 0x01, 0xC5;

local function byte(data, off) return data:byte(off + 1) or 0; end
local function u16(data, off) return byte(data, off) + byte(data, off + 1) * 256; end
local function u32(data, off) return u16(data, off) + u16(data, off + 2) * 65536; end

-- The quantity byte is 1 for a single item and 0 for a stack.
function buyer.packet(item, price, stack)
    local b = {};
    for i = 1, 60 do b[i] = 0; end
    b[1], b[2] = 0x4E, 0x1E;
    b[0x04 + 1], b[0x05 + 1] = BID, 0x07;
    for i = 0, 3 do b[0x08 + i + 1] = math.floor(price / 256 ^ i) % 256; end
    b[0x0C + 1], b[0x0D + 1] = item % 256, math.floor(item / 256) % 256;
    b[0x10 + 1] = stack and 0 or 1;
    return b;
end

-- The prices tried for one purchase, lowest first: fifths of the highest, or just the highest.
function buyer.tiers(max, stepped)
    if (not stepped) then return { max }; end
    local out = {};
    for i = 1, buyer.STEPS do
        local price = math.ceil(max * i / buyer.STEPS);
        if (price ~= out[#out]) then out[#out + 1] = price; end
    end
    return out;
end

-- wants = { { id, name, stack, count, max }, ... }. Returns the order, or nil and why not. Lines
-- without a price or a count are left out: no price means never buy.
function buyer.order(wants, budget, stepped)
    local order = { lines = {}, total = 0, budget = budget, stepped = stepped };
    for _, want in ipairs(wants) do
        if (want.count >= 1 and want.max >= 1) then
            local count = math.min(want.count, buyer.MAX_BUY);
            local max = math.min(math.floor(want.max), buyer.MAX_PRICE);
            order.lines[#order.lines + 1] = { id = want.id, name = want.name, stack = want.stack or false,
                count = count, max = max };
            order.total = order.total + count * max;
        end
    end
    if (#order.lines == 0) then return nil, 'nothing to buy: set a price for something that is short'; end
    if (not budget or budget < 1) then return nil, 'set a budget: the most gil this run may spend'; end
    return order;
end

function buyer.same(a, b)
    if (not a or not b or a.budget ~= b.budget or a.stepped ~= b.stepped or #a.lines ~= #b.lines) then return false; end
    for i, x in ipairs(a.lines) do
        local y = b.lines[i];
        if (x.id ~= y.id or x.count ~= y.count or x.max ~= y.max or x.stack ~= y.stack) then return false; end
    end
    return true;
end

local Buyer = {};
Buyer.__index = Buyer;

-- env: send(bytes), now(), say(text), gil(), free_slots(), position() -> x, y, zone(), idle()
function buyer.new(env)
    return setmetatable({ env = env, active = false, menu = nil, report = nil, late = nil }, Buyer);
end

function Buyer:menu_opened()
    local x, y = self.env.position();
    self.menu = { zone = self.env.zone(), x = x, y = y };
end

function Buyer:at_ah()
    local menu = self.menu;
    if (not menu or menu.zone ~= self.env.zone()) then return false, 'open the auction house menu first'; end
    local x, y = self.env.position();
    if (math.abs(x - menu.x) > buyer.RANGE or math.abs(y - menu.y) > buyer.RANGE) then
        return false, 'you walked away from the auction house; open it again';
    end
    return true;
end

function Buyer:blocked()
    if (self.active) then return 'already buying'; end
    if (self.late) then return 'the last bid has no answer yet; check your inventory and gil, then press Clear'; end
    local ok, why = self:at_ah();
    if (not ok) then return why; end
    if (not self.env.idle()) then return 'you are busy'; end
    if (self.env.free_slots() < 1) then return 'your inventory is full'; end
end

function Buyer:start(order)
    local why = self:blocked();
    if (why) then return false, why; end
    for _, line in ipairs(order.lines) do line.bought, line.spent, line.why, line.price = 0, 0, nil, nil; end
    self.run, self.active, self.spent, self.report = order, true, 0, nil;
    self.at, self.waiting, self.next_at = 1, nil, self.env.now();
    self.zone = self.env.zone();
    self.x, self.y = self.env.position();
    self.status = 'Buying...';
    return true;
end

-- What was bought and what could not be, line by line.
local function make_report(run, spent)
    local report = { lines = {}, spent = spent, missing = 0 };
    for _, line in ipairs(run.lines) do
        local name = line.name .. (line.stack and ' (stack)' or '');
        local text = ('%s: bought %d of %d for %d gil'):format(name, line.bought, line.count, line.spent);
        local short = line.bought < line.count;
        if (short) then
            report.missing = report.missing + 1;
            text = text .. ' - ' .. (line.why or 'not tried');
        end
        report.lines[#report.lines + 1] = { text = text, short = short };
    end
    return report;
end

function Buyer:stop(reason)
    if (not self.active) then return; end
    local w = self.waiting;
    if (w) then self.late = { line = w.line, price = w.price }; end
    self.active, self.waiting = false, nil;
    for _, line in ipairs(self.run.lines) do
        if (line.bought < line.count) then line.why = line.why or reason; end
    end
    self.report = make_report(self.run, self.spent);
    self.status = ('Finished: spent %d gil%s.%s'):format(self.spent,
        reason and (', stopped because ' .. reason) or '',
        self.late and ' The last bid may still go through.' or '');
    self.env.say(self.status);
    for _, line in ipairs(self.report.lines) do
        if (line.short) then self.env.say('Not all bought - ' .. line.text); end
    end
end

function Buyer:clear()
    self.late, self.report, self.status = nil, nil, nil;
end

local function skip(self, why)
    self.run.lines[self.at].why = why;
    self.at = self.at + 1;
end

-- Call every frame.
function Buyer:tick()
    if (not self.active) then return; end
    local env = self.env;
    if (env.zone() ~= self.zone) then return self:stop('you changed zones'); end
    local x, y = env.position();
    if (math.abs(x - self.x) > 1 or math.abs(y - self.y) > 1) then return self:stop('you moved'); end
    local now = env.now();
    if (self.waiting) then
        if (now - self.waiting.at > buyer.WAIT) then return self:stop('the auction house did not reply'); end
        return;
    end

    local line = self.run.lines[self.at];
    while (line and (line.bought >= line.count or line.why)) do
        self.at = self.at + 1;
        line = self.run.lines[self.at];
    end
    if (not line) then return self:stop(nil); end
    if (now < self.next_at) then return; end
    if (not env.idle()) then return self:stop('you are busy'); end
    if (env.free_slots() < 1) then return self:stop('your inventory is full'); end

    local price = line.price or buyer.tiers(line.max, self.run.stepped)[1];
    -- A dearer line is skipped, so that cheaper ones after it still fit.
    if (self.spent + price > self.run.budget) then return skip(self, 'the budget is used up'); end
    if (env.gil() < price) then return skip(self, 'not enough gil'); end
    self.waiting = { line = line, price = price, at = now };
    env.send(buyer.packet(line.id, price, line.stack));
end

local function is_reply(data, id, price)
    return byte(data, 0x04) == BID and u16(data, 0x0C) == id and u32(data, 0x08) == price;
end

local function sold(self, line, price)
    line.bought, line.spent = line.bought + 1, line.spent + price;
    self.spent = self.spent + price;
    self.env.say(('Bought %s%s for %d gil.'):format(line.name, line.stack and ' (stack)' or '', price));
end

-- Give it every incoming 0x04C.
function Buyer:receive(data)
    if (#data < 0x11) then return; end
    local action, result = byte(data, 0x04), byte(data, 0x06);
    if (action == OPEN) then
        if (result == 1) then self:menu_opened(); end
        return;
    end
    local late = self.late;
    if (not self.active) then
        if (late and is_reply(data, late.line.id, late.price)) then
            self.late = nil;
            if (result == SOLD) then
                sold(self, late.line, late.price);
                self.report = make_report(self.run, self.spent);
            end
            self.status = ('The last bid was answered late: it %s through.'):format(result == SOLD and 'did go' or 'did not go');
            self.env.say(self.status);
        end
        return;
    end
    local w = self.waiting;
    -- Someone else's reply (a bid you placed by hand) does not match.
    if (not w or not is_reply(data, w.line.id, w.price)) then return; end
    self.waiting, self.next_at = nil, self.env.now() + buyer.GAP;
    local line = w.line;
    if (result == SOLD) then
        line.price = w.price;
        sold(self, line, w.price);
    elseif (result == NO_SALE) then
        for _, price in ipairs(buyer.tiers(line.max, self.run.stepped)) do
            if (price > w.price) then
                line.price = price;
                self.status = ('%s: no sale at %d, trying %d...'):format(line.name, w.price, price);
                return;
            end
        end
        skip(self, ('nothing listed at %d gil or less'):format(line.max));
    else
        self:stop('the server refused the purchase (full inventory, or a rare item you own)');
    end
end

return buyer;
