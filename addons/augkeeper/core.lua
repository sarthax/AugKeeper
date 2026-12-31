-- What may be augmented, which inventory stacks a trade uses, what to fetch from other bags and the
-- packets. Nothing here touches the game, so it can be tested.
local data = require('data');

local core = {};

core.BAG_NAMES = { [0] = 'Inventory', [1] = 'Mog Safe', [2] = 'Storage', [4] = 'Mog Locker', [5] = 'Satchel',
    [6] = 'Sack', [7] = 'Case', [8] = 'Wardrobe', [9] = 'Mog Safe 2', [10] = 'Wardrobe 2', [11] = 'Wardrobe 3',
    [12] = 'Wardrobe 4', [13] = 'Wardrobe 5', [14] = 'Wardrobe 6', [15] = 'Wardrobe 7', [16] = 'Wardrobe 8' };
core.BAG_ORDER = { 0, 5, 6, 7, 1, 9, 2, 4, 8, 10, 11, 12, 13, 14, 15, 16 };
core.MOG_HOUSE_BAGS = { [1] = true, [2] = true, [4] = true, [9] = true };

core.MAX_AUGMENTS = 4;
core.TRADE_SLOTS = 8;   -- the item and up to seven catalyst stacks
core.RANGE = 6;         -- yalms
core.MAIN_HAND = 1;     -- bit of an item's Slots
core.GIL = 65535;       -- item id of gil, which sits in inventory slot 0

function core.access(mog_house)
    local out = {};
    for c in pairs(core.BAG_NAMES) do
        if (mog_house or not core.MOG_HOUSE_BAGS[c]) then out[c] = true; end
    end
    return out;
end

local function free_item(item) return item.flags == 0 and not item.equipped and item.count > 0; end

-- How many of an item are free to trade, and where the others are: inventory, { bag id = count }, total.
function core.have(bags, id)
    local here, elsewhere, total = 0, {}, 0;
    for _, c in ipairs(core.BAG_ORDER) do
        for _, item in ipairs(bags[c] or {}) do
            if (item.id == id and free_item(item)) then
                total = total + item.count;
                if (c == 0) then here = here + item.count;
                else elsewhere[c] = (elsewhere[c] or 0) + item.count; end
            end
        end
    end
    return here, elsewhere, total;
end

-- Why an augment cannot go on this item, or nil. gear = { level, slots }.
function core.unfit(gear, augment)
    local need = data.TIER_LEVEL[augment.tier];
    if (gear.level < need) then return ('needs a Lv%d item'):format(need); end
    if (augment.main and math.floor(gear.slots / core.MAIN_HAND) % 2 ~= 1) then return 'main hand weapons only'; end
end

-- Why an augment cannot join the selection, or nil. Two augments may not share a catalyst: the chest
-- only sees one pile, so it could not tell them apart.
function core.clash(selected, augment)
    if (#selected >= core.MAX_AUGMENTS) then return ('only %d augments at once'):format(core.MAX_AUGMENTS); end
    local slots = #augment.items;
    for _, other in ipairs(selected) do
        slots = slots + #other.items;
        if (other.key == augment.key) then return 'already selected'; end
        for _, a in ipairs(other.items) do
            for _, b in ipairs(augment.items) do
                if (a.id == b.id) then return 'shares a catalyst with ' .. other.name; end
            end
        end
    end
    if (slots > core.TRADE_SLOTS - 1) then
        return ('needs %d catalyst slots; a trade has %d'):format(slots, core.TRADE_SLOTS - 1);
    end
end

function core.find_gear(bags, container, index, id)
    for _, item in ipairs(bags[container] or {}) do
        if (item.index == index and item.id == id) then return item; end
    end
end

-- The free inventory stacks that make up a quantity: the smallest stack that covers it; failing that,
-- the largest stacks first. nil when there is not enough. `used` slots are skipped and marked.
function core.pick_stacks(bags, id, qty, used)
    local stacks, total = {}, 0;
    for _, item in ipairs(bags[0] or {}) do
        if (item.id == id and free_item(item) and not used[item.index]) then
            stacks[#stacks + 1] = item;
            total = total + item.count;
        end
    end
    if (total < qty) then return nil; end
    table.sort(stacks, function (a, b)
        if (a.count ~= b.count) then return a.count < b.count; end
        return a.index < b.index;
    end);
    local out, left = {}, qty;
    local function take(item)
        local count = math.min(left, item.count);
        out[#out + 1] = { index = item.index, id = id, count = count };
        used[item.index] = true;
        left = left - count;
    end
    for _, item in ipairs(stacks) do
        if (item.count >= qty) then take(item); break; end
    end
    for i = #stacks, 1, -1 do
        if (left > 0) then take(stacks[i]); end
    end
    return out;
end

--[[ The trade for one item and its augments: { items = { { index, id, count } }, augmented, extra,
     augments = { key } }, or nil and why not. `ref` = { container, index, id }, `gear` = { level, slots }. ]]
function core.plan(bags, ref, gear, selected)
    if (not ref) then return nil, 'pick an item to augment'; end
    if (#selected == 0) then return nil, 'pick at least one augment'; end
    local piece = core.find_gear(bags, ref.container, ref.index, ref.id);
    if (not piece) then return nil, 'the item is no longer there'; end
    if (ref.container ~= 0) then return nil, 'move the item to your inventory'; end
    if (not free_item(piece)) then return nil, 'the item is equipped or in use'; end

    local plan = { augmented = piece.augmented == true, extra = piece.extra, augments = {},
        items = { { index = piece.index, id = piece.id, count = 1 } } };
    local used = { [piece.index] = true };
    for n, augment in ipairs(selected) do
        local why = core.unfit(gear, augment);
        if (why) then return nil, augment.name .. ': ' .. why; end
        plan.augments[n] = augment.key;
        for _, need in ipairs(augment.items) do
            local stacks = core.pick_stacks(bags, need.id, need.qty, used);
            if (not stacks) then return nil, 'catalysts are missing from your inventory', need.id; end
            for _, stack in ipairs(stacks) do plan.items[#plan.items + 1] = stack; end
        end
    end
    if (#plan.items > core.TRADE_SLOTS) then
        return nil, ('that needs %d catalyst slots of %d; sort your inventory or pick fewer augments')
            :format(#plan.items - 1, core.TRADE_SLOTS - 1);
    end
    return plan;
end

--[[ The trade that removes an item's augments: 1 gil and the item. The server only reads gil from the
     first entry, the trade window's currency slot, so it goes first. ]]
function core.strip_plan(bags, ref, gil)
    if (not ref) then return nil, 'pick an item'; end
    local piece = core.find_gear(bags, ref.container, ref.index, ref.id);
    if (not piece) then return nil, 'the item is no longer there'; end
    if (ref.container ~= 0) then return nil, 'move the item to your inventory'; end
    if (not free_item(piece)) then return nil, 'the item is equipped or in use'; end
    if (not piece.augmented) then return nil, 'the item has no augments'; end
    if (gil < 1) then return nil, 'you need 1 gil'; end
    return { strip = true, augmented = true, extra = piece.extra, augments = {},
        items = { { index = 0, id = core.GIL, count = 1 }, { index = piece.index, id = piece.id, count = 1 } } };
end

function core.same_plan(a, b)
    if (a.strip ~= b.strip or #a.items ~= #b.items or #a.augments ~= #b.augments or a.extra ~= b.extra) then return false; end
    for i, x in ipairs(a.items) do
        local y = b.items[i];
        if (x.index ~= y.index or x.id ~= y.id or x.count ~= y.count) then return false; end
    end
    for i, key in ipairs(a.augments) do
        if (b.augments[i] ~= key) then return false; end
    end
    return true;
end

--[[ The moves that bring the item and the missing catalysts to the inventory, and the items that
     cannot be gathered: moves = { { id, from, index, count } }, short = { id }. ]]
function core.fetch_moves(bags, ref, selected, access)
    local moves, short = {}, {};
    if (ref and ref.container ~= 0) then
        local piece = core.find_gear(bags, ref.container, ref.index, ref.id);
        if (piece and free_item(piece) and access[ref.container]) then
            moves[1] = { id = ref.id, from = ref.container, index = ref.index, count = 1, gear = true };
        else short[#short + 1] = ref.id; end
    end
    for _, augment in ipairs(selected) do
        for _, need in ipairs(augment.items) do
            local left = need.qty - core.have(bags, need.id);
            for _, c in ipairs(core.BAG_ORDER) do
                if (c ~= 0 and access[c]) then
                    for _, item in ipairs(bags[c] or {}) do
                        if (left > 0 and item.id == need.id and free_item(item)) then
                            local count = math.min(left, item.count);
                            moves[#moves + 1] = { id = need.id, from = c, index = item.index, count = count };
                            left = left - count;
                        end
                    end
                end
            end
            if (left > 0) then short[#short + 1] = need.id; end
        end
    end
    return moves, short;
end

local function put(b, off, value, size)
    for i = 0, size - 1 do
        b[off + i + 1] = value % 256;
        value = math.floor(value / 256);
    end
end

local function blank(size, id)
    local b = {};
    for i = 1, size do b[i] = 0; end
    b[1], b[2] = id, size / 2;
    return b;
end

-- Outgoing 0x029 (move an item to the inventory). Slot 0x52 lets the server pick one.
function core.move_packet(count, from, index)
    local b = blank(12, 0x29);
    put(b, 4, count, 4);
    b[9], b[10], b[11], b[12] = from, 0, index, 0x52;
    return b;
end

-- Outgoing 0x036 (trade to NPC), 64 bytes: id at 0x04, ten counts at 0x08, ten inventory slots at
-- 0x30, NPC index at 0x3A, item count at 0x3C.
function core.trade_packet(npc_id, npc_index, items)
    local b = blank(64, 0x36);
    put(b, 0x04, npc_id, 4);
    for i, item in ipairs(items) do
        put(b, 0x08 + (i - 1) * 4, item.count, 4);
        put(b, 0x30 + i - 1, item.index, 1);
    end
    put(b, 0x3A, npc_index, 2);
    put(b, 0x3C, #items, 1);
    return b;
end

-- What happened to a sent trade: true once any traded catalyst has left its slot, or, when removing
-- augments, once the item has changed.
function core.consumed(bags, plan)
    local now = {};
    for _, item in ipairs(bags[0] or {}) do now[item.index] = item; end
    if (plan.strip) then
        local piece = plan.items[2];
        local item = now[piece.index];
        return not item or item.id ~= piece.id or item.extra ~= plan.extra;
    end
    for i = 2, #plan.items do
        local sent = plan.items[i];
        local item = now[sent.index];
        if (not item or item.id ~= sent.id or item.count < sent.had) then return true; end
    end
    return false;
end

return core;
