-- The dungeon set editor on the Planner tab, and the Dungeon tab: materials, bank and badge shop. Draws only; actions go through the app table from augkeeper.lua.
local imgui = require('imgui');
local icons = require('icons');
local planner = require('planner');
local dungeon = require('dungeon');

local GREEN  = { 0.45, 0.85, 0.45, 1.0 };
local YELLOW = { 0.95, 0.80, 0.30, 1.0 };
local BLUE   = { 0.45, 0.70, 1.00, 1.0 };
local RED    = { 0.95, 0.45, 0.45, 1.0 };
local GREY   = { 0.60, 0.60, 0.60, 1.0 };

local function esc(s) return (s:gsub('%%', '%%%%')); end
local function wrapped(colour, text)
    imgui.PushTextWrapPos(0);
    imgui.TextColored(colour, esc(text));
    imgui.PopTextWrapPos();
end

local dungeon_ui = {};

-- Dormant: trading to the Dungeon Augment Chest is not offered until it is proven on the test server.
dungeon_ui.CHEST_TRADE = false;

local function choice(label, chosen, id)
    return imgui.SmallButton(((chosen and '* ' or '') .. label) .. '##' .. id);
end

local function lines_of(preset) return table.concat(preset.lines, ',  '); end

function dungeon_ui.editor(app, slot, piece)
    local d = piece.dungeon;
    local equipment = piece.id and app.equipment(piece.id);
    local level = not piece.id and 99 or (equipment and equipment.level or 0);

    imgui.Text('Chest tier');
    for tier = 2, 5 do
        local t = dungeon.TIERS[tier];
        imgui.SameLine();
        if (level < t.level) then
            imgui.TextColored(GREY, ('T%d (Lv%d)'):format(tier, t.level));
        elseif (choice(('T%d'):format(tier), d.tier == tier, 'ak_dt' .. tier)) then
            app.set_dungeon(slot, 'tier', tier);
        end
    end
    local t = dungeon.TIERS[d.tier];
    imgui.TextColored(GREY, ('%d pells per step; the HQ step also takes 1 %s.'):format(t.pells, t.rift));

    for i, c in ipairs(dungeon.COLORS) do
        if (i ~= 1 and i ~= 5) then imgui.SameLine(); end
        if (choice(('%s (%s)'):format(c[1], c[2]), d.color == c[1], 'ak_dc' .. c[1])) then
            app.set_dungeon(slot, 'color', c[1]);
        end
    end

    imgui.Text('Goal');
    imgui.SameLine();
    if (choice('NQ only', d.goal == 'NQ', 'ak_dgnq')) then app.set_dungeon(slot, 'goal', 'NQ'); end
    imgui.SameLine();
    if (choice('NQ then HQ', d.goal == 'HQ', 'ak_dghq')) then app.set_dungeon(slot, 'goal', 'HQ'); end

    imgui.Text('Already on the item');
    for _, have in ipairs({ 'none', 'NQ', 'HQ' }) do
        imgui.SameLine();
        if (choice(have, d.have == have, 'ak_dh' .. have)) then app.set_dungeon(slot, 'have', have); end
    end

    imgui.Separator();
    for _, letter in ipairs(dungeon.letters(d.tier, d.color)) do
        local preset = dungeon.preset(d.tier, d.color, letter, dungeon.result(d))
            or dungeon.preset(d.tier, d.color, letter, 'NQ');
        if (imgui.Selectable(('Set %s##ak_dl%s'):format(letter, letter), d.letter == letter)) then
            app.set_dungeon(slot, 'letter', letter);
        end
        imgui.Indent(24);
        wrapped(d.letter == letter and GREEN or GREY, lines_of(preset));
        if (preset.note) then wrapped(YELLOW, preset.note); end
        imgui.Unindent(24);
    end
end

local function material_rows(app)
    local rows = app.dungeon_rows();
    if (#rows == 0) then
        wrapped(GREY, 'The plan needs no pells. Pick a slot on the Planner tab, then Dungeon pells.');
        return rows;
    end
    for _, row in ipairs(rows) do
        icons.draw(imgui, row.id, 16);
        local colour = row.inventory >= row.need and GREEN or (row.buy == 0 and YELLOW or RED);
        imgui.TextColored(colour, esc(('%s  need %d: inventory %d, other bags %d, bank %s, to buy %d'):format(
            app.name(row.id), row.need, row.inventory, row.other,
            row.banked and tostring(row.banked) or '?', row.buy)));
    end
    return rows;
end

local function errand_box(app, errand)
    if (errand.type == 'buy' and errand.final) then
        wrapped(RED, ('Final check: spend %d badges? This cannot be undone.'):format(errand.cost));
    elseif (errand.type == 'buy') then
        imgui.TextColored(YELLOW, ('Buy these for %d badges?'):format(errand.cost));
    elseif (errand.type == 'store') then
        imgui.TextColored(YELLOW, 'Store these with the Provisioner, one trade each?');
    else
        imgui.TextColored(YELLOW, 'Take these from the bank?');
    end
    for _, line in ipairs(errand.lines) do imgui.BulletText(esc(('%d x %s'):format(line.count, line.name))); end
    -- Cancel comes first on the final check, so a double press lands on it.
    if (errand.final) then
        if (imgui.Button('Cancel##ak_ercancel')) then app.cancel(); end
        imgui.SameLine();
        if (imgui.Button(('Spend %d badges##ak_erspend'):format(errand.cost))) then app.confirm_errand(); end
    else
        if (imgui.Button('Confirm##ak_erok')) then app.confirm_errand(); end
        imgui.SameLine();
        if (imgui.Button('Cancel##ak_ercancel')) then app.cancel(); end
    end
end

-- The material chosen for an order made by hand.
local hand = { pell = true, name = 'Red', count = { 1 } };

local function label_of(item)
    if (item.pell) then
        for _, c in ipairs(dungeon.COLORS) do
            if (c[1] == item.name) then return ('%s (%s)'):format(c[1], c[2]); end
        end
    end
    for tier, t in pairs(dungeon.TIERS) do
        if (t.rift == item.name) then return ('%s (tier %d HQ)'):format(item.name, tier); end
    end
    return item.name;
end

local function by_hand(app)
    imgui.TextColored(BLUE, 'Get pells or HQ items without a plan');
    imgui.SetNextItemWidth(130);
    if (imgui.BeginCombo('##ak_htype', hand.pell and 'Mog Pell' or 'HQ item')) then
        if (imgui.Selectable('Mog Pell##ak_htpell', hand.pell)) then hand.pell, hand.name = true, 'Red'; end
        if (imgui.Selectable('HQ item##ak_htrift', not hand.pell)) then hand.pell, hand.name = false, 'Silver Mirror'; end
        imgui.EndCombo();
    end
    imgui.SameLine();
    imgui.SetNextItemWidth(200);
    if (imgui.BeginCombo('##ak_hitem', label_of(dungeon.by_name[hand.name]))) then
        for _, item in ipairs(dungeon.ITEMS) do
            if ((item.pell == true) == hand.pell
                    and imgui.Selectable(label_of(item) .. '##ak_hi' .. item.id, hand.name == item.name)) then
                hand.name = item.name;
            end
        end
        imgui.EndCombo();
    end
    imgui.SameLine();
    imgui.SetNextItemWidth(100);
    imgui.InputInt('How many##ak_hcount', hand.count);
    hand.count[1] = math.min(math.max(1, hand.count[1]), 999);
    local bank = app.bank();
    wrapped(GREY, ('%d badges each.  Banked: %s.'):format(dungeon.by_name[hand.name].price,
        bank and tostring(bank[hand.name] or 0) or '?'));
    if (imgui.SmallButton('Get from bank...##ak_hreturn')) then app.prepare_hand('return', hand.name, hand.count[1]); end
    imgui.SameLine();
    if (imgui.SmallButton('Buy with badges...##ak_hbuy')) then app.prepare_hand('buy', hand.name, hand.count[1]); end
end

local function errands(app)
    if (app.npc.active) then
        imgui.TextColored(BLUE, 'Busy with the NPC. Leave its menus alone.');
        imgui.SameLine();
        if (imgui.SmallButton('Stop##ak_npcstop')) then app.stop(); end
        return;
    end
    if (app.moving()) then
        imgui.TextColored(BLUE, 'Moving items...');
        imgui.SameLine();
        if (imgui.SmallButton('Stop##ak_dstop')) then app.stop(); end
        return;
    end
    if (app.errand()) then return errand_box(app, app.errand()); end

    if (imgui.SmallButton('Move from bags##ak_dfetch')) then app.fetch_materials(); end
    imgui.SameLine();
    if (imgui.SmallButton('Read bank##ak_bank')) then app.read_bank(); end
    imgui.SameLine();
    if (imgui.SmallButton('Return from bank...##ak_return')) then app.prepare_errand('return'); end
    imgui.SameLine();
    if (imgui.SmallButton('Buy with badges...##ak_buy')) then app.prepare_errand('buy'); end
    imgui.SameLine();
    if (imgui.SmallButton('Bank all pells and items...##ak_store')) then app.prepare_errand('store'); end

    imgui.Separator();
    by_hand(app);
    imgui.Separator();
    local limit = { app.badge_limit() };
    imgui.SetNextItemWidth(120);
    imgui.InputInt('Most badges one purchase may spend##ak_badgelimit', limit, 0);
    if (limit[1] ~= app.badge_limit()) then app.set_badge_limit(limit[1]); end
    wrapped(GREY, ('Badges: %s.  Bank: %s.'):format(app.badges() and tostring(app.badges()) or 'not seen yet',
        app.bank() and 'read' or 'not read yet'));
    if (app.npc.status) then wrapped(GREY, app.npc.status); end
end

-- What still has to be done at the chest, to do by hand.
local function sets_left(app)
    imgui.TextColored(BLUE, 'Sets still to apply at the chest');
    local any = false;
    for _, s in ipairs(planner.SLOTS) do
        local slot = s[1];
        local piece = app.plans()[planner.key(slot)];
        for _, quality in ipairs(dungeon.steps(piece)) do
            any = true;
            if (piece.id) then icons.draw(imgui, piece.id, 16); end
            imgui.Text(esc(('%s: %s - %s'):format(s[2], piece.id and app.name(piece.id) or 'no item yet',
                app.choice_text(slot, quality))));
            local d = piece.dungeon;
            imgui.Indent(24);
            wrapped(GREY, lines_of(dungeon.preset(d.tier, d.color, d.letter, quality)
                or dungeon.preset(d.tier, d.color, d.letter, 'NQ')));
            imgui.Unindent(24);
        end
    end
    if (not any) then wrapped(GREY, 'None.'); end
end

local function trades(app)
    imgui.TextColored(BLUE, 'Trades still to make');
    local any = false;
    for _, s in ipairs(planner.SLOTS) do
        local slot = s[1];
        local piece = app.plans()[planner.key(slot)];
        local quality = dungeon.steps(piece)[1];
        if (quality and piece.id) then
            any = true;
            icons.draw(imgui, piece.id, 16);
            imgui.Text(esc(('%s: %s - %s'):format(s[2], app.name(piece.id), app.choice_text(slot, quality))));
            local plan, why = app.dungeon_trade(slot);
            imgui.Indent(24);
            if (plan) then
                if (imgui.SmallButton(('Trade...##ak_dtrade%d'):format(slot))) then app.prepare_dungeon(slot); end
            else
                wrapped(GREY, why .. '.');
                local _, _, move = app.ready(slot);
                if (move and imgui.SmallButton(('Move item to inventory##ak_dbring%d'):format(slot))) then
                    app.bring(slot);
                end
            end
            imgui.Unindent(24);
        end
    end
    if (not any) then wrapped(GREY, 'None.'); end
end

local function offer_box(app, offer)
    imgui.TextColored(YELLOW, 'Trade these to the Dungeon Augment Chest?');
    for _, item in ipairs(offer.items) do
        icons.draw(imgui, item.id, 16);
        imgui.Text(esc(('%s x%d'):format(app.name(item.id), item.count)));
    end
    local d = app.plans()[planner.key(offer.slot)].dungeon;
    wrapped(GREEN, 'Then choose in the chest menu: ' .. app.choice_text(offer.slot, offer.quality));
    wrapped(GREEN, lines_of(dungeon.preset(d.tier, d.color, d.letter, offer.quality)));
    if (offer.quality == 'NQ' and offer.augmented) then
        wrapped(RED, 'This item is already augmented; augmenting replaces what is on it.');
    end
    if (imgui.Button('Confirm##ak_dok')) then app.confirm_dungeon(); end
    imgui.SameLine();
    if (imgui.Button('Cancel##ak_dcancel')) then app.cancel(); end
end

function dungeon_ui.tab(app)
    imgui.TextColored(BLUE, 'Pells and rift items for the plan');
    material_rows(app);
    errands(app);
    if (app.note) then wrapped(BLUE, app.note); end
    imgui.Separator();
    if (not dungeon_ui.CHEST_TRADE) then return sets_left(app); end

    local pending = app.pending();
    if (pending and pending.plan.slot) then
        wrapped(BLUE, 'Waiting: choose ' .. app.choice_text(pending.plan.slot, pending.plan.quality)
            .. ' in the chest menu.');
        if (imgui.SmallButton('Stop waiting##ak_dwait')) then app.stop(); end
        return;
    end
    if (app.offer()) then return offer_box(app, app.offer()); end
    trades(app);
end

return dungeon_ui;
