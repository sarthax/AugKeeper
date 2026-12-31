-- Offline checks of the data, the trade plan, fetching and the addon wiring against a fake game.
local root = ...;
package.path = root .. '/?.lua;' .. package.path;
local passed = 0;
local function check(cond, what) assert(cond, what); passed = passed + 1; end

local core = require('core');
local data = require('data');

local function aug(key) local a = assert(data.by_key[key], key); return a; end
check(#data.list == 15 + 16 + 15 + 46 + 29, 'augment count ' .. #data.list);
for _, a in ipairs(data.list) do
    check(#a.items > 0 and data.by_key[a.key] == a, 'augment ' .. a.key);
    for _, n in ipairs(a.items) do check(n.id > 0 and n.qty > 0 and n.qty <= 99, 'catalyst of ' .. a.key); end
end

local function u(b, off, n)
    local v = 0;
    for i = n - 1, 0, -1 do v = v * 256 + b[off + i + 1]; end
    return v;
end

local slot = 0;
local function item(id, count, more)
    slot = slot + 1;
    local t = { index = slot, id = id, count = count or 1, flags = 0, equipped = false, augmented = false, extra = 'x' };
    for k, v in pairs(more or {}) do t[k] = v; end
    return t;
end

local sword = { level = 75, slots = 3 };
local hat = { level = 30, slots = 16 };

check(core.unfit(sword, aug('4:DEF +15')) == nil, 'Lv75 takes tier 4');
check(core.unfit(sword, aug('5:HP +20')) ~= nil, 'Lv75 is refused tier 5');
check(core.unfit(hat, aug('3:HP +10')) ~= nil, 'Lv30 is refused tier 3');
check(core.unfit({ level = 99, slots = 16 }, aug('3:DMG +2')) ~= nil, 'DMG +2 is main hand only');
check(core.unfit(sword, aug('3:DMG +2')) == nil, 'DMG +2 on a sword');
check(core.clash({ aug('1:HP +5') }, aug('3:HP +10')) ~= nil, 'shared crystal refused');
check(core.clash({ aug('1:HP +5') }, aug('1:HP +5')) == 'already selected', 'no repeats');
check(core.clash({ aug('1:HP +5') }, aug('1:MP +5')) == nil, 'different catalysts fine');
check(core.clash({ aug('1:HP +5'), aug('1:MP +5'), aug('1:STR +2'), aug('1:DEX +2') }, aug('1:VIT +2')) ~= nil, 'four at most');

-- The old addon's split stack case: a stack of 1 before a stack of 12.
local gear = item(100);
local bags = { [0] = { gear, item(847, 1), item(847, 12) } };
local ref = { container = 0, index = gear.index, id = 100 };
local plan = assert(core.plan(bags, ref, sword, { aug('1:Evasion +1') }));
check(#plan.items == 2 and plan.items[2].index == bags[0][3].index and plan.items[2].count == 2, 'uses the big stack');
check(plan.items[1].index == gear.index and plan.items[1].count == 1, 'gear goes first');

bags = { [0] = { gear, item(847, 1), item(847, 1) } };
plan = assert(core.plan(bags, ref, sword, { aug('1:Evasion +1') }));
check(#plan.items == 3 and plan.items[2].count == 1 and plan.items[3].count == 1, 'spans two single stacks');
check(plan.items[2].index ~= plan.items[3].index, 'two different slots');

local _, why, missing = core.plan({ [0] = { gear, item(847, 1) } }, ref, sword, { aug('1:Evasion +1') });
check(why and missing == 847, 'missing catalyst named');
_, why = core.plan({ [0] = { gear, item(4096, 1, { flags = 5 }) } }, ref, sword, { aug('1:HP +5') });
check(why, 'bazaared catalyst is not used');
_, why = core.plan({ [0] = { item(100, 1, { equipped = true }), item(4096) } },
    { container = 0, index = slot - 1, id = 100 }, sword, { aug('1:HP +5') });
check(why == 'the item is equipped or in use', 'equipped gear refused');
_, why = core.plan(bags, { container = 0, index = 99, id = 100 }, sword, { aug('1:HP +5') });
check(why == 'the item is no longer there', 'gear must be in that slot');
local ones = { gear };
for i = 1, 9 do ones[#ones + 1] = item(3495, 11); end
ones[#ones + 1] = item(1927); ones[#ones + 1] = item(2571);
_, why = core.plan({ [0] = ones }, ref, { level = 99, slots = 16 }, { aug('5:Haste +10%') });
check(why and why:find('catalyst slots'), 'too many stacks');

-- Tiers mix freely in one trade; the item must meet the highest one.
local mix = { aug('1:HP +5'), aug('2:Attack +10'), aug('4:DEF +15'), aug('5:Regain') };
local all = { gear, item(4096), item(4104), item(1193), item(4486) };
plan = assert(core.plan({ [0] = all }, ref, { level = 99, slots = 16 }, mix));
check(#plan.items == 5 and #plan.augments == 4, 'four tiers on one item');
_, why = core.plan({ [0] = all }, ref, sword, mix);
check(why == '5:Regain' or why:find('Lv81'), 'Lv75 cannot take the tier 5 part');

-- Seven catalyst slots: seven fit, an eighth is refused at selection and in the plan.
check(core.clash({ aug('5:All Stats +2'), aug('5:Triple Attack +4%') }, aug('5:HP +20')) == nil, 'seven slots');
local eight = core.clash({ aug('5:All Stats +2'), aug('5:Triple Attack +4%') }, aug('5:Attack +20'));
check(eight and eight:find('9 catalyst slots'), 'too many catalyst types');
local split = { gear };
for _, id in ipairs({ 1875, 1538, 1906, 1450, 1456, 1453 }) do split[#split + 1] = item(id, 99); end
split[#split + 1] = item(4096, 2); split[#split + 1] = item(4096, 3);
_, why = core.plan({ [0] = split }, ref, { level = 99, slots = 16 },
    { aug('5:All Stats +2'), aug('5:Triple Attack +4%'), aug('5:HP +20') });
check(why and why:find('8 catalyst slots of 7'), 'a split stack can overflow: ' .. tostring(why));

-- A catalyst that is also the item's own slot is never used twice.
local orb = item(1551);
_, why = core.plan({ [0] = { orb } }, { container = 0, index = orb.index, id = 1551 }, sword, { aug('2:Blood Pact Delay -1') });
check(why, 'gear slot is not a catalyst');

local far = { [0] = { item(4096, 1) }, [5] = { item(4096, 12) }, [1] = { item(1019, 12) }, [6] = { item(100) } };
local moves, short = core.fetch_moves(far, { container = 6, index = far[6][1].index, id = 100 }, { aug('5:HP +20') },
    core.access(false));
check(#moves == 2 and moves[1].gear and moves[2].count == 4 and moves[2].from == 5 and #short == 0, 'fetch from satchel');
moves, short = core.fetch_moves(far, nil, { aug('3:Mag. Acc./Atk. +6') }, core.access(false));
check(#moves == 0 and #short == 2, 'the safe is out of reach');

local p = core.trade_packet(17924362, 266, { { index = 3, count = 1 }, { index = 7, count = 12 } });
check(#p == 64 and p[1] == 0x36 and p[2] == 0x20 and u(p, 4, 4) == 17924362 and u(p, 0x3A, 2) == 266, 'trade header');
check(u(p, 8, 4) == 1 and u(p, 12, 4) == 12 and p[0x31] == 3 and p[0x32] == 7 and p[0x3D] == 2, 'trade items');
local m = core.move_packet(4, 5, 9);
check(#m == 12 and m[2] == 6 and u(m, 4, 4) == 4 and m[9] == 5 and m[10] == 0 and m[11] == 9 and m[12] == 0x52, 'move packet');

-- The whole addon against a fake game.
local game = { tab = 'Augment', inputs = {}, type = {}, commands = {}, position = { 0, 0 }, gil = 500, zone = 280, status = 0, target = 0, sent = {}, said = {}, buttons = {}, press = {}, deaf = false,
    bags = { [0] = {}, [5] = {} }, chest_distance = { [264] = 4, [265] = 900, [266] = 9, [267] = 400, [268] = 500 } };
local function give(c, id, count, extra)
    slot = slot % 70 + 1;
    table.insert(game.bags[c], { Index = slot, Id = id, Count = count or 1, Flags = 0, Extra = extra or '\0' });
    return slot;
end
local resources = { [100] = { Name = { 'Test Sword' }, Level = 75, Slots = 3 } };

local events, clock = {}, 0;
os.clock = function () return clock; end
bit = require('bit');
ashita = { events = { register = function (e, _, f) events[e] = f; end } };
addon = {};
package.preload['common'] = function () return {}; end
package.preload['chat'] = function ()
    local m = {};
    m.header = function () return { append = function (_, t) return t; end }; end
    m.message = function (t) return t; end
    return m;
end
print = function (t) game.said[#game.said + 1] = t; end
getmetatable('').__index.args = function (s) local out = {}; for w in s:gmatch('%S+') do out[#out + 1] = w; end return out; end
getmetatable('').__index.any = function (s, ...) for _, v in ipairs({ ... }) do if (s == v) then return true; end end return false; end
T = function (t) return t; end
local saves = 0;
package.preload['settings'] = function ()
    return { load = function (d) return d; end, save = function () saves = saves + 1; end, register = function () end };
end
package.preload['icons'] = function () return { draw = function () end, diagnose = function () end }; end
package.preload['imgui'] = function ()
    local m = {};
    setmetatable(m, { __index = function (_, k) return function () return false; end; end });
    m.Begin = function () return true; end
    m.BeginTabBar = function () return true; end
    m.BeginTabItem = function (name) return name == game.tab; end
    m.InputText = function (label, value)
        local id = label:match('##(.*)$');
        if (game.type[id]) then value[1], game.type[id] = game.type[id], nil; return true; end
        return false;
    end
    m.InputInt = function (label, value)
        local id = label:match('##(.*)$');
        game.inputs[#game.inputs + 1] = id;
        if (game.type[id]) then value[1], game.type[id] = game.type[id], nil; return true; end
        return false;
    end
    -- Like the real one, these take a format string: a stray % is an error.
    local function formatted(text) assert(not text:gsub('%%%%', ''):find('%', 1, true), 'unescaped %: ' .. text); end
    m.Text, m.BulletText = formatted, formatted;
    m.TextColored = function (_, text) formatted(text); end
    local function button(label)
        game.buttons[#game.buttons + 1] = label;
        local id = label:match('##(.*)$');
        if (game.press[id]) then game.press[id] = nil; return true; end
        return false;
    end
    m.Button, m.SmallButton, m.Selectable = button, button, button;
    m.Checkbox = function (label, value)
        local pressed = button(label);
        if (pressed) then value[1] = not value[1]; end
        return pressed;
    end
    m.SetNextItemWidth = function () end
    m.BeginCombo = function () return game.combo; end
    return m;
end

local function on_send(id, b)
    game.sent[#game.sent + 1] = { id = id, b = b };
    if (id == 0x1A or id == 0xB6) then return game.server(id, b); end
    if (id == 0x36 and u(b, 0x3A, 2) == 1015) then return game.store(b); end
    local sizes = { [0x36] = 0x20, [0x29] = 0x06 };
    if (game.deaf or b[2] ~= sizes[id] or #b ~= sizes[id] * 2) then return; end
    local function at(c, index)
        for i, it in ipairs(game.bags[c]) do if (it.Index == index) then return it, i; end end
    end
    if (id == 0x29) then
        local it, i = at(b[9], b[11]);
        local n = u(b, 4, 4);
        it.Count = it.Count - n;
        if (it.Count == 0) then table.remove(game.bags[b[9]], i); end
        give(0, it.Id, n);
    else
        -- Like the server, gil counts only as the first entry: 1 gil and the item strips it.
        if (b[0x3D] == 2 and b[0x31] == 0) then
            assert(u(b, 8, 4) == 1 and u(b, 12, 4) == 1, 'one gil, one item');
            local it = at(0, b[0x32]);
            game.gil, it.Extra = game.gil - 1, '\0';
            return;
        end
        for n = 1, b[0x3D] - 1 do
            local it, i = at(0, b[0x31 + n]);
            it.Count = it.Count - u(b, 8 + n * 4, 4);
            if (it.Count == 0) then table.remove(game.bags[0], i); end
        end
    end
end

local inventory = {
    GetEquippedItem = function () return nil; end,
    GetContainerCountMax = function (_, c) return game.bags[c] and 80 or 0; end,
    GetContainerItem = function (_, c, i)
        if (i == 0) then return { Count = game.gil }; end
        return game.bags[c][i];
    end,
};
local entity = {
    GetRawEntity = function (_, i) return game.chest_distance[i] and true or nil; end,
    GetServerId = function (_, i) return 17924360 + i - 264; end,
    GetName = function (_, i) return game.names and game.names[i] or 'Chest'; end,
    GetDistance = function (_, i) return game.chest_distance[i] ^ 2; end,
    GetStatus = function () return game.status; end,
    GetLocalPositionX = function () return game.position[1]; end,
    GetLocalPositionY = function () return game.position[2]; end,
};
local party = { GetMemberTargetIndex = function () return 1; end, GetMemberZone = function () return game.zone; end,
    GetMemberIsActive = function () return 1; end, GetMemberName = function () return 'Tester'; end };
local memory = {
    GetInventory = function () return inventory; end, GetEntity = function () return entity; end,
    GetParty = function () return party; end,
    GetPlayer = function () return { GetMainJob = function () return 1; end }; end,
    GetTarget = function () return { GetTargetIndex = function () return game.target; end }; end,
};
AshitaCore = {
    GetChatManager = function ()
        return { QueueCommand = function (_, _, c) game.commands[#game.commands + 1] = c; end };
    end,
    GetMemoryManager = function () return memory; end,
    GetResourceManager = function ()
        return { GetItemById = function (_, id) return resources[id] or { Name = { 'Item' .. id }, Level = 0, Slots = 0, StackSize = 12 }; end };
    end,
    GetPacketManager = function () return { AddOutgoingPacket = function (_, id, b) on_send(id, b); end }; end,
};
ImGuiCond_FirstUseEver = 0;

local sword_slot = give(0, 100, 1, '\2\3');
give(0, 4096, 12);
give(5, 4097, 3);
assert(loadfile(root .. '/augkeeper.lua'))();
events.load();

local function frame(press)
    clock = clock + 1.1;
    game.buttons = {};
    if (press) then game.press[press] = true; end
    events.d3d_present();
    check(not press or not game.press[press], 'button was not shown: ' .. tostring(press));
end
local function command(c) events.command({ command = c, blocked = false }); end
local function said(text) return game.said[#game.said]:find(text, 1, true) ~= nil; end
local function number(key) for i, a in ipairs(data.list) do if (a.key == key) then return i; end end end

command('/ak');
frame('ak_g0_' .. sword_slot);
frame('ak_a' .. number('1:HP +5'));
frame('ak_a' .. number('1:MP +5'));
frame('ak_fetch');
for i = 1, 6 do frame(); end
check(said('Items are in your inventory'), 'fetched: ' .. game.said[#game.said]);
check(#game.sent == 1 and game.sent[1].id == 0x29, 'one move');
frame('ak_prepare');
check(said('already augmented'), 'warns before replacing augments');
check(#game.sent == 1, 'nothing traded before confirm');
frame('ak_confirm');
check(#game.sent == 2 and game.sent[2].id == 0x36, 'traded after confirm');
local t = game.sent[2].b;
check(u(t, 4, 4) == 17924360 and u(t, 0x3A, 2) == 264 and t[0x3D] == 3, 'tier 1 chest, three items');
frame();
check(said('chest took the catalysts'), 'result: ' .. game.said[#game.said]);
command('/ak confirm');
check(#game.sent == 2, 'no second trade');

-- A tier 3 augment needs a higher chest, which is out of range until you walk up.
frame('ak_g0_' .. sword_slot);
frame('ak_t3');
frame('ak_a' .. number('3:HP +10'));
command('/ak confirm');
frame();
check(#game.sent == 2, 'not sent from afar');
for _, label in ipairs(game.buttons) do check(not label:find('ak_prepare'), 'no button out of range'); end
game.chest_distance[266] = 3;
frame('ak_prepare');
game.zone = 230;
frame('ak_confirm');
check(#game.sent == 2 and said('Not sent'), 'leaving the chest cancels');
game.zone = 280;
frame('ak_prepare');
game.deaf = true;
frame('ak_confirm');
for i = 1, 11 do frame(); end
check(#game.sent == 3 and said('did not take the trade'), 'silence is reported, not retried');
events.packet_in({ id = 0x000A });
for tier = 1, 5 do frame('ak_t' .. tier); end
sword_slot = game.bags[0][1].Index;
for _, it in ipairs(game.bags[0]) do if (it.Id == 100) then sword_slot = it.Index; end end
frame('ak_g0_' .. sword_slot);
frame('ak_t2');
give(0, 4108);
frame('ak_a' .. number('2:Haste +2%'));
frame();

-- Removing augments: the item and 1 gil, to any chest, after confirmation.
game.deaf, game.zone = false, 280;
local aug_slot = give(0, 100, 1, '\2\3');
local before = #game.sent;
frame('ak_g0_' .. aug_slot);
game.gil = 0;
frame();
for _, label in ipairs(game.buttons) do check(not label:find('ak_strip'), 'no removal without gil'); end
game.gil = 500;
frame('ak_strip');
check(said('REMOVES') and #game.sent == before, 'warns and waits');
frame('ak_confirm');
local st = game.sent[#game.sent].b;
check(#game.sent == before + 1 and st[0x3D] == 2 and st[0x31] == 0 and st[0x32] == aug_slot, 'gil first, then gear');
frame();
check(said('Test Sword has no augments'), 'removal result: ' .. game.said[#game.said]);
frame('ak_g0_' .. aug_slot);
for _, label in ipairs(game.buttons) do check(not label:find('ak_strip'), 'nothing to remove'); end

-- The planner's sums and slots.
local planner = require('planner');
local plan_of = {
    s4 = { id = 200, augments = { '1:HP +5', '1:STR +2', '5:Haste +10%' } },
    s5 = { id = 201, augments = { '3:HP +10', '2:Haste +2%', '4:Delay -2', '4:Delay +2' } },
    s0 = { id = 100, augments = { '5:Regain', '5:Fire Affinity +4 (perpetuation -4)' }, done = true },
};
local totals = table.concat(planner.totals(plan_of), '; ');
check(totals == 'Regain; Fire Affinity +4; Fire perpetuation -4; HP +15; STR +2; Haste +12%; Delay +0', totals);
local need = planner.needs(plan_of);
check(need[4096] == 3 and need[4486] == nil, 'finished pieces need nothing');
local rows = planner.shopping(plan_of, { [0] = { item(4096, 1) }, [1] = { item(4096, 1) } });
check(rows[1].id == 4096 and rows[1].need == 3 and rows[1].have == 2 and rows[1].short == 1, 'short across all bags');
local rings = 2 ^ 13 + 2 ^ 14;
check(planner.slot_for({}, 300, rings, 2) == 13, 'first ring slot');
check(planner.slot_for({ s13 = { id = 300 } }, 300, rings, 1) == 13, 'one ring replaces itself');
check(planner.slot_for({ s13 = { id = 300 } }, 300, rings, 2) == 14, 'a second copy takes the other');
check(planner.mark_done(plan_of, 200, { '5:Haste +10%', '1:STR +2', '1:HP +5' }) == 4 and plan_of.s4.done, 'marked done');
check(planner.mark_done(plan_of, 200, { '1:HP +5' }) == nil, 'only an exact match');

-- The buyer's prices and order.
local buyer = require('buyer');
check(table.concat(buyer.tiers(1000, true), ',') == '200,400,600,800,1000', 'five tiers');
check(table.concat(buyer.tiers(3, true), ',') == '1,2,3' and #buyer.tiers(1000, false) == 1, 'small and single tiers');
local wants = { { id = 4096, name = 'Fire', count = 2, max = 100 }, { id = 4097, name = 'Ice', count = 1, max = 0 } };
local order = assert(buyer.order(wants, 1000, true));
check(#order.lines == 1 and order.total == 200, 'no price means never bought');
check(not buyer.order(wants, 0, true), 'a budget is required');
check(not buyer.order({ wants[2] }, 1000, true), 'nothing priced');
local bid = buyer.packet(4096, 0x01020304, true);
check(#bid == 60 and bid[1] == 0x4E and bid[2] == 0x1E and bid[5] == 0x0E and u(bid, 8, 4) == 0x01020304
    and u(bid, 12, 2) == 4096 and bid[17] == 0, 'bid packet');

-- The shop against a fake auction house: game.market[id] is the lowest asking price.
local market, bids = { [4098] = 300, [4099] = 50 }, {};
local function reply(action, result, id, price)
    local d = {};
    for i = 1, 40 do d[i] = 0; end
    d[5], d[7] = action, result;
    d[13], d[14] = (id or 0) % 256, math.floor((id or 0) / 256);
    for i = 0, 3 do d[9 + i] = math.floor((price or 0) / 256 ^ i) % 256; end
    local text = {};
    for i = 1, 40 do text[i] = string.char(d[i]); end
    events.packet_in({ id = 0x04C, data = table.concat(text) });
end
local mute = false;
local real_send = AshitaCore.GetPacketManager();
AshitaCore.GetPacketManager = function ()
    return { AddOutgoingPacket = function (_, id, b)
        if (id ~= 0x04E) then return real_send.AddOutgoingPacket(_, id, b); end
        assert(#b == 60 and b[2] == 0x1E, 'the server drops a wrong size');
        local id_, price = u(b, 12, 2), u(b, 8, 4);
        bids[#bids + 1] = { id = id_, price = price, stack = b[17] == 0 };
        if (mute) then return; end
        local ask = market[id_];
        if (ask and price >= ask) then
            game.gil = game.gil - price;
            give(0, id_, b[17] == 0 and 12 or 1);
            reply(0x0E, 0x01, id_, price);
        else
            reply(0x0E, 0xC5, id_, price);
        end
    end };
end
local function wait(n) for i = 1, n do frame(); clock = clock + 3; end end

events.packet_in({ id = 0x000A });
game.bags[0], game.zone, game.gil = {}, 280, 100000;
resources[400] = { Name = { 'Test Hat' }, Level = 99, Slots = 16 };
resources[4098] = { Name = { 'Wind Crystal' }, Slots = 0, StackSize = 12 };
resources[4099] = { Name = { 'Earth Crystal' }, Slots = 0, StackSize = 12 };
resources[4100] = { Name = { 'Lightning Crystal' }, Slots = 0, StackSize = 12 };
resources[1551] = { Name = { 'Cloudy Orb' }, Slots = 0, StackSize = 1, Flags = 0x40 };
give(0, 400);

game.tab = 'Planner';
frame('ak_s4');
frame('ak_p400_1');
frame('ak_t1');
frame('ak_a' .. number('1:STR +2'));
frame('ak_t5');
frame('ak_a' .. number('5:DEX +6'));
frame();
check(saves > 0, 'the plan is saved');
frame('ak_clearslot');
frame('ak_p400_1');
frame('ak_t5');
frame('ak_a' .. number('5:STR +6'));   -- 5 wind crystals
frame('ak_a' .. number('5:DEX +6'));   -- 5 earth
frame('ak_t2');
frame('ak_a' .. number('2:Blood Pact Delay -1'));   -- an orb that cannot be bought
frame('ak_t1');
frame('ak_a' .. number('1:VIT +2'));   -- 1 lightning, none listed

game.tab = 'Shopping';
frame();
check(#bids == 0, 'looking at the list buys nothing');
frame('ak_buyall');
check(#bids == 0 and not pcall(frame, 'ak_buyok'), 'no prices, no order');
game.press = {};
game.type.ak_max4098 = 1000; frame();
game.type.ak_max4099 = 100; frame();
game.type.ak_max4100 = 10; frame();
frame('ak_buyall');
check(not pcall(frame, 'ak_buyok'), 'no budget, no order');
game.press = {};
game.type.ak_budget = 3000; frame();
frame('ak_buyall');
frame('ak_buyok');
wait(2);
check(#bids == 0, 'the auction house must be open');
command('/ak');
command('/ak');
frame('ak_openah');
check(game.commands[#game.commands] == '/s @ah', 'opens with @ah');
reply(0x02, 1);
frame('ak_buyall');
check(#bids == 0, 'still nothing before confirm');
frame('ak_buyok');
wait(60);
local wind, earth, bolt, spent = 0, 0, 0, 100000 - game.gil;
for _, b in ipairs(bids) do
    if (b.id == 4098) then wind = wind + 1; check(b.price <= 1000, 'wind cap'); end
    if (b.id == 4099) then earth = earth + 1; check(b.price <= 100, 'earth cap'); end
    if (b.id == 4100) then bolt = bolt + 1; check(b.price <= 10, 'lightning cap'); end
    check(b.id ~= 1551, 'never bids on an unsellable item');
end
check(bids[1].price == 200 and bids[2].price == 400, 'starts low and steps up');
-- wind: no sale at 200, then five at 400; earth: no sale at 20 and 40, then five at 60; lightning: 2,4,6,8,10
check(wind == 6 and earth == 7 and bolt == 5, ('bids %d %d %d'):format(wind, earth, bolt));
check(spent == 5 * 400 + 5 * 60 and spent <= 3000, 'spent ' .. spent);
local function shown(text)
    for _, s in ipairs(game.said) do if (s:find(text, 1, true)) then return true; end end
    return false;
end
check(shown('Lightning Crystal: bought 0 of 1 for 0 gil - nothing listed at 10 gil or less'), 'reports what was not bought');
frame();

-- The budget stops the run, and a second look only offers what is still short.
game.bags[0] = {}; give(0, 400);
game.type.ak_budget = 900; frame();
frame('ak_buyall');
frame('ak_buyok');
local before_gil = game.gil;
wait(60);
check(before_gil - game.gil <= 900, 'never past the budget: ' .. (before_gil - game.gil));
check(shown('the budget is used up'), 'says the budget ran out');

-- One purchase, as a stack.
game.bags[0] = {}; give(0, 400);
frame('ak_st4098');
game.type.ak_max4098 = 5000; frame();
game.type.ak_budget = 5000; frame();
local n = #bids;
frame('ak_one4098');
frame('ak_buyok');
wait(20);
check(#bids == n + 1 and bids[#bids].stack and bids[#bids].price == 1000, 'one stack');

-- An unanswered bid stops the run and blocks a new one until it is cleared.
mute = true;
game.bags[0] = {}; give(0, 400);
frame('ak_one4098');
n = #bids;
frame('ak_buyok');
wait(10);
check(#bids == n + 1 and shown('did not reply'), 'one bid, no resend');
n = #bids;
frame('ak_one4098');
frame('ak_buyok');
wait(3);
check(#bids == n, 'blocked until cleared');
frame('ak_buyclear');
mute = false;

-- Walking away closes the shop.
game.position = { 20, 0 };
frame('ak_one4098');
frame('ak_buyok');
wait(3);
check(#bids == n, 'not from afar');

-- The planned piece goes to the Augment tab once its catalysts are here, and is done after the trade.
game.tab = 'Planner';
frame('ak_clearslot');
frame('ak_p400_1');
frame('ak_t1');
frame('ak_a' .. number('1:HP +5'));
give(0, 4096, 1);
frame('ak_use');
game.tab, game.chest_distance[264] = 'Augment', 3;
frame('ak_prepare');
frame('ak_confirm');
frame();
game.tab = 'Planner';
frame();
local done = false;
for _, label in ipairs(game.buttons) do if (label:find('done##ak_s4')) then done = true; end end
check(done, 'the traded piece is marked done');

-- Augments read from the item itself.
local gear_augments = require('gear_augments');
local function extra(...)
    local s = '\2\3';
    for _, a in ipairs({ ... }) do local v = a[1] + a[2] * 2048; s = s .. string.char(v % 256, math.floor(v / 256)); end
    return s .. string.rep('\0', 28 - #s);
end
local worn = extra({ 1, 4 }, { 9, 4 });
check(gear_augments.text(gear_augments.read(worn)) == 'HP +5, MP +5', gear_augments.text(gear_augments.read(worn)));
check(#gear_augments.read('\0\0') == 0 and #gear_augments.read(nil) == 0, 'plain items have none');
check(gear_augments.totals({ gear_augments.read(worn), gear_augments.read(worn) })[1] == 'HP +10', 'summed');

-- The Planner shows them, and pieces marked done can be shopped for again.
game.bags[0] = {}; give(0, 400, 1, worn);
local seen = {};
local imgui = require('imgui');
local old = imgui.TextColored;
imgui.TextColored = function (c, t) seen[#seen + 1] = t; old(c, t); end
local function saw(text)
    for _, t in ipairs(seen) do if (t:find(text, 1, true)) then return true; end end
    return false;
end
game.tab, seen = 'Planner', {};
frame();
check(saw('Augmented items you own: 1') and saw('On it now: HP +5, MP +5'), 'augments are shown');

-- Sale history, then the price used.
local asked = {};
AshitaCore.GetPluginManager = function ()
    return { Get = function () return true; end, RaiseEvent = function (_, _, bytes) asked[#asked + 1] = bytes; end };
end
local function answer(bytes, price)
    local out = {};
    local function le(v) for _ = 1, 4 do out[#out + 1] = string.char(v % 256); v = math.floor(v / 256); end end
    le(1); le(u(bytes, 4, 4)); le(u(bytes, 8, 4)); le(u(bytes, 12, 4)); le(1); le(1);
    le(os.time()); le(1); le(price);
    events.plugin_event({ name = 'auction_history_response', data = table.concat(out) .. string.rep('\0', 32) });
end
game.tab, seen = 'Shopping', {};
frame();
check(saw('marked done'), 'says why pieces are left out');
frame('ak_reopen');
local m = #bids;
frame('ak_check');
for i = 1, 30 do
    frame(); clock = clock + 3;
    if (asked[1]) then local a = table.remove(asked, 1); answer(a, u(a, 12, 4) == 1 and 4800 or 500); end
end
seen = {};
local lines, old_text = {}, imgui.Text;
imgui.Text = function (t) lines[#lines + 1] = t; old_text(t); end
frame();
local joined = table.concat(lines, '\n');
check(joined:find('Single: last sold 500') and joined:find('Stack of 12: last sold 4800'), 'single and stack: ' .. joined);
check(#bids == m, 'checking prices buys nothing');


-- Slots start empty, worn and stored copies are told apart, and the trade needs a free one in the bags.
game.tab = 'Planner';
local function shown(part)
    for _, label in ipairs(game.buttons) do if (label:find(part, 1, true)) then return label; end end
end
frame('ak_reset');
frame();
check(shown('Really reset plan?'), 'reset asks first');
frame('ak_reset');
frame('ak_s4');
check(shown('Head: -##ak_s4'), 'reset empties the slots');

game.bags[0] = {}; give(0, 400, 1); give(0, 400, 1, worn);
frame();
check(shown('[aug]  (') and shown('##ak_p400_2'), 'each copy is listed, augments marked before picking');
frame('ak_p400_2');
frame();
check(shown('##ak_use'), 'a free copy in the inventory can be traded');

-- save, clear, load
local ui_plan_name = game.type;
ui_plan_name.ak_setname = 'melee';
frame();
frame('ak_save');
frame('ak_clearslot');
frame();
check(shown('Head: -##ak_s4'), 'cleared');
frame('ak_load1');
frame();
check(not shown('Head: -##ak_s4'), 'loaded back');
frame('ak_delete1');
frame('ak_delete1');
frame();
check(not shown('##ak_load1'), 'deleted');

-- a copy only in another bag cannot be traded from there
game.bags[0] = {}; game.bags[5] = {}; give(5, 400, 1);
frame();
check(not shown('##ak_use') and shown('##ak_bring'), 'stored copy has to be moved first');

----------------------------------------------------------------
-- dungeon augments
----------------------------------------------------------------
local dungeon = require('dungeon');
local npc = require('npc');

local unread = 0;
for _, r in ipairs(require('dungeon_data')) do
    check(dungeon.preset(r[1], r[2], r[3], r[4]).lines == r[5], 'preset ' .. r[1] .. r[2] .. r[3] .. r[4]);
    for _, line in ipairs(r[5]) do
        for _, part in ipairs(dungeon.parse(line) or {}) do check(part.stat ~= '' and part.value, 'parsed ' .. line); end
    end
end
check(dungeon.parse('STR/DEX+5')[2].stat == 'DEX' and dungeon.parse('HP+15 MP+15')[2].value == 15, 'parse');
check(dungeon.best_tier(99) == 5 and dungeon.best_tier(20) == 2 and not dungeon.best_tier(19), 'tiers by level');

local d = { id = 400, augments = {}, dungeon = { tier = 2, color = 'Red', letter = 'A', goal = 'HQ', have = 'none' } };
check(table.concat(dungeon.steps(d), ',') == 'NQ,HQ', 'two trades');
local need_d = dungeon.needs({ s4 = d });
check(need_d[8714] == 6 and need_d[3510] == 1, 'pells twice and one HQ item');
d.dungeon.goal = 'NQ';
check(dungeon.needs({ s4 = d })[3510] == nil, 'no HQ item for NQ');

check(npc.storage('Silver 1211 Marble 1400 Rainbow 438').Silver == 1211, 'storage line');
check(npc.storage('Silver Mirror 15 Riftsand 73').Silver == nil, 'a mirror is not a Silver pell');
local talk = npc.talk_packet(0x01020304, 1015);
check(#talk == 28 and talk[1] == 0x1A and talk[2] == 0x0E and u(talk, 4, 4) == 0x01020304 and u(talk, 8, 2) == 1015,
    'talk packet');
local rep = npc.reply_packet('Tester', 'How Many?', '3');
check(#rep % 4 == 0 and rep[1] == 0xB6 and rep[2] * 2 == #rep and rep[5] == 0 and rep[6] == ('T'):byte()
    and rep[#rep] == 0, 'reply packet');

-- A fake Provisioner, Imperator and chest.
local inbox, replies, blocked, shown_menus = {}, {}, 0, 0;
local bank, badges, price = {}, 50000, 100;
local function push(kind, text)
    inbox[#inbox + 1] = string.rep('\0', 4) .. string.char(kind) .. '\0\0\0' .. 'Tester' .. string.rep('\0', 10) .. text .. '\0';
end
local function menu(...)
    local out = {};
    for _, s in ipairs({ ... }) do out[#out + 1] = '"' .. s .. '"'; end
    push(0x0C, table.concat(out, ' '));
end
local talking, chosen, amount;
game.server = function (id, b)
    if (id == 0x1A) then
        talking = u(b, 8, 2);
        if (talking == 1015) then
            menu('Dungeon Item Recycle', 'Information', 'Return Items', 'Convert to Badges');
        else
            menu('Badges of Gallantry Exchange', 'Information', 'Support Packages', 'Dungeon Items',
                'Dungeon HQ Items', 'Support Food', 'No thanks.');
        end
        return;
    end
    local text = {};
    for i = 21, #b do
        if (b[i] == 0) then break; end
        text[#text + 1] = string.char(b[i]);
    end
    local title, option = table.concat(text):match('^GMTELL%(Tester%): Question%((.-)%): Result %((.*)%)$');
    replies[#replies + 1] = title .. '=' .. option;
    check(option ~= 'Convert to Badges', 'never converts');
    if (option == 'Information') then
        push(0x1F, '==== Storage ====');
        for _, names in ipairs({ { 'Red', 'Ochre', 'Gold', 'Green' }, { 'Silver', 'Marble', 'Rainbow' },
                { 'Silver Mirror', 'Riftsand', 'Riftdross', 'Riftcinder' } }) do
            local parts = {};
            for _, n in ipairs(names) do parts[#parts + 1] = n .. ' ' .. (bank[n] or 0); end
            push(0x1F, table.concat(parts, ' '));
        end
    elseif (option == 'Return Items' or option == '<<<') then
        menu('Return Item', 'Red', 'Ochre', 'Gold', 'Green', 'Silver', 'Marble', 'Rainbow', '>>>');
    elseif (option == '>>>') then
        menu('Return Item', 'Silver Mirror', 'Riftsand', 'Riftdross', 'Riftcinder', '<<<');
    elseif (title == 'Return Item') then
        chosen = dungeon.by_name[option];
        menu('Amount to Return', '1', '3', '6', '12', '24');
    elseif (title == 'Amount to Return') then
        bank[chosen.name] = bank[chosen.name] - tonumber(option);
        give(0, chosen.id, tonumber(option));
    elseif (option == 'Dungeon Items') then
        local list = { 'Mog Pells' };
        for _, item in ipairs(dungeon.ITEMS) do
            if (item.pell) then list[#list + 1] = ('%-6s[%d B]'):format(item.name, price); end
        end
        menu(unpack(list));
    elseif (option == 'Dungeon HQ Items') then
        menu('HQ Upgrade Items', 'Silver Mirror [200 B]', 'Riftsand [400 B]', 'Riftdross [600 B]',
            'Riftcinder [1600 B]');
    elseif (title == 'Mog Pells') then
        chosen = dungeon.by_name[option:match('^(%a+)')];
        menu('How Many?', '1', '3', '6', '12', '24');
    elseif (title == 'HQ Upgrade Items') then
        chosen, amount = dungeon.by_name[option:match('^(.-) %[')], 1;
        menu('Exchange Badges?', 'Yes', 'No');
    elseif (title == 'How Many?') then
        amount = tonumber(option);
        menu('Exchange Badges?', 'Yes', 'No');
    elseif (option == 'Yes') then
        badges = badges - amount * chosen.price;
        give(0, chosen.id, amount);
        push(0x1F, 'You now have ' .. badges .. ' badges.');
    end
end

local function run(n)
    for _ = 1, n do
        while (#inbox > 0) do
            local data = table.remove(inbox, 1);
            local e = { id = 0x17, data = data, blocked = false };
            events.packet_in(e);
            if (data:byte(5) == 0x0C) then
                if (e.blocked) then blocked = blocked + 1; else shown_menus = shown_menus + 1; end
            end
        end
        frame();
    end
end
local function talks() local n = 0; for _, s in ipairs(game.sent) do n = n + (s.id == 0x1A and 1 or 0); end return n; end
local function count(c, id) local n = 0; for _, it in ipairs(game.bags[c]) do if (it.Id == id) then n = n + it.Count; end end return n; end
local function saw_text(text)
    seen = {};
    frame();
    return saw(text);
end

events.packet_in({ id = 0x000A });
clock = clock + 100;
game.zone, game.position, game.status = 281, { 0, 0 }, 0;
game.names = { [1000] = 'Dungeon Augment Chest', [1015] = 'Dungeon Provisioner', [1021] = 'Dungeon Imperator' };
game.chest_distance[1000], game.chest_distance[1015], game.chest_distance[1021] = 3, 4, 5;
for _, id in ipairs({ 8714, 8716, 3510, 3500 }) do
    resources[id] = { Name = { 'Material' .. id }, Level = 0, Slots = 0, StackSize = 99 };
end
slot = 0;
game.bags[0], game.bags[5] = {}, {};
give(0, 400);
give(0, 8714, 1);
give(5, 8714, 2);

game.tab = 'Planner';
frame('ak_reset');
frame('ak_reset');
frame('ak_s4');
frame('ak_p400_1');
frame('ak_sysdun');
check(saw_text('24 pells per step'), 'a Lv99 hat starts at tier 5');
frame('ak_dt2');
frame('ak_dcRed');
check(saw_text('3 pells per step') and saw('Totals of the planned dungeon sets'), 'tier 2 Red, with totals');

game.tab = 'Dungeon';
check(saw_text('need 6: inventory 1, other bags 2, bank ?, to buy 3'), 'before the bank is read');
check(talks() == 0, 'looking sends nothing');
frame('ak_buy');
check(saw_text('read the bank first'), 'no buying blind');

bank = { Red = 2 };
frame('ak_bank');
run(8);
check(talks() == 1 and replies[#replies] == 'Dungeon Item Recycle=Information', 'asked for the storage');
check(saw_text('need 6: inventory 1, other bags 2, bank 2, to buy 1'), 'bank counted');
check(blocked == 1 and shown_menus == 0, 'the answered menu never opens');

frame('ak_dfetch');
run(6);
check(count(0, 8714) == 3 and count(5, 8714) == 0, 'moved from the satchel');

game.type.ak_badgelimit = 200; frame();
frame('ak_buy');
check(saw_text('your limit is 200'), 'spend limit');
game.type.ak_badgelimit = 5000; frame();

local quiet = talks();
frame('ak_return');
check(talks() == quiet, 'returning waits for Confirm');
frame('ak_erok');
run(40);
check(count(0, 8714) == 5 and bank.Red == 0 and talks() == quiet + 2, 'two returns of one');

frame('ak_buy');
check(saw_text('Buy these for 300 badges?') and talks() == quiet + 2, 'the price is shown first');
frame('ak_erok');
run(10);
check(talks() == quiet + 2 and badges == 50000 and saw_text('Final check: spend 300 badges?'), 'a second confirm');
local order = table.concat(game.buttons, ' ');
check(order:find('ak_ercancel', 1, true) < order:find('ak_erspend', 1, true) and not order:find('ak_erok', 1, true),
    'Cancel sits where the first button was');
frame('ak_erspend');
run(60);
check(count(0, 8714) == 6 and count(0, 3510) == 1 and badges == 49700, ('bought: %d %d %d; %s; %s'):format(
    count(0, 8714), count(0, 3510), badges, table.concat(replies, ' | '), tostring(game.said[#game.said])));
check(saw_text('for 300 badges') and saw('Badges: 49700'), 'reports the spending');
check(shown_menus == 0, 'no menu reached the game');
run(5);
check(badges == 49700, 'nothing is bought again');

-- The chest trade is dormant: the window offers no way to it.
frame();
check(not table.concat(game.buttons, ' '):find('ak_dtrade', 1, true) and saw_text('Sets still to apply'),
    'no chest trade on screen');
require('ui_dungeon').CHEST_TRADE = true;

-- NQ, then HQ, choosing the set in the chest's menu.
local function clicks() local n = 0; for _, s in ipairs(game.sent) do n = n + (s.id == 0x36 and 1 or 0); end return n; end
local trades = clicks();
frame('ak_dtrade4');
check(saw_text('choose in the chest menu: Red set A (NQ, tier 2)') and clicks() == trades, 'waits for Confirm');
frame('ak_dok');
check(clicks() == trades + 1, 'traded');
local sent = game.sent[#game.sent].b;
check(u(sent, 4, 4) == 17924360 + 1000 - 264 and u(sent, 0x3A, 2) == 1000, 'to the dungeon chest');
run(3);
check(count(0, 8714) == 3, 'three pells went');
for _, it in ipairs(game.bags[0]) do if (it.Id == 400) then it.Extra = '\2\3'; end end
run(2);
frame('ak_dtrade4');
check(saw_text('Red set A (HQ, tier 2)') and not saw('already augmented'), 'the HQ step');
frame('ak_dok');
run(3);
check(count(0, 8714) == 0 and count(0, 3510) == 0, 'the rest went');
check(saw_text('None.'), 'the piece is done');
game.tab = 'Planner';
frame();
check(shown('T2 Red A HQ') and shown('done##ak_s4'), 'listed as done');

-- The second page of the bank's return menu.
give(0, 401);
resources[401] = { Name = { 'Test Coat' }, Level = 45, Slots = 32 };
frame('ak_s5');
frame('ak_p401_1');
frame('ak_sysdun');
frame('ak_dcGold');
game.tab = 'Dungeon';
give(0, 8716, 12);
bank = { Riftsand = 1 };
frame('ak_bank');
run(8);
frame('ak_return');
frame('ak_erok');
run(30);
check(count(0, 3500) == 1 and bank.Riftsand == 0, 'returned from the second page');

-- Anything unexpected stops the visit: a changed price, then a menu that is not the bank's.
game.tab = 'Planner';
frame('ak_dt2');   -- Gold tier 2: 3 pells a step
game.tab = 'Dungeon';
for i = #game.bags[0], 1, -1 do if (game.bags[0][i].Id == 8716) then table.remove(game.bags[0], i); end end
bank, price = {}, 150;
frame('ak_bank');
run(8);
frame('ak_buy');
frame('ak_erok');
frame('ak_erspend');
local n_replies, was = #replies, badges;
run(20);
check(badges == was and #replies == n_replies + 1 and saw_text('now costs 150 badges'), 'a changed price stops');
price = 100;
game.deaf = false;
clock = clock + 20;
local server = game.server;
game.server = function (id) if (id == 0x1A) then menu('Teleport', 'Yes'); end end
frame('ak_bank');
local hidden = shown_menus;
run(8);
check(shown_menus == hidden + 1 and saw_text('unexpected menu'), 'left on screen for the player');
game.server = function () end
clock = clock + 20;
frame('ak_bank');
run(20);
check(saw_text('there was no answer'), 'silence is reported');
game.server = server;
menu('Augment Set', 'A');
hidden = shown_menus;
run(1);
check(shown_menus == hidden + 1, 'other menus are left alone');
game.zone = 230;
quiet = talks();
frame('ak_bank');
run(3);
check(talks() == quiet and saw_text('go to the dungeon zone'), 'only in the zone');
require('ui_dungeon').CHEST_TRADE = false;

-- Augments planned before there is an item.
game.zone = 281;
clock = clock + 100;
resources[402] = { Name = { 'Low Hat' }, Level = 45, Slots = 16 };
game.bags[0], game.bags[5] = {}, {};
give(0, 402);
game.tab = 'Planner';
frame('ak_reset');
frame('ak_reset');
frame('ak_s4');
frame('ak_blankdun');
frame('ak_dt5');
frame('ak_dcRed');
frame();
check(shown('Head: no item yet  (T5 Red A '), 'planned with no item');
game.tab = 'Dungeon';
check(saw_text('need 48'), 'its pells are counted');
game.tab = 'Planner';
frame('ak_additem');
frame('ak_p402_1');
frame();
check(shown('no item yet') and saw_text('tier 5 needs a Lv80 item'), 'too low for the tier');
frame('ak_dt2');
frame('ak_p402_1');
frame();
check(shown('Low Hat  (T2 Red'), 'an item added keeps the plan');
frame('ak_dropitem');
frame();
check(shown('no item yet  (T2 Red'), 'and removed keeps it too');
frame('ak_s6');
frame('ak_blankmog');
frame('ak_a' .. number('1:HP +5'));
frame();
check(shown('no item yet  (1'), 'Mog Garden augments without an item: ' .. tostring(shown('##ak_s6')));

-- Bank all: one stack a trade, never two materials together.
local stored = {};
game.store = function (b)
    check(b[0x3D] == 1, 'one stack a trade');
    if (game.deaf) then return; end
    for i, it in ipairs(game.bags[0]) do
        if (it.Index == b[0x31]) then
            check(u(b, 8, 4) == it.Count, 'the whole stack');
            stored[#stored + 1] = it.Id;
            table.remove(game.bags[0], i);
            return;
        end
    end
end
game.bags[0] = {};
give(0, 3500, 1);
give(0, 8716, 12);
give(0, 8714, 5);
give(0, 400);
game.tab = 'Dungeon';
bank = {};
frame('ak_bank');
run(8);
local before = clicks();
frame('ak_store');
check(clicks() == before and saw_text('one trade each'), 'listed before anything is traded');
frame('ak_erok');
run(20);
check(clicks() == before + 3 and table.concat(stored, ' ') == '8714 8716 3500', 'stored: ' .. table.concat(stored, ' '));
check(#game.bags[0] == 1 and saw_text('Stored Red 5 of 5, Gold 12 of 12, Riftsand 1 of 1.'), 'only materials went');
give(0, 8714, 2);
give(0, 8716, 2);
before = clicks();
game.deaf = true;
frame('ak_store');
frame('ak_erok');
run(20);
check(clicks() == before + 1 and saw_text('did not take the items'), 'a refused trade stops the rest');
game.deaf = false;

-- Picked by hand, without a plan.
clock = clock + 100;
game.bags[0] = {};
game.combo = true;
frame('ak_htrift');
frame('ak_hi3500');
game.type.ak_hcount = 2;
frame();
frame('ak_hbuy');
check(saw_text('Buy these for 800 badges?') and saw('2 x Riftsand') == false, 'the price first');
quiet, was = talks(), badges;
command('/ak confirm');
run(5);
check(talks() == quiet and saw_text('Final check: spend 800 badges?'), 'typed confirm asks twice too');
command('/ak confirm');
run(60);
check(count(0, 3500) == 2 and badges == was - 800, 'bought two Riftsand');
frame('ak_hreturn');
check(saw_text('you have 1 banked'), 'not more than is banked, counting what was just stored');
game.combo = false;

return passed;
