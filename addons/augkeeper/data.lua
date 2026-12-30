-- Augments and catalysts of Valhalla's Mog Garden treasure chests. Item IDs and amounts come from
-- Valaugme by Hando, modified by Surik (see LICENSE-Valaugme), and match the server wiki's list.
local data = {};

data.ZONE = 280;
data.CHEST_ID = 17924360;    -- tier 1; tiers 2 to 5 follow
data.CHEST_INDEX = 264;
data.TIER_LEVEL = { 1, 20, 41, 61, 81 };

data.list = {};
data.by_key = {};

local tier = 0;
-- add(augment, item, count, item, count, ...); main = true limits it to main hand weapons.
local function add(name, ...)
    local r = { tier = tier, name = name, key = tier .. ':' .. name, items = {} };
    local args = { ... };
    for i = 1, #args, 2 do r.items[#r.items + 1] = { id = args[i], qty = args[i + 1] }; end
    data.list[#data.list + 1] = r;
    data.by_key[r.key] = r;
    return r;
end

tier = 1;
add('HP +5', 4096, 1); add('MP +5', 4097, 1); add('STR +2', 4098, 1); add('DEX +2', 4099, 1);
add('VIT +2', 4100, 1); add('AGI +2', 4101, 1); add('INT +2', 4102, 1); add('MND +2', 4103, 1);
add('CHR +2', 930, 1); add('Accuracy +1', 4150, 1); add('Ranged Accuracy +1', 856, 1); add('Attack +5', 889, 1);
add('Ranged Attack +5', 4370, 1); add('Evasion +1', 847, 2); add('DEF +5', 596, 1);

tier = 2;
add('Attack +10', 4104, 1); add('Ranged Attack +10', 653, 1); add('Fast Cast +2', 4105, 1);
add('Double Attack +1', 4106, 1); add('Haste +2%', 4108, 1); add('Pet: Mag. Acc./Atk. +4', 4110, 1);
add('Pet: Double Attack/Crit +4%', 4111, 1); add('Enmity +2', 651, 1); add('Enmity -2', 832, 1);
add('Blood Pact Delay -1', 1551, 1); add('Cure Potency +1%', 1552, 1); add('Accuracy +2', 920, 1);
add('Ranged Accuracy +2', 707, 1); add('Mag. Acc./Atk. +2', 4109, 1); add('Snapshot +1', 1131, 1);
add('DEF +10', 881, 1);

tier = 3;
add('DMG +2', 1133, 1).main = true;
add('Ranged DMG +2', 530, 1);
add('HP +10', 4096, 2); add('MP +10', 4097, 2); add('STR +4', 4098, 2); add('DEX +4', 4099, 2);
add('VIT +4', 4100, 2); add('AGI +4', 4101, 2); add('INT +4', 4102, 2); add('MND +4', 4103, 2);
add('CHR +4', 930, 2); add('Mag. Acc./Atk. +6', 4109, 12, 1019, 12); add('Ninjutsu Damage +3', 934, 1);
add('Accuracy +4', 557, 3); add('Ranged Accuracy +4', 919, 3);

tier = 4;
add('Status Ailment Resist +10', 4155, 1); add('Magic Crit. Rate +3', 2736, 1);
add('Magic Crit. Damage +3%', 2572, 1); add('Delay +2', 5254, 1); add('Delay -2', 4124, 1);
add('Ranged Delay +2', 1223, 6); add('Ranged Delay -2', 4213, 1);
add('All Elemental Resist +10', 1450, 5, 1456, 5, 1453, 5); add('Crit. Rate +2%', 1454, 1);
add('Crit. Damage +2%', 1457, 1); add('Attack +15', 924, 12, 4104, 12); add('Ranged Attack +15', 955, 1, 1017, 1);
add('DEF +15', 1193, 1); add('Fast Cast +4', 3454, 1); add('Cure Potency +2%', 5410, 2);
add('Double Attack +4', 1450, 25, 1456, 25, 1453, 25); add('Conserve MP +2', 2716, 1);
add('Axe Skill +3', 1946, 1); add('Great Axe Skill +3', 1930, 1); add('Club Skill +3', 1934, 1);
add('Dagger Skill +3', 2714, 1); add('Hand-to-Hand Skill +3', 1932, 1); add('Katana Skill +3', 1954, 1);
add('Great Katana Skill +3', 1952, 1); add('Polearm Skill +3', 1956, 1); add('Scythe Skill +3', 1944, 1);
add('Staff Skill +3', 1936, 1); add('Sword Skill +3', 2656, 1); add('Great Sword Skill +3', 1938, 1);
add('Archery Skill +3', 1951, 1); add('Marksmanship Skill +3', 2659, 1); add('Throwing Skill +3', 2715, 1);
add('Guarding Skill +3', 1933, 1); add('Evasion Skill +3', 1941, 1); add('Shield Skill +3', 1943, 1);
add('Parrying Skill +3', 1953, 1); add('Divine Magic Skill +3', 1935, 1); add('Healing Magic Skill +3', 1947, 1);
add('Enhancing Magic Skill +3', 2717, 1); add('Enfeebling Magic Skill +3', 1939, 1);
add('Elemental Magic Skill +3', 1937, 1); add('Dark Magic Skill +3', 1945, 1);
add('Summoning Magic Skill +3', 1959, 1); add('Ninjutsu Skill +3', 1955, 1); add('Singing Skill +3', 1949, 1);
add('Blue Magic Skill +3', 2657, 1);

tier = 5;
add('HP +20', 4096, 5); add('MP +20', 4097, 5); add('STR +6', 4098, 5); add('DEX +6', 4099, 5);
add('VIT +6', 4100, 5); add('AGI +6', 4101, 5); add('INT +6', 4102, 5); add('MND +6', 4103, 5);
add('CHR +6', 930, 5); add('Attack +20', 1537, 1, 2169, 2, 2168, 2); add('Ranged Attack +20', 1543, 1, 860, 2, 3496, 12);
add('DEF +20', 4107, 1, 3493, 12);
for i, element in ipairs({ 'Fire', 'Ice', 'Wind', 'Earth', 'Lightning', 'Water', 'Light', 'Dark' }) do
    add(element .. ' Affinity +4 (perpetuation -4)', 1298 + i, 1);
end
add('Regain', 4486, 1); add('Triple Attack +4%', 1450, 50, 1456, 50, 1453, 50); add('Treasure Hunter +1', 2488, 99);
add('Quadruple Attack +2%', 1553, 1, 3443, 1, 2489, 1); add('Haste +10%', 3495, 99, 1927, 1, 2571, 1);
add('Weapon Skill Damage +3%', 3511, 12); add('All Stats +2', 1875, 30, 1538, 1, 1906, 1);
add('TP Bonus +50', 3455, 1, 867, 10); add('Rapid Shot +3%', 1950, 1);

return data;
