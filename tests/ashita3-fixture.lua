local pilot = dofile('tests/pilot-fixture.lua');
local fixture = {};

local function only(target, names)
    local result = {};
    for name, method in pairs(names) do
        result[name] = function(_, ...) return method(target, ...); end;
    end
    return result;
end

local function same(target, list)
    local names = {};
    for _, name in ipairs(list) do names[name] = function(self, ...) return target[name](self, ...); end; end
    return only(target, names);
end

local function zeroIndexed(text)
    if text == nil then return nil; end
    local values = {};
    for index = 1, 28 do values[index - 1] = text:byte(index) or 0; end
    return values;
end

function fixture.memory(options)
    local modern = pilot.memory(options);
    local party = modern.GetParty();
    local player = modern.GetPlayer();
    local inventory = modern.GetInventory();
    local legacyParty = same(party, { 'GetMemberName', 'GetMemberServerId', 'GetMemberTargetIndex', 'GetMemberZone' });
    legacyParty.GetMemberActive = function() return party.GetMemberIsActive(party, 0); end;
    local legacyPlayer = same(player, { 'GetIsZoning', 'GetDataLoadedFlags', 'GetMainJob', 'GetMainJobLevel', 'GetSubJob',
        'GetSubJobLevel', 'GetHomepoint', 'GetExpCurrent', 'GetExpNeeded', 'GetUnityPoints', 'GetMeritPoints', 'GetNation',
        'GetRank', 'HasWeaponSkill', 'HasSpell', 'HasKeyItem' });
    legacyPlayer.GetCraftSkill = function(_, id)
        local skill = player.GetCraftSkill(player, id);
        return { Raw = skill.GetSkill() * 32 + skill.GetRank() };
    end;
    legacyPlayer.GetCombatSkill = function(_, id)
        return { Raw = player.GetCombatSkill(player, id).GetSkill() };
    end;
    legacyPlayer.GetHomepointMasks = function() return 12345678; end;
    local legacyInventory = {
        GetContainerMax = function(_, container)
            local maximum = inventory.GetContainerCountMax(inventory, container);
            return maximum > 0 and maximum + 1 or 0;
        end,
        GetItem = function(_, container, slot)
            local item = inventory.GetContainerItem(inventory, container, slot);
            return { Id = item.Id, Count = item.Count, Index = item.Index, Flags = item.Flags, Price = item.Price,
                Extra = zeroIndexed(item.Extra) };
        end,
        GetEquippedItem = function(_, slot)
            return { Slot = slot, ItemIndex = inventory.GetEquippedItem(inventory, slot).Index };
        end,
    };
    local entity = modern.GetEntity();
    local legacyEntity = {
        GetServerId = function(_, index) return entity.GetServerId(entity, index); end,
        GetLocalX = function(_, index) return entity.GetLocalPositionX(entity, index); end,
        GetLocalY = function(_, index) return entity.GetLocalPositionY(entity, index); end,
        GetLocalZ = function(_, index) return entity.GetLocalPositionZ(entity, index); end,
    };
    return {
        GetPlayer = function() return legacyPlayer; end,
        GetParty = function() return legacyParty; end,
        GetInventory = function() return legacyInventory; end,
        GetEntity = function() return legacyEntity; end,
    };
end

local function word(value)
    return string.char(value % 256, math.floor(value / 256) % 256);
end

local function long(value)
    return word(value % 65536) .. word(math.floor(value / 65536));
end

local function at(text, offset, size)
    local value = 0;
    for index = offset + size, offset + 1, -1 do value = value * 256 + text:byte(index); end
    return value;
end

function fixture.late(bags)
    local memory = fixture.memory();
    local images = {};
    for container = 0, 16 do
        local slots = { string.rep('\0', 44) };
        for slot = 0, 80 do
            local held = bags[container] and bags[container][slot] or {};
            slots[#slots + 1] = word(held.Id or 0) .. word(slot) .. long(held.Count or 0) .. long(held.Flags or 0)
                .. long(held.Price or 0) .. (held.Extra or string.rep('\0', 28));
        end
        images[container] = table.concat(slots) .. string.rep('\0', 8);
    end
    local inventory = {
        GetContainerMax = function() return 0; end,
        GetItem = function(_, container, slot)
            local start = 44 * (slot + 1) + 8;
            local image = images[container];
            return { Id = at(image, start, 2), Index = at(image, start + 2, 2), Count = at(image, start + 4, 4),
                Flags = at(image, start + 8, 4), Price = at(image, start + 12, 4),
                Extra = zeroIndexed(image:sub(start + 17, start + 44)) };
        end,
        GetEquippedItem = function(_, slot) return { Slot = slot, ItemIndex = slot == 0 and 1 or 0 }; end,
    };
    memory.GetInventory = function() return inventory; end;
    return memory;
end

function fixture.resources()
    local modern = pilot.resources();
    local function named(entry)
        if entry == nil then return nil; end
        if entry.Name == nil then return { Id = entry.Id }; end
        return { Name = { [0] = entry.Name[1] } };
    end
    return {
        GetSpellById = function(_, id) return named(modern.GetSpellById(modern, id)); end,
        GetItemById = function(_, id) return named(modern.GetItemById(modern, id)); end,
        GetString = function(_, name, id)
            if name == 'keyitems' then return modern.GetString(modern, 'keyitems.names', id); end
        end,
    };
end

return fixture;
