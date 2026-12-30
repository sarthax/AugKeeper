-- Reads the augments stored on a piece of equipment. The item's extra data starts with 2 or 3, then a
-- flag byte, then four 16 bit augments: 11 bits of id and 5 of value (DarkStar's item_armor.cpp).
local ids = require('augment_ids');

local gear = {};

-- { { stat, value, unit } or { stat = name }, ... }, empty for anything without augments.
function gear.read(extra)
    local out = {};
    local kind = extra and extra:byte(1) or 0;
    if (kind ~= 2 and kind ~= 3) then return out; end
    for i = 0, 3 do
        local low, high = extra:byte(3 + i * 2), extra:byte(4 + i * 2);
        local raw = (low or 0) + (high or 0) * 256;
        local id, more = raw % 2048, math.floor(raw / 2048);
        if (id ~= 0) then
            local a = ids[id];
            if (not a) then out[#out + 1] = { stat = ('augment %d (value %d)'):format(id, more) };
            elseif (not a[2]) then out[#out + 1] = { stat = a[1] };
            else
                out[#out + 1] = { stat = a[1], value = a[2] < 0 and a[2] - more or a[2] + more, unit = a[3] };
            end
        end
    end
    return out;
end

function gear.line(a)
    if (not a.value) then return a.stat; end
    return ('%s %+d%s'):format(a.stat, a.value, a.unit);
end

function gear.text(list)
    local parts = {};
    for _, a in ipairs(list) do parts[#parts + 1] = gear.line(a); end
    return table.concat(parts, ', ');
end

-- Sums the same stat over several lists.
function gear.totals(lists)
    local order, sum = {}, {};
    for _, list in ipairs(lists) do
        for _, a in ipairs(list) do
            local key = a.stat .. (a.unit or '') .. (a.value and '' or '#');
            if (not sum[key]) then
                sum[key] = { stat = a.stat, unit = a.unit, value = a.value and 0, n = 0 };
                order[#order + 1] = key;
            end
            sum[key].n = sum[key].n + 1;
            if (a.value) then sum[key].value = sum[key].value + a.value; end
        end
    end
    local out = {};
    for _, key in ipairs(order) do
        local t = sum[key];
        out[#out + 1] = (not t.value and t.n > 1) and ('%s x%d'):format(t.stat, t.n) or gear.line(t);
    end
    return out;
end

return gear;
