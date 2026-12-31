addon.name    = 'augkeeper';
addon.author  = 'sarthax';
addon.version = '0.5.0';
addon.desc    = 'Plans Mog Garden and dungeon augments, gathers the materials and trades at Valhalla\'s Mog Garden chests, after you confirm.';

require('common');
local chat = require('chat');
local settings = require('settings');
local core = require('core');
local data = require('data');
local ui = require('ui');
local icons = require('icons');
local planner = require('planner');
local buyer = require('buyer');
local history = require('history');
local gear_augments = require('gear_augments');
local dungeon = require('dungeon');
local npc = require('npc');

local RESULT_WAIT = 10;   -- seconds to wait for the chest

local MOVE_PAUSE = 0.6;   -- seconds between moves
local MOVE_TIMEOUT = 5;
local AH_COMMAND = '/s @ah';   -- Valhalla's command that opens the auction house
local AH_OPEN_WAIT = 10;
local NO_AUCTION, RARE = 0x0040, 0x8000;   -- item flags

local app = { log = {}, selected = {}, gear = nil, note = nil };
local MENU_WAIT = 120;    -- seconds to choose the set in the dungeon chest's menu

local state = { bags = nil, scanned = -10, confirming = nil, pending = nil, moves = nil,
    order = nil, only = nil, opening = nil,
    offer = nil, errand = nil, bank = nil, badges = nil };

-- plan: see planner.lua. prices: { i<item id> = { max, stack } }, 0 meaning never buy.
local config = settings.load(T{ plan = T{}, sets = T{}, prices = T{}, budget = 0, stepped = true, badge_limit = 5000 });

local function say(text)
    print(chat.header(addon.name):append(chat.message(text)));
    table.insert(app.log, 1, os.date('%H:%M:%S ') .. text);
    app.log[21] = nil;
end

local function memory() return AshitaCore:GetMemoryManager(); end
local function my_index() return memory():GetParty():GetMemberTargetIndex(0); end
local function zone() return memory():GetParty():GetMemberZone(0); end
local function resource(id) return AshitaCore:GetResourceManager():GetItemById(id); end

function app.name(id)
    if (id == core.GIL) then return 'Gil'; end
    local item = resource(id);
    if (item and item.Name[1]) then return item.Name[1]; end
    return '#' .. tostring(id);
end

-- { level, slots } for equipment, nil for anything else.
function app.equipment(id)
    local item = id and resource(id);
    if (not item or (item.Slots or 0) == 0) then return nil; end
    return { level = item.Level or 0, slots = item.Slots };
end

-- Mog House flag, the same scan as the Porter addon.
local zone_flags, zone_offset = 0, 0;
if (ashita.memory) then
    zone_flags = ashita.memory.find('FFXiMain.dll', 0,
        '8B8C24040100008B90????????0BD18990????????8B15????????8B82', 0, 0);
    if (zone_flags ~= 0) then
        zone_offset = ashita.memory.read_uint32(zone_flags + 0x09);
        zone_flags = zone_offset ~= 0 and ashita.memory.read_uint32(zone_flags + 0x17) or 0;
    end
end

local function in_mog_house()
    if (zone_flags == 0) then return false; end
    local pointer = ashita.memory.read_uint32(zone_flags);
    return pointer ~= 0 and bit.band(ashita.memory.read_uint32(pointer + zone_offset), 0x100) == 0x100;
end

local function equipped_slots()
    local inv, out = memory():GetInventory(), {};
    for slot = 0, 15 do
        local e = inv:GetEquippedItem(slot);
        if (e and e.Index % 256 ~= 0) then
            out[(math.floor(e.Index / 256) % 256) .. ':' .. (e.Index % 256)] = slot;
        end
    end
    return out;
end

local function read_bags()
    local inv, worn, bags = memory():GetInventory(), equipped_slots(), { sizes = {} };
    for container in pairs(core.BAG_NAMES) do
        local list = {};
        for i = 1, inv:GetContainerCountMax(container) do
            local item = inv:GetContainerItem(container, i);
            if (item and item.Id ~= 0 and item.Id ~= 65535 and item.Count > 0) then
                -- Extra starting 2 or 3 is an augmented piece of equipment.
                local kind = item.Extra and item.Extra:byte(1) or 0;
                list[#list + 1] = { index = item.Index, id = item.Id, count = item.Count, flags = item.Flags,
                    augmented = (kind == 2 or kind == 3), equipped = worn[container .. ':' .. item.Index] ~= nil,
                    worn = worn[container .. ':' .. item.Index], extra = item.Extra };
            end
        end
        bags[container] = list;
        bags.sizes[container] = inv:GetContainerCountMax(container);
    end
    return bags;
end

local function scan(force)
    if (not force and os.clock() - state.scanned < 1) then return state.bags; end
    state.scanned = os.clock();
    state.bags = read_bags();
    return state.bags;
end

function app.bags() return state.bags or scan(true); end
function app.access() return core.access(in_mog_house()); end
function app.pending() return state.pending; end
function app.confirming() return state.confirming; end
function app.moving() return state.moves ~= nil; end

-- Any change of choice withdraws the list waiting for Confirm.
function app.cancel() state.confirming, state.offer, state.errand = nil, nil, nil; end

function app.pick(ref)
    state.confirming = nil;
    app.gear = ref;
    -- Drop what the new item cannot take.
    local equipment = ref and app.equipment(ref.id);
    local kept = {};
    for _, augment in ipairs(app.selected) do
        if (equipment and not core.unfit(equipment, augment)) then kept[#kept + 1] = augment; end
    end
    app.selected = kept;
end

function app.is_selected(augment)
    for i, other in ipairs(app.selected) do
        if (other.key == augment.key) then return i; end
    end
end

function app.toggle(augment)
    state.confirming = nil;
    local i = app.is_selected(augment);
    if (i) then table.remove(app.selected, i);
    elseif (not core.clash(app.selected, augment)) then app.selected[#app.selected + 1] = augment; end
end

function app.clear()
    state.confirming, app.selected = nil, {};
end

-- The chests around you: { [tier] = { index, id, distance } }.
local function chests()
    local out, entity = {}, memory():GetEntity();
    if (zone() ~= data.ZONE) then return out; end
    for tier = 1, 5 do
        local index, id = data.CHEST_INDEX + tier - 1, data.CHEST_ID + tier - 1;
        if (entity:GetRawEntity(index) ~= nil and entity:GetServerId(index) == id) then
            out[tier] = { index = index, id = id, tier = tier, distance = math.sqrt(entity:GetDistance(index)) };
        end
    end
    return out;
end

local function needed_tier()
    local tier = 1;
    for _, augment in ipairs(app.selected) do tier = math.max(tier, augment.tier); end
    return tier;
end

-- The chest to trade with: the targeted one if its tier is high enough, else the lowest that is.
-- Removing augments works with any tier.
function app.chest(strip)
    if (zone() ~= data.ZONE) then return nil, 'go to your Mog Garden'; end
    local found, need = chests(), strip and 1 or needed_tier();
    local target = memory():GetTarget():GetTargetIndex(0);
    for tier = need, 5 do
        local c = found[tier];
        if (c and c.index == target and c.distance <= core.RANGE) then return c; end
    end
    local nearest;
    for tier = need, 5 do
        local c = found[tier];
        if (c) then
            if (c.distance <= core.RANGE) then return c; end
            if (not nearest or c.distance < nearest) then nearest = c.distance; end
        end
    end
    if (nearest) then return nil, ('walk up to a Tier %d chest (%.1f yalms)'):format(need, nearest); end
    return nil, ('no Tier %d chest is here'):format(need);
end

local function gil()
    local item = memory():GetInventory():GetContainerItem(0, 0);
    return item and item.Count or 0;
end

-- The trade that would be sent now, or nil and why not.
function app.plan(strip)
    if (strip) then return core.strip_plan(app.bags(), app.gear, gil()); end
    local equipment = app.gear and app.equipment(app.gear.id);
    if (app.gear and not equipment) then return nil, 'that is not equipment'; end
    local plan, why, missing = core.plan(app.bags(), app.gear, equipment, app.selected);
    if (missing) then why = why .. ': ' .. app.name(missing); end
    return plan, why;
end

function app.can_trade(strip)
    if (state.pending) then return nil, 'waiting for the chest'; end
    if (state.moves) then return nil, 'moving items'; end
    if (app.buyer.active) then return nil, 'buying catalysts'; end
    if (app.npc.active) then return nil, 'talking to an NPC'; end
    local plan, why = app.plan(strip);
    if (not plan) then return nil, why; end
    local chest, reason = app.chest(strip);
    if (not chest) then return nil, reason; end
    if (memory():GetEntity():GetStatus(my_index()) ~= 0) then return nil, 'you are busy'; end
    return plan, nil, chest;
end

function app.prepare(strip)
    scan(true);
    local plan, why, chest = app.can_trade(strip);
    if (not plan) then say('Cannot trade: ' .. why .. '.'); return; end
    plan.chest = chest.tier;
    state.confirming, state.offer, state.errand = plan, nil, nil;
    local parts = {};
    for _, item in ipairs(plan.items) do parts[#parts + 1] = ('%s x%d'):format(app.name(item.id), item.count); end
    say(('Trade %s to the Tier %d chest? Press Confirm or type /ak confirm.'):format(table.concat(parts, ', '), chest.tier));
    if (plan.strip) then say('WARNING: this REMOVES all augments from the item.');
    elseif (plan.augmented) then say('WARNING: this item is already augmented; its augments will be replaced.'); end
end

-- Sends the one trade that was shown, and only if nothing changed since.
function app.confirm()
    if (state.offer) then return app.confirm_dungeon(); end
    if (state.errand) then return app.confirm_errand(); end
    local shown = state.confirming;
    if (not shown or state.pending) then say('Nothing to confirm.'); return; end
    state.confirming = nil;
    scan(true);
    local plan, why, chest = app.can_trade(shown.strip);
    if (not plan) then say('Not sent: ' .. why .. '.'); return; end
    if (chest.tier ~= shown.chest or not core.same_plan(shown, plan)) then
        say('Not sent: your inventory or the chest changed. Check the list again.');
        return;
    end
    local counts = {};
    for _, item in ipairs(state.bags[0]) do counts[item.index] = item.count; end
    for _, item in ipairs(plan.items) do item.had = counts[item.index]; end
    AshitaCore:GetPacketManager():AddOutgoingPacket(0x36, core.trade_packet(chest.id, chest.index, plan.items));
    state.pending = { plan = plan, at = os.clock() };
    say(('Trade sent to the Tier %d chest.'):format(chest.tier));
end

local function check_result()
    local p = state.pending;
    if (not p) then return; end
    scan(os.clock() - state.scanned > 0.5);
    if (p.plan.slot) then return app.check_dungeon(p); end
    local name = app.name(p.plan.items[p.plan.strip and 2 or 1].id);
    if (core.consumed(state.bags, p.plan)) then
        state.pending = nil;
        if (not p.plan.strip and planner.mark_done(config.plan, p.plan.items[1].id, p.plan.augments)) then
            settings.save();
        end
        app.gear, app.selected = nil, {};
        if (p.plan.strip) then say(('The chest took the trade. Check that %s has no augments.'):format(name));
        else say(('The chest took the catalysts. Check the augments on %s.'):format(name)); end
    elseif (os.clock() - p.at > RESULT_WAIT) then
        state.pending = nil;
        say('The chest did not take the trade. Is this chest unlocked, and do the augments suit the item? Nothing is sent again by itself.');
    end
end

function app.fetch()
    state.confirming = nil;
    if (state.moves or app.buyer.active or app.npc.active) then return; end
    scan(true);
    local moves, short = core.fetch_moves(state.bags, app.gear, app.selected, app.access());
    for _, id in ipairs(short) do say(('Not enough %s within reach.'):format(app.name(id))); end
    if (#moves == 0) then
        if (#short == 0) then say('Everything is in your inventory.'); end
        return;
    end
    state.moves = moves;
end

function app.stop()
    if (state.pending and state.pending.plan.slot) then state.pending = nil; end
    state.moves, state.confirming, state.offer, state.errand = nil, nil, nil, nil;
    app.npc:stop('you stopped it');
end

local function slot_in(bags, c, index)
    for _, item in ipairs(bags[c] or {}) do
        if (item.index == index) then return item; end
    end
end

local function inventory_count(bags, id)
    local n = 0;
    for _, item in ipairs(bags[0] or {}) do
        if (item.id == id) then n = n + item.count; end
    end
    return n;
end

-- One move at a time: send it, wait until it shows up, pause, send the next.
local function move_step()
    local moves = state.moves;
    if (not moves) then return; end
    local move, now = moves[1], os.clock();
    if (now < (moves.after or 0)) then return; end
    local bags = scan(true);
    if (not move) then
        state.moves = nil;
        say('Items are in your inventory.');
    elseif (not move.sent) then
        local item = slot_in(bags, move.from, move.index);
        if (not item or item.id ~= move.id or item.count < move.count or item.flags ~= 0) then
            state.moves = nil;
            say(('Stopped: %s is no longer where it was.'):format(app.name(move.id)));
        elseif (#bags[0] >= bags.sizes[0]) then
            state.moves = nil;
            say('Stopped: your inventory is full.');
        else
            move.sent, move.before = now, inventory_count(bags, move.id);
            AshitaCore:GetPacketManager():AddOutgoingPacket(0x29, core.move_packet(move.count, move.from, move.index));
        end
    elseif (inventory_count(bags, move.id) >= move.before + move.count) then
        table.remove(moves, 1);
        moves.after = now + MOVE_PAUSE;
        if (move.gear) then
            for _, item in ipairs(bags[0]) do
                if (item.id == move.id) then app.gear = { container = 0, index = item.index, id = item.id }; end
            end
        end
    elseif (now - move.sent > MOVE_TIMEOUT) then
        state.moves = nil;
        say(('Stopped: %s did not arrive.'):format(app.name(move.id)));
    end
end

----------------------------------------------------------------
-- the planner
----------------------------------------------------------------
function app.plans() return config.plan; end

local function was(item) return gear_augments.text(gear_augments.read(item.extra)); end

local function changed()
    state.order, state.offer, state.errand, app.note = nil, nil, nil, nil;
    settings.save();
end

local function owned(id)
    local n = 0;
    for _, c in ipairs(core.BAG_ORDER) do
        for _, item in ipairs(app.bags()[c] or {}) do
            if (item.id == id) then n = n + item.count; end
        end
    end
    return n;
end

-- Items that could be planned for a slot: everything you own that fits and has a copy to spare.
-- Every copy you could put in a slot, the worn ones first. Identical copies show once.
function app.choices(slot)
    local out, seen = {}, {};
    for _, c in ipairs(core.BAG_ORDER) do
        for _, item in ipairs(app.bags()[c] or {}) do
            local equipment = app.equipment(item.id);
            if (equipment and planner.fits(equipment.slots, slot)
                    and planner.used(config.plan, item.id, slot) < owned(item.id)) then
                local augments = was(item);
                local where = item.equipped and 'worn' or core.BAG_NAMES[c];
                local key = item.id .. '|' .. where .. '|' .. augments;
                if (not seen[key]) then
                    seen[key] = true;
                    out[#out + 1] = { id = item.id, level = equipment.level, worn = item.equipped == true,
                        where = where, augments = augments };
                end
            end
        end
    end
    table.sort(out, function (a, b)
        if (a.worn ~= b.worn) then return a.worn; end
        if (a.level ~= b.level) then return a.level > b.level; end
        if (a.id ~= b.id) then return app.name(a.id) < app.name(b.id); end
        return a.where .. a.augments < b.where .. b.augments;
    end);
    return out;
end

-- augments: what is on the copy that was picked, so that copy is the one the plan follows.
function app.plan_item(slot, id, augments)
    local piece = config.plan[planner.key(slot)];
    if (piece and not piece.id) then
        local why = app.misfit(piece, slot, id);
        if (why) then app.note = ('%s cannot take this plan: %s.'):format(app.name(id), why); return; end
        piece.id, piece.was, piece.done = id, augments or '', false;
    else
        config.plan[planner.key(slot)] = T{ id = id, augments = T{}, done = false, was = augments or '' };
    end
    changed();
end

-- Why an item cannot be added to augments already planned, or nil.
function app.misfit(piece, slot, id)
    local equipment = app.equipment(id);
    if (not equipment or not planner.fits(equipment.slots, slot)) then return 'it does not go in this slot'; end
    local d = piece.dungeon;
    if (d and equipment.level < dungeon.TIERS[d.tier].level) then
        return ('tier %d needs a Lv%d item'):format(d.tier, dungeon.TIERS[d.tier].level);
    end
    for _, augment in ipairs(planner.augments(piece)) do
        local why = core.unfit(equipment, augment);
        if (why) then return augment.name .. ' ' .. why; end
    end
end

-- A slot planned before there is an item for it. system: 'mog' or 'dungeon'.
function app.plan_blank(slot, system)
    if (config.plan[planner.key(slot)]) then return; end
    config.plan[planner.key(slot)] = T{ augments = T{}, done = false };
    if (system == 'dungeon') then app.set_system(slot, 'dungeon'); else changed(); end
end

-- Takes the item out of a slot and keeps its planned augments.
function app.drop_item(slot)
    local piece = config.plan[planner.key(slot)];
    if (not piece) then return; end
    piece.id, piece.was, piece.done = nil, nil, false;
    changed();
end

-- Plans what you are wearing into the empty slots.
function app.fill_worn()
    scan(true);
    local n = 0;
    for _, c in ipairs(core.BAG_ORDER) do
        for _, item in ipairs(app.bags()[c] or {}) do
            local key = item.worn and planner.key(item.worn);
            local piece = key and config.plan[key];
            if (key and not piece and app.equipment(item.id)) then
                config.plan[key] = T{ id = item.id, augments = T{}, done = false, was = was(item) };
                n = n + 1;
            elseif (piece and not piece.id and not app.misfit(piece, item.worn, item.id)) then
                piece.id, piece.was = item.id, was(item);
                n = n + 1;
            end
        end
    end
    if (n > 0) then changed(); end
end

function app.reset_plan()
    config.plan = T{};
    changed();
end

----------------------------------------------------------------
-- saved plans
----------------------------------------------------------------
local function copy_plan(plan)
    local out = T{};
    for slot, piece in pairs(plan) do
        local keys = T{};
        for i, key in ipairs(piece.augments or {}) do keys[i] = key; end
        local d = piece.dungeon;
        out[slot] = T{ id = piece.id, augments = keys, done = piece.done == true, was = piece.was,
            dungeon = d and T{ tier = d.tier, color = d.color, letter = d.letter, goal = d.goal, have = d.have } };
    end
    return out;
end

local function find_set(name)
    for key, set in pairs(config.sets) do
        if (set.name == name) then return key, set; end
    end
end

function app.saved_plans()
    local out = {};
    for _, set in pairs(config.sets) do out[#out + 1] = set.name; end
    table.sort(out);
    return out;
end

-- Saving under a name already used replaces that one.
function app.save_plan(name)
    name = name:gsub('[^%w %-_%.]', ''):match('^%s*(.-)%s*$');
    if (name == '') then app.note = 'Type a name for the plan first.'; return; end
    if (not next(config.plan)) then app.note = 'The plan is empty.'; return; end
    local key = find_set(name);
    if (not key) then
        local n = 1;
        while (config.sets['n' .. n]) do n = n + 1; end
        key = 'n' .. n;
    end
    config.sets[key] = T{ name = name, plan = copy_plan(config.plan) };
    changed();
    app.note = ('Saved the plan "%s".'):format(name);
end

function app.load_plan(name)
    local _, set = find_set(name);
    if (not set) then return; end
    config.plan = copy_plan(set.plan);
    changed();
    app.note = ('Loaded the plan "%s".'):format(name);
end

function app.delete_plan(name)
    local key = find_set(name);
    if (not key) then return; end
    config.sets[key] = nil;
    changed();
    app.note = ('Deleted the saved plan "%s".'):format(name);
end

function app.unplan(slot)
    config.plan[planner.key(slot)] = nil;
    changed();
end

function app.set_done(slot, done)
    local piece = config.plan[planner.key(slot)];
    if (piece) then piece.done = done; changed(); end
end

-- What the augment list needs to edit one planned piece.
function app.piece_view(slot)
    local piece = config.plan[planner.key(slot)];
    local view = { gear = { id = piece.id or 0 }, selected = planner.augments(piece),
        equipment = app.equipment, bags = app.bags, name = app.name };
    if (not piece.id) then   -- no item yet: nothing is ruled out but what the slot itself rules out
        view.equipment = function () return { level = 99, slots = 2 ^ slot }; end
    end
    function view.is_selected(augment)
        for i, key in ipairs(piece.augments) do
            if (key == augment.key) then return i; end
        end
    end
    function view.toggle(augment)
        local i = view.is_selected(augment);
        if (i) then table.remove(piece.augments, i);
        elseif (not core.clash(planner.augments(piece), augment)) then piece.augments[#piece.augments + 1] = augment.key;
        else return; end
        piece.done = false;
        view.selected = planner.augments(piece);
        changed();
    end
    return view;
end

-- Puts the Augment tab's item and augments into the plan.
function app.add_to_plan()
    local equipment = app.gear and app.equipment(app.gear.id);
    if (not equipment or #app.selected == 0) then return; end
    local slot = planner.slot_for(config.plan, app.gear.id, equipment.slots, owned(app.gear.id));
    if (not slot) then return; end
    local keys = T{};
    for _, augment in ipairs(app.selected) do keys[#keys + 1] = augment.key; end
    local item = core.find_gear(app.bags(), app.gear.container, app.gear.index, app.gear.id);
    config.plan[planner.key(slot)] = T{ id = app.gear.id, augments = keys, done = false, was = item and was(item) or '' };
    changed();
    say(('Added %s to the plan.'):format(app.name(app.gear.id)));
end

-- The copy of an item a slot is about: augmented once done, else the one like the copy picked.
local function copy_of(piece, slot)
    if (not piece.id) then return nil; end
    local best, rank = nil, 0;
    for _, c in ipairs(core.BAG_ORDER) do
        for _, item in ipairs(app.bags()[c] or {}) do
            if (item.id == piece.id) then
                local r = 1 + ((piece.done and item.augmented) and 8 or 0) + ((piece.was == was(item)) and 4 or 0)
                    + (item.worn == slot and 2 or 0) + (item.augmented and 1 or 0);
                if (r > rank) then best, rank = item, r; end
            end
        end
    end
    return best;
end

-- The copy of a planned piece that can be traded now: in the inventory, not worn or in use. Without
-- one, why not, and the copy in another bag that could be moved over.
function app.ready(slot)
    local piece = config.plan[planner.key(slot)];
    if (not piece) then return nil; end
    if (not piece.id) then return nil, 'No item yet: add one when you have it.'; end
    local ready, elsewhere, worn, rank = nil, nil, false, 0;
    for _, c in ipairs(core.BAG_ORDER) do
        for _, item in ipairs(app.bags()[c] or {}) do
            if (item.id == piece.id) then
                if (item.equipped) then worn = true;
                elseif (item.flags == 0) then
                    if (c == 0) then
                        local r = piece.was == was(item) and 2 or 1;
                        if (r > rank) then ready, rank = { container = c, index = item.index, id = item.id }, r; end
                    elseif (app.access()[c] and (not elsewhere or piece.was == was(item))) then
                        elsewhere = { from = c, index = item.index, id = item.id, count = 1 };
                    end
                end
            end
        end
    end
    if (ready) then return ready; end
    if (worn) then return nil, 'You are wearing it: unequip it before it can be traded.', elsewhere; end
    if (elsewhere) then
        return nil, ('It is in your %s: move it to your inventory.'):format(core.BAG_NAMES[elsewhere.from]), elsewhere;
    end
    return nil, 'It is not in your inventory or any bag you can reach from here.';
end

function app.bring(slot)
    if (state.moves or app.buyer.active or app.npc.active) then return; end
    scan(true);
    local ready, _, move = app.ready(slot);
    if (ready or not move) then return; end
    state.moves = { move };
end

-- Puts a planned piece on the Augment tab, ready to trade.
function app.use_piece(slot)
    local piece = config.plan[planner.key(slot)];
    if (not piece) then return; end
    scan(true);
    local found, why = app.ready(slot);
    if (not found) then app.note = why; return; end
    app.selected = planner.augments(piece);
    app.pick(found);
    app.note = ('%s is ready on the Augment tab.'):format(app.name(piece.id));
end

-- The planned item of a slot and the augments on it now.
function app.slot_info(slot)
    local piece = config.plan[planner.key(slot)];
    local item = piece and copy_of(piece, slot);
    return { piece = piece, item = item, augments = item and gear_augments.read(item.extra) or {} };
end

-- Every augmented item you own.
function app.augmented_items()
    local out = {};
    for _, c in ipairs(core.BAG_ORDER) do
        for _, item in ipairs(app.bags()[c] or {}) do
            local augments = item.augmented and app.equipment(item.id) and gear_augments.read(item.extra);
            if (augments and #augments > 0) then
                out[#out + 1] = { id = item.id, bag = core.BAG_NAMES[c], worn = item.equipped, augments = augments };
            end
        end
    end
    return out;
end

function app.done_count()
    local n = 0;
    for _, piece in pairs(config.plan) do n = n + ((piece.done and not piece.dungeon) and 1 or 0); end
    return n;
end

-- Puts every finished piece back on the shopping list.
function app.reopen()
    for _, piece in pairs(config.plan) do
        if (not piece.dungeon) then piece.done = false; end
    end
    changed();
end

----------------------------------------------------------------
-- dungeon augments
----------------------------------------------------------------
-- The nearest entity of a name: { index, id, distance }. Zone NPCs sit below index 1024.
local found_at = {};
local function find_entity(name)
    local entity = memory():GetEntity();
    local function at(i)
        if (entity:GetRawEntity(i) ~= nil and entity:GetName(i) == name) then
            return { index = i, id = entity:GetServerId(i), distance = math.sqrt(entity:GetDistance(i)) };
        end
    end
    local best = found_at[name] and at(found_at[name]);
    if (best and best.distance <= core.RANGE) then return best; end
    best = nil;
    for i = 0, 1023 do
        local e = at(i);
        if (e and (not best or e.distance < best.distance)) then best = e; end
    end
    found_at[name] = best and best.index;
    return best;
end

app.npc = npc.new({
    send = function (id, bytes) AshitaCore:GetPacketManager():AddOutgoingPacket(id, bytes); end,
    now = os.clock,
    say = say,
    player = function () return memory():GetParty():GetMemberName(0); end,
    find = find_entity,
    zone = zone,
    idle = function () return memory():GetEntity():GetStatus(my_index()) == 0; end,
    count = function (id) return inventory_count(scan(true), id); end,
    room = function (id)
        local bags = scan(true);
        if (#bags[0] < bags.sizes[0]) then return true; end
        local item = resource(id);
        for _, held in ipairs(bags[0]) do
            if (held.id == id and held.count < (item and item.StackSize or 1)) then return true; end
        end
        return false;
    end,
    stack = function (index)
        for _, item in ipairs(scan(true)[0]) do
            if (item.index == index) then return item.id, item.count, item.flags == 0 and not item.equipped; end
        end
    end,
    stored = function (name, n)
        if (state.bank) then state.bank[name] = (state.bank[name] or 0) + n; end
    end,
    banked = function (counts) state.bank = counts; end,
    took = function (name, n)
        if (state.bank) then state.bank[name] = math.max(0, (state.bank[name] or 0) - n); end
    end,
    badges = function (n) state.badges = n; end,
});

function app.bank() return state.bank; end
function app.badges() return state.badges; end
function app.badge_limit() return config.badge_limit; end
function app.set_badge_limit(value)
    config.badge_limit = math.min(math.max(0, math.floor(value)), 999999999);
    changed();
end

function app.dungeon_rows() return dungeon.rows(config.plan, app.bags(), state.bank); end

local function level_of(id)
    if (not id) then return 99; end
    local equipment = app.equipment(id);
    return equipment and equipment.level or 0;
end

-- Which system a planned piece uses. A piece takes one or the other.
function app.set_system(slot, system)
    local piece = config.plan[planner.key(slot)];
    if (not piece or (system == 'dungeon') == (piece.dungeon ~= nil)) then return; end
    if (system == 'dungeon') then
        local tier = dungeon.best_tier(level_of(piece.id));
        if (not tier) then app.note = 'Dungeon augments need an item of Lv20 or higher.'; return; end
        piece.dungeon = T{ tier = tier, color = 'Green', letter = 'A', goal = 'HQ', have = 'none' };
        piece.augments = T{};
    else
        piece.dungeon = nil;
    end
    piece.done = false;
    changed();
end

-- Changes one of tier, color, letter, goal or have.
function app.set_dungeon(slot, field, value)
    local piece = config.plan[planner.key(slot)];
    local d = piece and piece.dungeon;
    if (not d or d[field] == value) then return; end
    if (field == 'tier' and level_of(piece.id) < dungeon.TIERS[value].level) then return; end
    d[field] = value;
    if (not dungeon.preset(d.tier, d.color, d.letter, 'NQ')) then d.letter = dungeon.letters(d.tier, d.color)[1]; end
    piece.done = false;
    changed();
end

-- Moves the pells and rift items the plan needs from other bags.
function app.fetch_materials()
    if (state.moves or app.buyer.active or app.npc.active) then return; end
    scan(true);
    local need = {};
    for _, row in ipairs(app.dungeon_rows()) do need[row.id] = row.need; end
    local moves = core.fetch_moves(state.bags, nil, dungeon.wanted(need), app.access());
    if (#moves == 0) then app.note = 'There is nothing to move from the bags you can reach.'; return; end
    app.note = nil;
    state.moves = moves;
end

-- The next trade for a planned piece and the chest, or nil, why not.
function app.dungeon_trade(slot)
    if (state.pending) then return nil, 'waiting for the chest'; end
    if (state.moves) then return nil, 'moving items'; end
    if (app.npc.active) then return nil, 'talking to an NPC'; end
    local piece = config.plan[planner.key(slot)];
    if (not piece or not piece.dungeon) then return nil, 'no dungeon augment is planned'; end
    if (not piece.id) then return nil, 'no item yet'; end
    local plan, why = dungeon.trade(app.bags(), piece, app.equipment(piece.id),
        function (item) return piece.was == was(item); end, app.name);
    if (not plan) then return nil, why; end
    if (zone() ~= dungeon.ZONE) then return nil, 'go to the dungeon zone'; end
    local chest = find_entity(dungeon.CHEST);
    if (not chest) then return nil, 'no ' .. dungeon.CHEST .. ' is here'; end
    if (chest.distance > core.RANGE) then
        return nil, ('walk up to the %s (%.1f yalms)'):format(dungeon.CHEST, chest.distance);
    end
    if (memory():GetEntity():GetStatus(my_index()) ~= 0) then return nil, 'you are busy'; end
    plan.slot = slot;
    return plan, nil, chest;
end

-- "Green set A (HQ, tier 5)": what to pick in the chest's menu.
function app.choice_text(slot, quality)
    local d = config.plan[planner.key(slot)].dungeon;
    return ('%s set %s (%s, tier %d)'):format(d.color, d.letter, quality, d.tier);
end

function app.offer() return state.offer; end
function app.errand() return state.errand; end

function app.prepare_dungeon(slot)
    scan(true);
    local plan, why = app.dungeon_trade(slot);
    if (not plan) then app.note = 'Cannot trade: ' .. why .. '.'; return; end
    state.confirming, state.errand, state.offer, app.note = nil, nil, plan, nil;
end

function app.confirm_dungeon()
    local shown = state.offer;
    if (not shown or state.pending) then say('Nothing to confirm.'); return; end
    state.offer = nil;
    scan(true);
    local plan, why, chest = app.dungeon_trade(shown.slot);
    if (not plan) then say('Not sent: ' .. why .. '.'); return; end
    if (plan.quality ~= shown.quality or not core.same_plan(shown, plan)) then
        say('Not sent: your inventory changed. Check the list again.');
        return;
    end
    local counts = {};
    for _, item in ipairs(state.bags[0]) do counts[item.index] = item.count; end
    for _, item in ipairs(plan.items) do item.had = counts[item.index]; end
    AshitaCore:GetPacketManager():AddOutgoingPacket(0x36, core.trade_packet(chest.id, chest.index, plan.items));
    state.pending = { plan = plan, at = os.clock() };
    say(('Traded. In the chest menu choose %s.'):format(app.choice_text(plan.slot, plan.quality)));
end

function app.check_dungeon(p)
    local piece = config.plan[planner.key(p.plan.slot)];
    if (core.consumed(state.bags, p.plan)) then
        state.pending = nil;
        if (piece and piece.dungeon and piece.id == p.plan.items[1].id) then
            dungeon.traded(piece, p.plan.quality);
            for _, item in ipairs(state.bags[0]) do
                if (item.index == p.plan.items[1].index and item.id == piece.id) then piece.was = was(item); end
            end
            settings.save();
        end
        say(('The chest took the materials. Check the augments on %s.'):format(app.name(p.plan.items[1].id)));
    elseif (os.clock() - p.at > MENU_WAIT) then
        state.pending = nil;
        say('The chest has not taken the materials, so nothing is marked done.');
    end
end

-- A visit to the bank or shop that would be made now, or nil and why not.
local function priced(type, lines, cost)
    if (cost > config.badge_limit) then
        return nil, ('that costs %d badges and your limit is %d'):format(cost, config.badge_limit);
    end
    if (state.badges and cost > state.badges) then
        return nil, ('that costs %d badges and you have %d'):format(cost, state.badges);
    end
    return { type = type, lines = lines, cost = cost };
end

-- What the plan is short of. type: 'return' or 'buy'.
local function plan_order(type)
    if (not state.bank) then return nil, 'read the bank first, so nothing is bought that you already stored'; end
    local lines, cost = {}, 0;
    for _, row in ipairs(app.dungeon_rows()) do
        local count = type == 'buy' and row.buy or row.withdraw;
        if (count > 0) then
            lines[#lines + 1] = { name = row.name, count = count };
            if (type == 'buy') then cost = cost + count * row.price; end
        end
    end
    if (#lines == 0) then
        return nil, type == 'buy' and 'nothing has to be bought' or 'there is nothing to take from the bank';
    end
    return priced(type, lines, cost);
end

-- One material and a number you chose, whatever the plan says.
local function hand_order(type, name, count)
    local item = dungeon.by_name[name];
    if (not item or count < 1) then return nil, 'enter how many you want'; end
    if (type == 'return') then
        if (not state.bank) then return nil, 'read the bank first'; end
        if (count > (state.bank[name] or 0)) then
            return nil, ('you have %d banked'):format(state.bank[name] or 0);
        end
    end
    return priced(type, { { name = name, count = count } }, type == 'buy' and count * item.price or 0);
end

-- Every stack of pells and rift items in the inventory, each traded to the Provisioner by itself.
local function store_order()
    local lines = {};
    for _, material in ipairs(dungeon.ITEMS) do
        for _, item in ipairs(app.bags()[0] or {}) do
            if (item.id == material.id and item.flags == 0 and not item.equipped and item.count > 0) then
                lines[#lines + 1] = { name = material.name, count = item.count, index = item.index };
            end
        end
    end
    if (#lines == 0) then return nil, 'there are no pells or rift items in your inventory'; end
    return { type = 'store', lines = lines, cost = 0 };
end

-- Puts an order up for confirmation. build is run again on Confirm.
local function prepare(build)
    scan(true);
    local errand, why = build();
    if (errand) then errand.build = build; end
    state.confirming, state.errand = nil, errand;
    app.note = why and (why .. '.') or nil;
end

function app.prepare_errand(type)
    if (type == 'store') then return prepare(store_order); end
    prepare(function () return plan_order(type); end);
end

function app.prepare_hand(type, name, count)
    prepare(function () return hand_order(type, name, count); end);
end

local function visit(errand)
    if (state.pending or state.moves or app.buyer.active) then
        app.note = 'Not started: a trade, a move or a purchase is running.';
        return;
    end
    local ok, why = app.npc:start(errand);
    app.note = not ok and ('Not started: ' .. why .. '.') or nil;
end

function app.read_bank()
    state.errand = nil;
    visit({ type = 'bank' });
end

-- Buying has to be confirmed twice.
function app.confirm_errand()
    local shown = state.errand;
    if (not shown) then say('Nothing to confirm.'); return; end
    state.errand = nil;
    scan(true);
    local errand = shown.build();
    local same = errand ~= nil and #errand.lines == #shown.lines and errand.cost == shown.cost;
    for i, line in ipairs(same and errand.lines or {}) do
        local old = shown.lines[i];
        same = same and line.name == old.name and line.count == old.count and line.index == old.index;
    end
    if (not same) then app.note = 'Not started: your inventory changed. Check the list again.'; return; end
    if (errand.type == 'buy' and not shown.final) then
        shown.final, state.errand = true, shown;
        say(('Final check: this spends %d badges. Press Spend, or type /ak confirm again.'):format(shown.cost));
        return;
    end
    visit(errand);
end

----------------------------------------------------------------
-- auction house sale history (read only)
----------------------------------------------------------------
local sales = {};   -- [item id] = { one = { sales }, stack = { sales } }
local fetcher = history.fetcher({
    send = function (bytes) AshitaCore:GetPluginManager():RaiseEvent(history.REQUEST, bytes); end,
    store = function (id, stack, list)
        sales[id] = sales[id] or {};
        sales[id][stack and 'stack' or 'one'] = { sales = list };
    end,
    done = function (f, why)
        if (why) then app.note = ('Price check stopped after %d answer(s): %s.'):format(f.got, why);
        else app.note = nil; end
    end,
});

function app.checking() return fetcher:busy() and fetcher:left() or nil; end

-- known, then { price, latest, n, last } or nil when nothing sold lately.
function app.sales(id, stack)
    local entry = sales[id] and sales[id][stack and 'stack' or 'one'];
    if (not entry) then return false; end
    return true, history.summary(entry, os.time());
end

-- Asks for the last sales of everything on the shopping list: singles, and stacks of what stacks.
function app.check_prices()
    local plugins = AshitaCore:GetPluginManager();
    if (not plugins:Get(history.PLUGIN)) then
        AshitaCore:GetChatManager():QueueCommand(-1, '/load ' .. history.PLUGIN);
        app.note = 'Loading the ' .. history.PLUGIN .. ' plugin; press the button again in a moment.';
        return;
    end
    local wants = {};
    for _, row in ipairs(app.shopping()) do
        if (not app.unsellable(row.id)) then
            wants[#wants + 1] = { row.id, stack = false };
            if (app.stack_size(row.id) > 1) then wants[#wants + 1] = { row.id, stack = true }; end
        end
    end
    app.note = nil;
    fetcher:add(wants);
end

ashita.events.register('plugin_event', 'augkeeper_plugin', function (e)
    if (e.name == history.RESPONSE or e.name == history.STATUS) then fetcher:receive(e.data); end
end);

----------------------------------------------------------------
-- shopping
----------------------------------------------------------------
app.buyer = buyer.new({
    send = function (bytes) AshitaCore:GetPacketManager():AddOutgoingPacket(0x04E, bytes); end,
    now = os.clock,
    say = say,
    gil = gil,
    free_slots = function ()
        scan(os.clock() - state.scanned > 0.5);
        return state.bags.sizes[0] - #state.bags[0];
    end,
    position = function ()
        local entity, index = memory():GetEntity(), my_index();
        return entity:GetLocalPositionX(index), entity:GetLocalPositionY(index);
    end,
    zone = zone,
    idle = function () return memory():GetEntity():GetStatus(my_index()) == 0; end,
});

function app.shopping() return planner.shopping(config.plan, app.bags()); end

function app.stack_size(id)
    local item = resource(id);
    return item and item.StackSize or 1;
end

function app.unsellable(id)
    local item = resource(id);
    if (item and bit.band(item.Flags or 0, NO_AUCTION) ~= 0) then
        return 'Cannot be sold on the auction house: you have to obtain it yourself.';
    end
end

function app.price(id)
    local p = config.prices['i' .. id];
    return { max = p and p.max or 0, stack = p ~= nil and p.stack == true };
end

function app.set_price(id, max, stack)
    config.prices['i' .. id] = T{ max = math.min(math.max(0, math.floor(max)), buyer.MAX_PRICE), stack = stack == true };
    changed();
end

function app.budget() return config.budget; end
function app.set_budget(value)
    config.budget = math.min(math.max(0, math.floor(value)), buyer.MAX_PRICE);
    changed();
end
function app.stepped() return config.stepped; end
function app.set_stepped(on) config.stepped = on == true; changed(); end

function app.order() return state.order; end

function app.open_ah()
    state.opening = os.clock();
    app.note = 'Opening the auction house...';
    AshitaCore:GetChatManager():QueueCommand(1, AH_COMMAND);
end

-- The order for everything short, or for one purchase of one item.
local function build_order(only)
    local wants = {};
    for _, row in ipairs(app.shopping()) do
        if ((not only or row.id == only) and not app.unsellable(row.id)) then
            local price = app.price(row.id);
            local size = price.stack and app.stack_size(row.id) or 1;
            local count = only and 1 or math.ceil(row.short / size);
            local item = resource(row.id);
            -- the game lets you hold one of a rare item
            if (item and bit.band(item.Flags or 0, RARE) ~= 0) then
                count = owned(row.id) > 0 and 0 or math.min(count, 1);
            end
            wants[#wants + 1] = { id = row.id, name = app.name(row.id), stack = price.stack and size > 1,
                count = count, max = price.max };
        end
    end
    return buyer.order(wants, config.budget, config.stepped);
end

-- Shows what would be bought. Nothing is sent until Confirm.
function app.prepare_buy(only)
    scan(true);
    local order, why = build_order(only);
    state.order, state.only = order, only;
    app.note = why and (why .. '.') or nil;
end

function app.cancel_buy() state.order = nil; end

function app.confirm_buy()
    local shown = state.order;
    if (not shown) then say('Nothing to confirm.'); return; end
    state.order = nil;
    scan(true);
    local order = build_order(state.only);
    if (not buyer.same(shown, order)) then
        app.note = 'Not started: your inventory or prices changed. Check the list again.';
        return;
    end
    if (state.pending or state.moves or app.npc.active) then
        app.note = 'Not started: a trade, a move or an NPC visit is running.';
        return;
    end
    local ok, why = app.buyer:start(order);
    app.note = not ok and ('Not started: ' .. why .. '.') or nil;
    if (ok) then state.confirming = nil; end
end

settings.register('settings', 'augkeeper_settings', function (s)
    if (s) then config = s; state.order = nil; end
    settings.save();
end);

ashita.events.register('command', 'command_cb', function (e)
    local args = e.command:args();
    if (#args == 0 or not args[1]:any('/ak', '/augkeeper')) then return; end
    e.blocked = true;
    local cmd = (args[2] or 'ui'):lower();
    if (cmd == 'ui') then
        ui.is_open[1] = not ui.is_open[1];
    elseif (cmd == 'confirm') then
        app.confirm();
    elseif (cmd == 'cancel') then
        app.cancel();
    elseif (cmd == 'stop') then
        app.stop();
        app.cancel_buy();
        app.buyer:stop('you stopped it');
    elseif (cmd == 'icons') then
        icons.diagnose(tonumber(args[3]) or 4096, say);
    else
        say('/ak | confirm | cancel | stop | icons');
    end
end);

ashita.events.register('packet_in', 'packet_in_cb', function (e)
    if (e.id == 0x000A) then
        app.buyer:stop('you changed zones');
        app.buyer.menu = nil;
        app.npc:stop('you changed zones');
        found_at = {};
        state.offer, state.errand = nil, nil;
        state.confirming, state.pending, state.moves, state.bags = nil, nil, nil, nil;
        state.order, state.opening = nil, nil;
        state.scanned = -10;
        app.gear = nil;
    elseif (e.id == 0x0017) then
        -- a menu the addon is answering is kept from the game, so no window opens for it
        if (app.npc:receive(e.data)) then e.blocked = true; end
    elseif (e.id == 0x04C) then
        app.buyer:receive(e.data);
        if (state.opening and app.buyer:at_ah()) then state.opening, app.note = nil, nil; end
    end
end);

ashita.events.register('d3d_present', 'present_cb', function ()
    if (memory():GetParty():GetMemberIsActive(0) == 0 or memory():GetPlayer():GetMainJob() == 0) then return; end
    check_result();
    move_step();
    app.buyer:tick();
    app.npc:tick();
    fetcher:tick(os.clock());
    if (state.opening and os.clock() - state.opening > AH_OPEN_WAIT) then
        state.opening = nil;
        app.note = 'The auction house did not open. Try from your Mog House, or open it at a counter.';
    end
    if (ui.is_open[1]) then scan(false); end
    ui.render(app);
end);

ashita.events.register('load', 'load_cb', function ()
    say('Loaded. /ak opens the window.');
end);
