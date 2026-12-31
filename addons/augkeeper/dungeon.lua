-- Valhalla's dungeon augments: the materials, the preset a plan names and what a plan still needs.
-- The window leaves augmenting at the chest to you; the trade built here is dormant until it has been
-- proven on the test server. Nothing here touches the game, so it can be tested.
--
-- A dungeon piece in the plan is { id (absent until there is an item), augments = {}, done, was,
--     dungeon = { tier, color, letter, goal = 'NQ'|'HQ', have = 'none'|'NQ'|'HQ' } }.
local core = require('core');

local dungeon = {};

dungeon.ZONE = 281;
dungeon.CHEST = 'Dungeon Augment Chest';

-- { colour of the Mog Pell, the stat it stands for }
dungeon.COLORS = { { 'Green', 'AGI' }, { 'Rainbow', 'CHR / all' }, { 'Ochre', 'DEX' }, { 'Silver', 'INT' },
    { 'Marble', 'MND' }, { 'Red', 'STR' }, { 'Gold', 'VIT' } };

dungeon.TIERS = {
    [2] = { level = 20, pells = 3, rift = 'Silver Mirror' },
    [3] = { level = 40, pells = 6, rift = 'Riftsand' },
    [4] = { level = 60, pells = 12, rift = 'Riftdross' },
    [5] = { level = 80, pells = 24, rift = 'Riftcinder' },
};

-- Pells and rift items by the names the bank and shop menus use, with their price in badges.
dungeon.ITEMS = {
    { name = 'Red', id = 8714, price = 100, pell = true }, { name = 'Ochre', id = 9158, price = 100, pell = true },
    { name = 'Gold', id = 8716, price = 100, pell = true }, { name = 'Green', id = 8715, price = 100, pell = true },
    { name = 'Silver', id = 9166, price = 100, pell = true }, { name = 'Marble', id = 9174, price = 100, pell = true },
    { name = 'Rainbow', id = 9152, price = 100, pell = true },
    { name = 'Silver Mirror', id = 3510, price = 200 }, { name = 'Riftsand', id = 3500, price = 400 },
    { name = 'Riftdross', id = 3498, price = 600 }, { name = 'Riftcinder', id = 3499, price = 1600 },
};
dungeon.by_name, dungeon.by_id = {}, {};
for _, item in ipairs(dungeon.ITEMS) do
    dungeon.by_name[item.name], dungeon.by_id[item.id] = item, item;
end

local presets = {};
local function key(tier, color, letter, quality) return table.concat({ tier, color, letter, quality }, ':'); end
for _, r in ipairs(require('dungeon_data')) do
    local p = { tier = r[1], color = r[2], letter = r[3], quality = r[4], lines = r[5], note = r[6] };
    presets[key(p.tier, p.color, p.letter, p.quality)] = p;
end

function dungeon.preset(tier, color, letter, quality) return presets[key(tier, color, letter, quality)]; end

function dungeon.letters(tier, color)
    local out = {};
    for _, letter in ipairs({ 'A', 'B', 'C', 'D', 'E', 'F', 'G', 'H' }) do
        if (dungeon.preset(tier, color, letter, 'NQ')) then out[#out + 1] = letter; end
    end
    return out;
end

-- The highest tier an item of this level takes, or nil.
function dungeon.best_tier(level)
    for tier = 5, 2, -1 do
        if (level >= dungeon.TIERS[tier].level) then return tier; end
    end
end

-- The quality the piece ends up with.
function dungeon.result(d) return d.have == 'HQ' and 'HQ' or d.goal; end

-- The trades the piece still takes: {}, { 'NQ' }, { 'HQ' } or { 'NQ', 'HQ' }.
function dungeon.steps(piece)
    local d, out = piece and piece.dungeon, {};
    if (not d or piece.done) then return out; end
    if (d.have == 'none') then out[#out + 1] = 'NQ'; end
    if (d.goal == 'HQ' and d.have ~= 'HQ') then out[#out + 1] = 'HQ'; end
    return out;
end

local function add(need, d, quality)
    local tier = dungeon.TIERS[d.tier];
    local pell = dungeon.by_name[d.color].id;
    need[pell] = (need[pell] or 0) + tier.pells;
    if (quality == 'HQ') then
        local rift = dungeon.by_name[tier.rift].id;
        need[rift] = (need[rift] or 0) + 1;
    end
end

-- Materials for every trade the plan still takes: { item id = quantity }.
function dungeon.needs(plan)
    local need = {};
    for _, piece in pairs(plan) do
        for _, quality in ipairs(dungeon.steps(piece)) do add(need, piece.dungeon, quality); end
    end
    return need;
end

-- One row per material the plan needs: { id, name, price, need, inventory, other, banked, short,
-- withdraw, buy }. Used in this order: inventory, other bags, the bank, badges. bank = { [name] =
-- count } or nil when it has not been read.
function dungeon.rows(plan, bags, bank)
    local need, rows = dungeon.needs(plan), {};
    for _, item in ipairs(dungeon.ITEMS) do
        local n = need[item.id];
        if (n) then
            local here, _, total = core.have(bags, item.id);
            local banked = bank and (bank[item.name] or 0);
            local short = math.max(0, n - total);
            local withdraw = math.min(short, banked or 0);
            rows[#rows + 1] = { id = item.id, name = item.name, price = item.price, need = n, inventory = here,
                other = total - here, banked = banked, short = short, withdraw = withdraw, buy = short - withdraw };
        end
    end
    return rows;
end

-- What fetch_moves needs to bring a list of materials to the inventory.
function dungeon.wanted(need)
    local items = {};
    for _, item in ipairs(dungeon.ITEMS) do
        if (need[item.id]) then items[#items + 1] = { id = item.id, qty = need[item.id] }; end
    end
    return { { items = items } };
end

-- The materials of one trade: { item id = quantity }.
function dungeon.cost(d, quality)
    local need = {};
    add(need, d, quality);
    return need;
end

-- The copy of the planned item to trade: in the inventory and free. HQ takes an augmented copy, NQ
-- prefers a plain one; `same(item)` breaks ties in favour of the copy that was picked.
function dungeon.copy(bags, piece, quality, same)
    local best, rank = nil, 0;
    for _, item in ipairs(bags[0] or {}) do
        if (item.id == piece.id and item.flags == 0 and not item.equipped
                and (quality == 'NQ' or item.augmented)) then
            local r = 1 + ((quality == 'NQ' and not item.augmented) and 4 or 0) + (same(item) and 2 or 0);
            if (r > rank) then best, rank = item, r; end
        end
    end
    return best;
end

-- The next trade for a piece, shaped like core.plan's, or nil and why not. gear = { level }.
function dungeon.trade(bags, piece, gear, same, name)
    local quality = dungeon.steps(piece)[1];
    if (not quality) then return nil, 'nothing left to trade for this piece'; end
    local d = piece.dungeon;
    if (not gear or gear.level < dungeon.TIERS[d.tier].level) then
        return nil, ('tier %d needs a Lv%d item'):format(d.tier, dungeon.TIERS[d.tier].level);
    end
    if (not dungeon.preset(d.tier, d.color, d.letter, quality)) then return nil, 'pick a set'; end
    local copy = dungeon.copy(bags, piece, quality, same);
    if (not copy) then
        if (quality == 'HQ' and dungeon.copy(bags, piece, 'NQ', same)) then
            return nil, 'the copy in your inventory has no NQ augment yet';
        end
        return nil, 'the item is not free in your inventory';
    end
    local plan = { augmented = copy.augmented == true, extra = copy.extra, augments = {},
        quality = quality, items = { { index = copy.index, id = copy.id, count = 1 } } };
    local used = { [copy.index] = true };
    local need = dungeon.cost(d, quality);
    for _, item in ipairs(dungeon.ITEMS) do
        if (need[item.id]) then
            local stacks = core.pick_stacks(bags, item.id, need[item.id], used);
            if (not stacks) then
                return nil, ('%s are missing from your inventory'):format(name(item.id)), item.id;
            end
            for _, stack in ipairs(stacks) do plan.items[#plan.items + 1] = stack; end
        end
    end
    if (#plan.items > core.TRADE_SLOTS) then return nil, 'too many split stacks; sort your inventory'; end
    return plan;
end

-- After the chest took a trade.
function dungeon.traded(piece, quality)
    piece.dungeon.have = quality;
    if (quality == piece.dungeon.goal or quality == 'HQ') then piece.done = true; end
end

----------------------------------------------------------------
-- totals
----------------------------------------------------------------
local STATS = { STR = true, DEX = true, VIT = true, AGI = true, INT = true, MND = true, CHR = true };

-- One effect line into { { stat, value, unit }, ... }, or nil when it is not a plain number.
-- Reads "STR/DEX+5", "HP+15 MP+15", "Pet: Acc+20/R.Acc+20" and so on.
function dungeon.parse(line)
    local text = line:gsub('"', ' '):gsub('%*', ''):match('^%s*(.-)%s*$');
    local pet = '';
    if (text:lower():sub(1, 4) == 'pet:') then pet, text = 'Pet: ', text:sub(5):match('^%s*(.-)$'); end
    local lower = text:lower();
    if (lower:find('ninj', 1, true) or lower:find('dbl.atk/crit', 1, true) == 1) then return nil; end

    local names, value = text:match('^([%u/]+)%s*%+(%d+)$');
    if (names and names:find('/', 1, true)) then
        local out = {};
        for stat in names:gmatch('[^/]+') do
            if (not STATS[stat]) then return nil; end
            out[#out + 1] = { stat = pet .. stat, value = tonumber(value), unit = '' };
        end
        return out;
    end

    local out = {};
    local rest = text:gsub('([%a_][%a_%. ]-)[%s:]*([%+%-])%s?(%d+)(%%?)', function (stat, sign, n, unit)
        stat = stat:gsub('^[%. ]+', ''):gsub('%s+', ' '):match('^(.-)%s*$');
        out[#out + 1] = { stat = pet .. stat, value = tonumber(sign .. n), unit = unit };
        return '';
    end);
    if (#out == 0 or rest:find('[^/%s%.]')) then return nil; end
    return out;
end

-- Names that differ only in spelling between sets, and the totals the game caps.
local ALIAS = { crithitchance = 'crithitrate', crithitdmg = 'crithitdamage', skillchaindamage = 'sklchndmg',
    spellinterruptdown = 'spellinterruptionratedown', mdmg = 'magicdamage' };
local CAPS = { affinity = 20, fastcast = 80, quadrupleattack = 15 };
local SLOT_ORDER = { 0, 1, 2, 3, 4, 9, 11, 12, 5, 6, 13, 14, 15, 10, 7, 8 };

-- What the planned sets add up to: lines of text, and the effects that are not plain numbers.
function dungeon.totals(plan)
    local order, sum, other_order, other = {}, {}, {}, {};
    for _, slot in ipairs(SLOT_ORDER) do
        local piece = plan['s' .. slot];
        local d = piece and piece.dungeon;
        local preset = d and dungeon.preset(d.tier, d.color, d.letter, dungeon.result(d));
        for _, line in ipairs(preset and preset.lines or {}) do
            local parts = dungeon.parse(line);
            if (not parts) then
                if (not other[line]) then other_order[#other_order + 1] = line; other[line] = 0; end
                other[line] = other[line] + 1;
            end
            for _, part in ipairs(parts or {}) do
                local base = part.stat:lower():gsub('[^%a:_]', '');
                local key = (ALIAS[base] or base) .. part.unit;
                if (not sum[key]) then
                    sum[key] = { stat = part.stat, unit = part.unit, value = 0, cap = CAPS[ALIAS[base] or base] };
                    order[#order + 1] = key;
                end
                sum[key].value = sum[key].value + part.value;
            end
        end
    end
    local lines, others = {}, {};
    for _, key in ipairs(order) do
        local t = sum[key];
        lines[#lines + 1] = ('%s %+d%s%s'):format(t.stat, t.value, t.unit,
            (t.cap and t.value > t.cap) and ('  (over the cap of %d)'):format(t.cap) or '');
    end
    for _, line in ipairs(other_order) do
        others[#others + 1] = other[line] > 1 and ('%s  x%d'):format(line, other[line]) or line;
    end
    return lines, others;
end

return dungeon;
