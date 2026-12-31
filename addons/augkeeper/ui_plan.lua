-- The Planner and Shopping tabs. Draws only; actions go through the app table from augkeeper.lua.
local imgui = require('imgui');
local core = require('core');
local data = require('data');
local icons = require('icons');
local planner = require('planner');
local buyer = require('buyer');
local gear_augments = require('gear_augments');
local dungeon = require('dungeon');
local dungeon_ui = require('ui_dungeon');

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

local tabs = {};
local slot = 4;   -- the slot being edited
local plan_name = { '' };
local asking = nil;   -- the button waiting for a second press
local adding = nil;   -- the slot whose item picker was asked for

-- A button that does its thing on the second press.
local function twice(label, id, action)
    local armed = asking == id;
    if (imgui.SmallButton((armed and ('Really ' .. label:lower() .. '?') or label) .. '##' .. id)) then
        if (armed) then asking = nil; action(); else asking = id; end
    end
end

local function plan_bar(app)
    if (imgui.SmallButton('Add worn gear##ak_fill')) then app.fill_worn(); end
    imgui.SameLine();
    twice('Reset plan', 'ak_reset', app.reset_plan);
    imgui.SameLine();
    imgui.SetNextItemWidth(180);
    imgui.InputText('##ak_setname', plan_name, 32);
    imgui.SameLine();
    if (imgui.SmallButton('Save plan##ak_save')) then app.save_plan(plan_name[1]); end
    local saved = app.saved_plans();
    if (#saved == 0) then wrapped(GREY, 'No saved plans. Type a name and press Save plan.'); end
    for i, name in ipairs(saved) do
        if (imgui.SmallButton(('Load %s##ak_load%d'):format(name, i))) then
            plan_name[1] = name;
            app.load_plan(name);
        end
        imgui.SameLine();
        twice('Delete', 'ak_delete' .. i, function () app.delete_plan(name); end);
        if (i % 3 ~= 0 and i < #saved) then imgui.SameLine(); end
    end
end

local function slot_list(app)
    for _, s in ipairs(planner.SLOTS) do
        local info = app.slot_info(s[1]);
        local piece = info.piece;
        local text = '-';
        if (piece) then
            if (piece.id) then icons.draw(imgui, piece.id, 16); end
            local d = piece.dungeon;
            local what = d and ('T%d %s %s %s'):format(d.tier, d.color, d.letter, d.goal) or #piece.augments;
            text = ('%s  (%s)%s%s'):format(piece.id and app.name(piece.id) or 'no item yet', what,
                #info.augments > 0 and '  [aug]' or '', piece.done and '  done' or '');
        end
        if (imgui.Selectable(('%s: %s##ak_s%d'):format(s[2], text, s[1]), slot == s[1])) then slot = s[1]; end
    end
end

local function on_it(info)
    if (#info.augments > 0) then wrapped(GREEN, 'On it now: ' .. gear_augments.text(info.augments)); end
end

local function item_picker(app)
    imgui.Text('Pick a worn or stored item for this slot');
    local choices = app.choices(slot);
    for n, item in ipairs(choices) do
        icons.draw(imgui, item.id, 16);
        if (imgui.Selectable(('%s  Lv%d%s  (%s)##ak_p%d_%d'):format(app.name(item.id), item.level,
                item.augments ~= '' and '  [aug]' or '', item.where, item.id, n), false)) then
            app.plan_item(slot, item.id, item.augments);
        end
        if (item.augments ~= '') then
            imgui.Indent(24);
            wrapped(GREEN, item.augments);
            imgui.Unindent(24);
        end
    end
    if (#choices == 0) then wrapped(GREY, 'You own nothing for this slot, or your other copies are planned elsewhere.'); end
end

local function piece_buttons(app, piece)
    if (imgui.SmallButton('Clear slot##ak_clearslot')) then app.unplan(slot); return false; end
    imgui.SameLine();
    if (imgui.SmallButton((piece.done and 'Not done' or 'Mark done') .. '##ak_done')) then app.set_done(slot, not piece.done); end
    imgui.SameLine();
    if (not piece.id) then
        if (imgui.SmallButton((adding == slot and 'Hide items' or 'Add an item...') .. '##ak_additem')) then
            adding = adding ~= slot and slot or nil;
        end
        wrapped(GREY, 'No item yet. The plan still counts toward totals and materials.');
        return true;
    end
    if (imgui.SmallButton('Remove item, keep plan##ak_dropitem')) then app.drop_item(slot); return false; end
    local ready, why, move = app.ready(slot);
    if (ready) then
        -- dungeon pieces are augmented by hand at the chest
        if (piece.dungeon) then wrapped(GREEN, 'In your inventory and unequipped.');
        else
            imgui.SameLine();
            if (imgui.SmallButton('Set up trade##ak_use')) then app.use_piece(slot); end
            wrapped(GREEN, 'In your inventory and unequipped: ready to trade.');
        end
    else
        wrapped(YELLOW, why);
        if (move and imgui.SmallButton('Move to inventory##ak_bring')) then app.bring(slot); end
    end
    return true;
end

function tabs.planner(app, augment_list)
    plan_bar(app);
    imgui.BeginChild('ak_slots', { 300, 330 }, true);
    slot_list(app);
    imgui.EndChild();
    imgui.SameLine();
    imgui.BeginChild('ak_piece', { 0, 330 }, true);
    local piece = app.plans()[planner.key(slot)];
    if (piece) then
        if (piece_buttons(app, piece)) then
            if (not piece.id and adding == slot) then item_picker(app); imgui.Separator(); end
            on_it(app.slot_info(slot));
            if (imgui.SmallButton((piece.dungeon and '' or '* ') .. 'Mog Garden##ak_sysmog')) then
                app.set_system(slot, 'mog');
            end
            imgui.SameLine();
            if (imgui.SmallButton((piece.dungeon and '* ' or '') .. 'Dungeon pells##ak_sysdun')) then
                app.set_system(slot, 'dungeon');
            end
            piece = app.plans()[planner.key(slot)];
            if (piece.dungeon) then dungeon_ui.editor(app, slot, piece);
            else augment_list(app.piece_view(slot)); end
        end
    else
        imgui.Text('Plan without an item:');
        imgui.SameLine();
        if (imgui.SmallButton('Mog Garden##ak_blankmog')) then app.plan_blank(slot, 'mog'); end
        imgui.SameLine();
        if (imgui.SmallButton('Dungeon pells##ak_blankdun')) then app.plan_blank(slot, 'dungeon'); end
        imgui.Separator();
        item_picker(app);
    end
    imgui.EndChild();

    imgui.BeginChild('ak_totals', { 0, 0 }, true);
    imgui.TextColored(BLUE, 'Totals of the planned augments');
    local totals = planner.totals(app.plans());
    local sets, others = dungeon.totals(app.plans());
    if (#totals == 0 and #sets == 0 and #others == 0) then
        wrapped(GREY, 'Nothing planned yet. Pick a slot and its augments.');
    end
    for _, line in ipairs(totals) do imgui.BulletText(esc(line)); end
    if (#sets > 0 or #others > 0) then
        imgui.TextColored(BLUE, 'Totals of the planned dungeon sets');
        for _, line in ipairs(sets) do imgui.BulletText(esc(line)); end
        if (#others > 0) then wrapped(GREY, 'Effects that do not add up as numbers:'); end
        for _, line in ipairs(others) do imgui.BulletText(esc(line)); end
    end

    local lists = {};
    for _, s in ipairs(planner.SLOTS) do lists[#lists + 1] = app.slot_info(s[1]).augments; end
    local now = gear_augments.totals(lists);
    imgui.Separator();
    imgui.TextColored(BLUE, 'Augments on the planned items now');
    if (#now == 0) then wrapped(GREY, 'None.'); end
    for _, line in ipairs(now) do imgui.BulletText(esc(line)); end

    imgui.Separator();
    local owned = app.augmented_items();
    imgui.TextColored(BLUE, ('Augmented items you own: %d'):format(#owned));
    for _, item in ipairs(owned) do
        icons.draw(imgui, item.id, 16);
        wrapped(GREEN, ('%s (%s): %s'):format(app.name(item.id), item.worn and 'worn' or item.bag,
            gear_augments.text(item.augments)));
    end
    if (app.note) then wrapped(BLUE, app.note); end
    imgui.EndChild();
end

local function sale_line(app, row, stack, size)
    local known, s = app.sales(row.id, stack);
    local label = stack and ('Stack of %d'):format(size) or 'Single';
    if (not known) then imgui.TextColored(GREY, label .. ': not checked'); return; end
    if (not s) then imgui.TextColored(GREY, label .. ': no sales in 90 days'); return; end
    imgui.Text(('%s: last sold %d, middle of %d sale(s) %d%s'):format(label, s.latest, s.n, s.price,
        stack and (' (%d each)'):format(math.ceil(s.price / size)) or ''));
    imgui.SameLine();
    if (imgui.SmallButton(('Use %d##ak_price%d_%d'):format(s.price, row.id, stack and 1 or 0))) then
        app.set_price(row.id, s.price, stack);
    end
end

local function price_row(app, row)
    local price = app.price(row.id);
    local size = app.stack_size(row.id);
    icons.draw(imgui, row.id, 16);
    imgui.TextColored(row.short == 0 and GREEN or YELLOW, esc(('%s  need %d, have %d, short %d')
        :format(app.name(row.id), row.need, row.have, row.short)));
    imgui.Indent(24);
    local why = app.unsellable(row.id);
    if (why) then
        wrapped(RED, why);
    else
        sale_line(app, row, false, size);
        if (size > 1) then sale_line(app, row, true, size); end
        local value = { price.max };
        imgui.SetNextItemWidth(120);
        imgui.InputInt(('Highest gil per %s##ak_max%d'):format(price.stack and 'stack' or 'item', row.id), value, 0);
        if (value[1] ~= price.max) then app.set_price(row.id, value[1], price.stack); end
        if (size > 1) then
            imgui.SameLine();
            local box = { price.stack };
            if (imgui.Checkbox(('Stacks of %d##ak_st%d'):format(size, row.id), box)) then
                app.set_price(row.id, 0, box[1]);   -- a single's price is no price for a stack
            end
        end
        imgui.SameLine();
        if (imgui.SmallButton(('Buy one...##ak_one%d'):format(row.id))) then app.prepare_buy(row.id); end
    end
    imgui.Unindent(24);
end

local function order_box(app, order)
    imgui.TextColored(YELLOW, 'Buy these?');
    for _, line in ipairs(order.lines) do
        imgui.BulletText(esc(('%d x %s%s, up to %d gil each'):format(line.count, line.name,
            line.stack and ' (stack)' or '', line.max)));
    end
    imgui.TextColored(YELLOW, ('At the most %d gil; the run stops at your budget of %d.'):format(order.total, order.budget));
    wrapped(GREY, order.stepped and 'Each purchase bids in five steps, lowest first. You pay what you bid.'
        or 'Each purchase bids your highest price once. You pay that price even if it is listed for less.');
    if (imgui.Button('Confirm purchase##ak_buyok')) then app.confirm_buy(); end
    imgui.SameLine();
    if (imgui.Button('Cancel##ak_buycancel')) then app.cancel_buy(); end
end

function tabs.shopping(app)
    local b = app.buyer;
    local ok, why = b:at_ah();
    if (imgui.Button('Open auction house (@ah)##ak_openah')) then app.open_ah(); end
    imgui.SameLine();
    if (ok) then imgui.TextColored(GREEN, 'Auction house open.');
    else imgui.TextColored(YELLOW, esc(why .. '.')); end

    local budget = { app.budget() };
    imgui.SetNextItemWidth(120);
    imgui.InputInt('Budget: most gil one run may spend##ak_budget', budget, 0);
    if (budget[1] ~= app.budget()) then app.set_budget(budget[1]); end
    local stepped = { app.stepped() };
    if (imgui.Checkbox(('Try %d price steps up to the highest##ak_steps'):format(buyer.STEPS), stepped)) then
        app.set_stepped(stepped[1]);
    end

    local rows = app.shopping();
    local checking = app.checking();
    if (checking) then imgui.TextColored(BLUE, ('Checking prices: %d left...'):format(checking));
    elseif (#rows > 0 and imgui.Button('Check AH prices##ak_check')) then app.check_prices(); end
    local done = app.done_count();
    if (done > 0) then
        wrapped(YELLOW, ('%d planned piece(s) are marked done and are not counted.'):format(done));
        if (imgui.SmallButton('Shop for them again##ak_reopen')) then app.reopen(); end
    end

    imgui.BeginChild('ak_shop', { 0, 300 }, true);
    if (#rows == 0) then
        wrapped(GREY, done > 0 and 'Every planned piece is done, so nothing is needed.'
            or 'The plan needs no catalysts. Add items and augments on the Planner tab.');
    end
    for _, row in ipairs(rows) do price_row(app, row); end
    imgui.EndChild();

    imgui.BeginChild('ak_order', { 0, 0 }, true);
    if (b.active) then
        imgui.TextColored(BLUE, esc(b.status or 'Buying...'));
        imgui.Text(('Spent %d gil.'):format(b.spent));
        if (imgui.Button('Stop buying##ak_buystop')) then b:stop('you stopped it'); end
    else
        local order = app.order();
        if (order) then
            order_box(app, order);
        else
            if (imgui.Button('Buy everything short...##ak_buyall')) then app.prepare_buy(); end
            if (app.note) then wrapped(BLUE, app.note); end
        end
        if (b.report) then
            imgui.Separator();
            imgui.Text(('Last run: spent %d gil, %d line(s) not fully bought.'):format(b.report.spent, b.report.missing));
            for _, line in ipairs(b.report.lines) do wrapped(line.short and RED or GREEN, line.text); end
        end
        if (b.report or b.late) then
            if (imgui.SmallButton('Clear##ak_buyclear')) then b:clear(); end
        end
    end
    imgui.EndChild();
end

return tabs;
