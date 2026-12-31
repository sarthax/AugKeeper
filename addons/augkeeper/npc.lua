-- Talks to the Dungeon Provisioner (bank) and Dungeon Imperator (badge shop), one confirmed order
-- at a time. Their menus are chat messages (incoming 0x017) answered with a tell (outgoing 0x0B6),
-- as captured in game.
--
-- Storing has no menu: each stack is traded to the Provisioner by itself, as captured.
--
-- Nothing is sent until :start, which the window only calls from a button. Each reply must match
-- the menu title it expects; anything else stops the run and leaves that menu on screen for you.
-- Nothing is ever sent twice. "Convert to Badges" is never chosen.
local core = require('core');
local dungeon = require('dungeon');

local npc = {};

npc.BANK = 'Dungeon Provisioner';
npc.SHOP = 'Dungeon Imperator';
npc.RANGE = 6;
npc.DELAY = 0.8;    -- before answering a menu
npc.GAP = 2;        -- between visits
npc.WAIT = 10;      -- seconds to wait for the next menu or the items

local MENU, SYSTEM = 0x0C, 0x1F;
local FORBIDDEN = 'Convert to Badges';

local function cstring(data) return data:match('^[^%z]*'); end

-- A chat message: type, sender and text.
function npc.message(data)
    if (#data < 25) then return nil; end
    return data:byte(5), cstring(data:sub(9, 24)), cstring(data:sub(25));
end

-- "Title" "one" "two" -> title, { 'one', 'two' }
function npc.menu(text)
    local all = {};
    for quoted in text:gmatch('"([^"]*)"') do all[#all + 1] = quoted; end
    local title = table.remove(all, 1);
    return title, all;
end

function npc.talk_packet(id, index)
    local b = {};
    for i = 1, 28 do b[i] = 0; end
    b[1], b[2] = 0x1A, 0x0E;
    for i = 0, 3 do b[5 + i] = math.floor(id / 256 ^ i) % 256; end
    b[9], b[10] = index % 256, math.floor(index / 256) % 256;
    return b;
end

function npc.reply_packet(player, title, option)
    local text = ('GMTELL(%s): Question(%s): Result (%s)'):format(player, title, option);
    local size = 20 + math.floor(#text / 4 + 1) * 4;
    local b = {};
    for i = 1, size do b[i] = 0; end
    b[1], b[2] = 0xB6, size / 2;
    for i = 1, math.min(#player, 15) do b[5 + i] = player:byte(i); end
    for i = 1, #text do b[20 + i] = text:byte(i); end
    return b;
end

-- The stored counts on one line of the bank's Information answer: { [name] = count }.
function npc.storage(text)
    local out = {};
    for _, item in ipairs(dungeon.ITEMS) do
        local n = (' ' .. text):match('[^%a]' .. item.name .. ' (%d+)');
        if (n) then out[item.name] = tonumber(n); end
    end
    return out;
end

local Npc = {};
Npc.__index = Npc;

-- env: send(id, bytes), now(), say(text), player(), find(name) -> { index, id, distance } or nil,
-- zone(), idle(), count(id) in the inventory, room(id), stack(index) -> id, count, free, stored(name, n), banked(counts, complete), took(name, n),
-- badges(n)
function npc.new(env)
    return setmetatable({ env = env, active = false, seen = {}, status = nil }, Npc);
end

-- The NPC an order talks to, or nil and why not.
function Npc:near(name)
    if (self.env.zone() ~= dungeon.ZONE) then return nil, 'go to the dungeon zone'; end
    local found = self.env.find(name);
    if (not found) then return nil, 'no ' .. name .. ' is here'; end
    if (found.distance > npc.RANGE) then return nil, ('walk up to the %s (%.1f yalms)'):format(name, found.distance); end
    return found;
end

-- order = { type = 'bank' }, { type = 'return'|'buy', lines = { { name, count }, ... } } or
-- { type = 'store', lines = { { name, count, index }, ... } }, one inventory stack per line
function Npc:start(order)
    if (self.active) then return false, 'already at work'; end
    local who = order.type == 'buy' and npc.SHOP or npc.BANK;
    local found, why = self:near(who);
    if (not found) then return false, why; end
    if (not self.env.idle()) then return false, 'you are busy'; end
    local lines = {};
    for _, line in ipairs(order.lines or {}) do
        lines[#lines + 1] = { name = line.name, count = line.count, index = line.index, done = 0 };
    end
    if (order.type ~= 'bank' and #lines == 0) then return false, 'nothing to do'; end
    self.active, self.type, self.who, self.lines, self.at = true, order.type, who, lines, 1;
    self.stage, self.reply, self.deadline, self.next_at = nil, nil, nil, self.env.now();
    self.spent = 0;
    self.status = 'Working...';
    return true;
end

function Npc:stop(reason)
    if (not self.active) then return; end
    self.active, self.reply, self.stage = false, nil, nil;
    local parts = {};
    for _, line in ipairs(self.lines) do
        parts[#parts + 1] = ('%s %d of %d'):format(line.name, line.done, line.count);
    end
    local verb = ({ buy = 'Bought', ['return'] = 'Returned', store = 'Stored' })[self.type];
    local text = verb and (verb .. ' ' .. table.concat(parts, ', ')) or (reason and 'Bank not read' or 'Bank read');
    if (self.type == 'buy') then text = text .. (' for %d badges'):format(self.spent); end
    self.status = text .. (reason and ('; stopped because ' .. reason) or '') .. '.';
    self.env.say(self.status);
end

local function visit(self)
    local found, why = self:near(self.who);
    if (not found) then return self:stop(why); end
    if (not self.env.idle()) then return self:stop('you are busy'); end
    local line = self.lines[self.at];
    if (self.type == 'store') then
        local id, count, free = self.env.stack(line.index);
        if (id ~= dungeon.by_name[line.name].id or count ~= line.count or not free) then
            return self:stop(('your %s are no longer where they were'):format(line.name));
        end
        self.stage, self.next_at = 'stored', nil;
        self.deadline = self.env.now() + npc.WAIT;
        self.env.send(0x36, core.trade_packet(found.id, found.index, { { index = line.index, count = count } }));
        return;
    end
    if (line and not self.env.room(dungeon.by_name[line.name].id)) then return self:stop('your inventory is full'); end
    self.stage, self.turned, self.seen = 'main', false, {};
    self.next_at = nil;
    self.deadline = self.env.now() + npc.WAIT;
    self.env.send(0x1A, npc.talk_packet(found.id, found.index));
end

function Npc:tick()
    if (not self.active) then return; end
    local env, now = self.env, self.env.now();
    if (env.zone() ~= dungeon.ZONE) then return self:stop('you changed zones'); end
    if (self.next_at) then
        if (now >= self.next_at) then return visit(self); end
        return;
    end
    if (self.reply) then
        if (now >= self.reply.at) then
            local r = self.reply;
            self.reply = nil;
            self.deadline = now + npc.WAIT;
            env.send(0xB6, npc.reply_packet(env.player(), r.title, r.option));
        end
        return;
    end
    if (self.stage == 'stored') then
        local line = self.lines[self.at];
        local id, count = env.stack(line.index);
        if (id ~= dungeon.by_name[line.name].id or count < line.count) then
            line.done = line.count;
            env.stored(line.name, line.count);
            self.at, self.stage = self.at + 1, nil;
            if (not self.lines[self.at]) then return self:stop(nil); end
            self.next_at = now + npc.GAP;
            return;
        end
    end
    if (self.stage == 'result') then
        local line = self.lines[self.at];
        if (env.count(dungeon.by_name[line.name].id) >= self.before + self.amount) then
            line.done = line.done + self.amount;
            if (self.type == 'buy') then self.spent = self.spent + self.amount * dungeon.by_name[line.name].price;
            else env.took(line.name, self.amount); end
            if (line.done >= line.count) then self.at = self.at + 1; end
            self.stage = nil;
            if (not self.lines[self.at]) then return self:stop(nil); end
            self.next_at = now + npc.GAP;
            return;
        end
    end
    if (self.deadline and now > self.deadline) then
        return self:stop(self.stage == 'result' and 'the items did not arrive; check your inventory'
            or self.stage == 'stored' and 'the Provisioner did not take the items' or 'there was no answer');
    end
end

-- The largest offered amount that is not more than what is still wanted.
local function amount_of(options, wanted)
    local best;
    for _, option in ipairs(options) do
        local n = tonumber(option);
        if (n and n <= wanted and (not best or n > best)) then best = n; end
    end
    return best;
end

local function has(options, wanted)
    for _, option in ipairs(options) do
        if (option == wanted) then return true; end
    end
    return false;
end

local TITLES = {
    bank = { main = 'Dungeon Item Recycle' },
    ['return'] = { main = 'Dungeon Item Recycle', item = 'Return Item', amount = 'Amount to Return' },
    buy = { main = 'Badges of Gallantry Exchange', amount = 'How Many?', yes = 'Exchange Badges?' },
};

-- The option to answer a menu with and the stage after it, or nil and why not.
local function choose(self, title, options)
    local line = self.lines[self.at];
    local item = line and dungeon.by_name[line.name];
    local want = TITLES[self.type][self.stage];
    if (self.type == 'buy' and self.stage == 'item') then want = item.pell and 'Mog Pells' or 'HQ Upgrade Items'; end
    if (title ~= want) then return nil, ('an unexpected menu opened (%s)'):format(title or '?'); end

    if (self.stage == 'main') then
        local option = self.type == 'bank' and 'Information' or (self.type == 'return' and 'Return Items')
            or (item.pell and 'Dungeon Items' or 'Dungeon HQ Items');
        if (not has(options, option)) then return nil, option .. ' is not on the menu'; end
        return option, self.type == 'bank' and 'storage' or 'item';
    end
    if (self.stage == 'item' and self.type == 'return') then
        if (has(options, line.name)) then return line.name, 'amount'; end
        if (not self.turned and has(options, '>>>')) then
            self.turned = true;
            return '>>>', 'item';
        end
        return nil, line.name .. ' is not on the menu';
    end
    if (self.stage == 'item') then
        for _, option in ipairs(options) do
            local name, price = option:match('^(.-)%s*%[(%d+) B%]%s*$');
            if (name == line.name) then
                if (tonumber(price) ~= item.price) then
                    return nil, ('%s now costs %s badges, not %d'):format(line.name, price, item.price);
                end
                self.before, self.amount = self.env.count(item.id), 1;
                return option, item.pell and 'amount' or 'yes';
            end
        end
        return nil, line.name .. ' is not on the menu';
    end
    if (self.stage == 'amount') then
        local n = amount_of(options, line.count - line.done);
        if (not n) then return nil, 'no offered amount fits'; end
        self.before, self.amount = self.env.count(item.id), n;
        return tostring(n), self.type == 'buy' and 'yes' or 'result';
    end
    if (self.stage == 'yes') then
        if (not has(options, 'Yes')) then return nil, 'there is no Yes to choose'; end
        return 'Yes', 'result';
    end
    return nil, 'an unexpected menu opened';
end

-- Give it every incoming 0x017. True means the packet was a menu it is answering: block it, so
-- the game does not open a window for it.
function Npc:receive(data)
    local kind, sender, text = npc.message(data);
    if (not kind or sender ~= self.env.player()) then return false; end

    if (kind == SYSTEM) then
        local badges = text:match('^You now have (%d+) badges%.') or text:match('^Badges of Gallantry: (%d+)');
        if (badges) then self.env.badges(tonumber(badges)); end
        if (text == '==== Storage ====') then self.seen = {}; self.listing = true; return false; end
        if (self.listing) then
            local counts = npc.storage(text);
            if (next(counts)) then
                for name, n in pairs(counts) do self.seen[name] = n; end
                if (counts.Riftcinder) then   -- the last line of the list
                    self.listing = false;
                    self.env.banked(self.seen);
                    if (self.active and self.stage == 'storage') then self:stop(nil); end
                end
            end
        end
        return false;
    end

    if (kind ~= MENU or not self.active or not self.stage) then return false; end
    if (self.reply or self.stage == 'result' or self.stage == 'storage'
            or self.stage == 'stored') then
        self:stop('an unexpected menu opened');
        return false;
    end
    local title, options = npc.menu(text);
    local option, after = choose(self, title, options);
    if (not option or option == FORBIDDEN or title == FORBIDDEN) then
        self:stop(option and 'that menu is never used' or after);
        return false;
    end
    self.stage = after;
    self.reply = { at = self.env.now() + npc.DELAY, title = title, option = option };
    self.deadline = nil;
    if (after == 'result' or after == 'storage') then self.deadline = self.env.now() + npc.DELAY + npc.WAIT; end
    return true;
end

return npc;
