-- The augment plan: one item per equipment slot, the totals it adds up to and the catalysts it
-- still needs. Nothing here touches the game, so it can be tested.
--
-- A plan is { s0 = { id = item id, augments = { key, ... }, done = bool }, ... s15 }, the keys being
-- strings so that the settings file keeps them.
local core = require('core');
local data = require('data');

local planner = {};

-- Equipment slots in the order of the in-game equipment screen: { bit of an item's Slots, label }.
planner.SLOTS = {
    { 0, 'Main' }, { 1, 'Sub' }, { 2, 'Range' }, { 3, 'Ammo' },
    { 4, 'Head' }, { 9, 'Neck' }, { 11, 'Ear 1' }, { 12, 'Ear 2' },
    { 5, 'Body' }, { 6, 'Hands' }, { 13, 'Ring 1' }, { 14, 'Ring 2' },
    { 15, 'Back' }, { 10, 'Waist' }, { 7, 'Legs' }, { 8, 'Feet' },
};

function planner.key(slot) return 's' .. slot; end

function planner.fits(slots, slot) return math.floor((slots or 0) / 2 ^ slot) % 2 == 1; end

-- A piece's augments as records; keys the data no longer has are left out.
function planner.augments(piece)
    local out = {};
    for _, key in ipairs(piece and piece.augments or {}) do
        out[#out + 1] = data.by_key[key];
    end
    return out;
end

-- How many of an item the plan already uses, not counting one slot.
function planner.used(plan, id, except)
    local n = 0;
    for _, s in ipairs(planner.SLOTS) do
        local piece = plan[planner.key(s[1])];
        if (piece and piece.id == id and s[1] ~= except) then n = n + 1; end
    end
    return n;
end

-- The slot a newly planned item goes in: the slot that already holds it, else the first empty
-- slot it fits, else the first it fits.
function planner.slot_for(plan, id, slots, owned)
    local first, empty;
    for _, s in ipairs(planner.SLOTS) do
        if (planner.fits(slots, s[1])) then
            local piece = plan[planner.key(s[1])];
            first = first or s[1];
            if (not piece) then empty = empty or s[1];
            -- a second copy of a ring or earring goes in the other slot
            elseif (piece.id == id and planner.used(plan, id) >= (owned or 1)) then return s[1]; end
        end
    end
    return empty or first;
end

-- Catalysts for every piece still to be augmented: { item id = quantity }, and the ids in order.
function planner.needs(plan)
    local need, order = {}, {};
    for _, s in ipairs(planner.SLOTS) do
        local piece = plan[planner.key(s[1])];
        if (piece and not piece.done) then
            for _, augment in ipairs(planner.augments(piece)) do
                for _, item in ipairs(augment.items) do
                    if (not need[item.id]) then order[#order + 1] = item.id; need[item.id] = 0; end
                    need[item.id] = need[item.id] + item.qty;
                end
            end
        end
    end
    return need, order;
end

-- The shopping list: { { id, need, have, short }, ... }. have counts every bag.
function planner.shopping(plan, bags)
    local need, order = planner.needs(plan);
    local rows = {};
    for _, id in ipairs(order) do
        local _, _, have = core.have(bags, id);
        rows[#rows + 1] = { id = id, need = need[id], have = have, short = math.max(0, need[id] - have) };
    end
    return rows;
end

-- What the augments of the whole plan add up to, as lines of text in the order first met.
function planner.totals(plan)
    local order, sum = {}, {};
    local function add(stat, value, unit)
        local key = stat .. unit;
        if (not sum[key]) then
            sum[key] = { stat = stat, unit = unit, value = 0, counted = value == nil };
            order[#order + 1] = key;
        end
        sum[key].value = sum[key].value + (value or 1);
    end
    for _, s in ipairs(planner.SLOTS) do
        for _, augment in ipairs(planner.augments(plan[planner.key(s[1])])) do
            local stat, value, unit, rest = augment.name:match('^(.-) ([%+%-]%d+)(%%?)(.*)$');
            if (stat) then
                add(stat, tonumber(value), unit);
                local extra = rest:match('%(perpetuation ([%+%-]%d+)%)');
                if (extra) then add(stat:gsub(' Affinity', '') .. ' perpetuation', tonumber(extra), ''); end
            else
                add(augment.name, nil, '');
            end
        end
    end
    local lines = {};
    for _, key in ipairs(order) do
        local t = sum[key];
        if (t.counted) then lines[#lines + 1] = t.value > 1 and ('%s x%d'):format(t.stat, t.value) or t.stat;
        else lines[#lines + 1] = ('%s %+d%s'):format(t.stat, t.value, t.unit); end
    end
    return lines;
end

-- After the chest took a trade: the first waiting piece with this item and exactly these augments
-- is done, so its catalysts leave the shopping list.
function planner.mark_done(plan, id, keys)
    local want = {};
    for _, key in ipairs(keys) do want[key] = true; end
    for _, s in ipairs(planner.SLOTS) do
        local piece = plan[planner.key(s[1])];
        if (piece and not piece.done and piece.id == id and #piece.augments == #keys) then
            local same = true;
            for _, key in ipairs(piece.augments) do same = same and want[key] == true; end
            if (same) then piece.done = true; return s[1]; end
        end
    end
end

return planner;
