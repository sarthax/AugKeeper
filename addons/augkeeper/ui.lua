-- The window. Draws only; actions go through the app table from augkeeper.lua.
local imgui = require('imgui');
local core = require('core');
local data = require('data');
local icons = require('icons');
local tabs = require('ui_plan');
local dungeon_ui = require('ui_dungeon');

local ui = { is_open = { false }, tier = 1, search = { '' }, other_bags = { false }, ready_only = { false } };

local GREEN  = { 0.45, 0.85, 0.45, 1.0 };
local YELLOW = { 0.95, 0.80, 0.30, 1.0 };
local BLUE   = { 0.45, 0.70, 1.00, 1.0 };
local RED    = { 0.95, 0.45, 0.45, 1.0 };
local GREY   = { 0.60, 0.60, 0.60, 1.0 };

-- imgui's text calls read %% as a format code, and augment names contain it.
local function esc(s) return (s:gsub('%%', '%%%%')); end

local function wrapped(colour, text)
    imgui.PushTextWrapPos(0);
    imgui.TextColored(colour, esc(text));
    imgui.PopTextWrapPos();
end

local function is_gear(app, ref)
    local g = app.gear;
    return g ~= nil and g.container == ref.container and g.index == ref.index and g.id == ref.id;
end

-- Left side: the equipment you could augment.
local function gear_list(app)
    imgui.Text('1. Item to augment');
    imgui.SetNextItemWidth(-1);
    imgui.InputText('##ak_search', ui.search, 48);
    imgui.Checkbox('Show other bags##ak_other', ui.other_bags);
    local bags, access, shown = app.bags(), app.access(), 0;
    local search = ui.search[1]:lower();
    for _, c in ipairs(core.BAG_ORDER) do
        if (c == 0 or (ui.other_bags[1] and access[c])) then
            for _, item in ipairs(bags[c] or {}) do
                local equipment = app.equipment(item.id);
                local name = equipment and app.name(item.id);
                if (equipment and item.flags == 0 and not item.equipped and name:lower():find(search, 1, true)) then
                    local ref = { container = c, index = item.index, id = item.id };
                    shown = shown + 1;
                    icons.draw(imgui, item.id, 16);
                    local label = ('%s  Lv%d%s%s##ak_g%d_%d'):format(name, equipment.level,
                        item.augmented and '  [aug]' or '', c ~= 0 and ('  (' .. core.BAG_NAMES[c] .. ')') or '',
                        c, item.index);
                    if (imgui.Selectable(label, is_gear(app, ref))) then
                        if (is_gear(app, ref)) then app.pick(nil); else app.pick(ref); end
                    end
                end
            end
        end
    end
    if (shown == 0) then wrapped(GREY, 'No unequipped equipment found.'); end
end

-- One catalyst with what you have of it.
local function catalyst(app, need)
    local here, _, total = core.have(app.bags(), need.id);
    local colour = here >= need.qty and GREEN or (total >= need.qty and YELLOW or RED);
    imgui.Indent(24);
    icons.draw(imgui, need.id, 16);
    imgui.TextColored(colour, ('%s %d/%d%s'):format(app.name(need.id), math.min(here, need.qty), need.qty,
        (here < need.qty and total > here) and ('  (+%d in other bags)'):format(total - here) or ''));
    imgui.Unindent(24);
end

local function have_all(app, augment)
    for _, need in ipairs(augment.items) do
        local _, _, total = core.have(app.bags(), need.id);
        if (total < need.qty) then return false; end
    end
    return true;
end

-- Right side: the augments of one tier.
local function augment_list(app)
    imgui.Text(('2. Augments (%d of %d)'):format(#app.selected, core.MAX_AUGMENTS));
    for tier = 1, 5 do
        if (tier > 1) then imgui.SameLine(); end
        local label = ('%sTier %d##ak_t%d'):format(ui.tier == tier and '* ' or '', tier, tier);
        if (imgui.SmallButton(label)) then ui.tier = tier; end
    end
    imgui.Checkbox('Only what I have catalysts for##ak_ready', ui.ready_only);
    local equipment = app.gear and app.equipment(app.gear.id);
    local why = equipment and equipment.level < data.TIER_LEVEL[ui.tier];
    imgui.TextColored(why and RED or GREY, ('Tier %d needs an item of Lv%d or higher.'):format(ui.tier, data.TIER_LEVEL[ui.tier]));
    imgui.Separator();
    for i, augment in ipairs(data.list) do
        if (augment.tier == ui.tier and (not ui.ready_only[1] or app.is_selected(augment) or have_all(app, augment))) then
            local chosen = app.is_selected(augment) ~= nil;
            local blocked = not chosen and (not equipment and 'pick an item first'
                or core.unfit(equipment, augment) or core.clash(app.selected, augment));
            if (blocked) then
                imgui.TextColored(GREY, esc(augment.name));
                if (equipment) then imgui.SameLine(); imgui.TextColored(GREY, esc('- ' .. blocked)); end
            else
                local box = { chosen };
                if (imgui.Checkbox(('%s##ak_a%d'):format(augment.name, i), box)) then app.toggle(augment); end
            end
            for _, need in ipairs(augment.items) do catalyst(app, need); end
        end
    end
end

-- Bottom: what will be traded, and the buttons.
local function trade_panel(app)
    imgui.Text('3. Trade');
    if (app.gear) then
        icons.draw(imgui, app.gear.id, 16);
        imgui.Text(app.name(app.gear.id));
    else
        imgui.TextColored(GREY, 'No item picked.');
    end
    for _, augment in ipairs(app.selected) do
        imgui.BulletText(esc(('%s (Tier %d)'):format(augment.name, augment.tier)));
    end
    if (app.gear and #app.selected > 0) then
        if (imgui.SmallButton('Add to plan##ak_toplan')) then app.add_to_plan(); end
    end
    local chest, far = app.chest();
    if (chest) then imgui.TextColored(GREEN, ('Tier %d chest %.1f yalms away.'):format(chest.tier, chest.distance));
    else imgui.TextColored(YELLOW, 'Chest: ' .. far .. '.'); end

    if (app.moving()) then
        imgui.TextColored(BLUE, 'Moving items...');
        imgui.SameLine();
        if (imgui.SmallButton('Stop##ak_stop')) then app.stop(); end
        return;
    end
    if (app.pending()) then imgui.TextColored(BLUE, 'Waiting for the chest...'); return; end

    if (app.gear or #app.selected > 0) then
        if (imgui.Button('Bring items to inventory##ak_fetch')) then app.fetch(); end
        imgui.SameLine();
        if (imgui.Button('Clear augments##ak_clear')) then app.clear(); end
    end

    local shown = app.confirming();
    if (shown) then
        imgui.Separator();
        imgui.TextColored(YELLOW, ('Trade these to the Tier %d chest?'):format(shown.chest));
        if (shown.strip) then wrapped(RED, 'This REMOVES all augments from the item.'); end
        for _, item in ipairs(shown.items) do
            icons.draw(imgui, item.id, 16);
            imgui.Text(('%s x%d'):format(app.name(item.id), item.count));
        end
        if (shown.augmented and not shown.strip) then
            wrapped(RED, 'This item is already augmented. Its current augments will be REPLACED.');
        end
        if (imgui.Button('Confirm##ak_confirm')) then app.confirm(); end
        imgui.SameLine();
        if (imgui.Button('Cancel##ak_cancel')) then app.cancel(); end
        return;
    end

    local plan, why = app.can_trade();
    if (plan) then
        imgui.TextColored(GREY, ('%d of %d catalyst slots used.'):format(#plan.items - 1, core.TRADE_SLOTS - 1));
        if (plan.augmented) then wrapped(RED, 'This item is already augmented; augmenting replaces what is on it.'); end
        if (imgui.Button('Augment...##ak_prepare')) then app.prepare(); end
    else
        wrapped(GREY, why .. '.');
    end

    -- Offered for any augmented item, whatever is selected.
    local piece = app.gear and core.find_gear(app.bags(), app.gear.container, app.gear.index, app.gear.id);
    if (piece and piece.augmented) then
        imgui.Separator();
        local strip, reason = app.can_trade(true);
        if (strip) then
            if (imgui.Button('Remove augments (1 gil)...##ak_strip')) then app.prepare(true); end
        else
            wrapped(GREY, 'Remove augments: ' .. reason .. '.');
        end
    end
end

local function augment_tab(app)
    imgui.BeginChild('ak_gear', { 300, 300 }, true);
    gear_list(app);
    imgui.EndChild();
    imgui.SameLine();
    imgui.BeginChild('ak_augments', { 0, 300 }, true);
    augment_list(app);
    imgui.EndChild();
    imgui.BeginChild('ak_trade', { 0, 0 }, true);
    trade_panel(app);
    imgui.EndChild();
end

function ui.render(app)
    if (not ui.is_open[1]) then return; end
    imgui.SetNextWindowSize({ 720, 640 }, ImGuiCond_FirstUseEver);
    if (imgui.Begin('AugKeeper##ak', ui.is_open)) then
        if (app.log[1]) then wrapped(GREY, app.log[1]); end
        if (imgui.BeginTabBar('ak_tabs')) then
            if (imgui.BeginTabItem('Augment')) then
                augment_tab(app);
                imgui.EndTabItem();
            end
            if (imgui.BeginTabItem('Planner')) then
                tabs.planner(app, augment_list);
                imgui.EndTabItem();
            end
            if (imgui.BeginTabItem('Dungeon')) then
                dungeon_ui.tab(app);
                imgui.EndTabItem();
            end
            if (imgui.BeginTabItem('Shopping')) then
                tabs.shopping(app);
                imgui.EndTabItem();
            end
            imgui.EndTabBar();
        end
    end
    imgui.End();
end

return ui;
