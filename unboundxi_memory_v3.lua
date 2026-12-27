local fromGame = require('unboundxi_packets').fromGame;
local readUnsigned = require('unboundxi_reading').readUnsigned;
local checkedSlots, nextItem, allSlots, bagSizes = 30, 20, 81, 0x1C;
local adapter = {};

local function forward(target, overrides)
    return setmetatable({}, {
        __index = function(_, name)
            local override = overrides[name];
            if override ~= nil then
                return function(_, ...) return override(target, ...); end;
            end
            return function(_, ...) return target[name](target, ...); end;
        end,
    });
end

local function field(value, name)
    local succeeded, result = pcall(function() return value[name]; end);
    if succeeded then return result; end
    return nil;
end

local function bytes(value)
    if type(value) == 'string' then return value; end
    if value == nil then return nil; end
    local characters = {};
    for index = 0, 27 do
        local byte = field(value, index);
        if type(byte) ~= 'number' or byte % 1 ~= 0 or byte < 0 or byte > 255 then return nil; end
        characters[#characters + 1] = string.char(byte);
    end
    return table.concat(characters);
end

local function item(value)
    if value == nil then return nil; end
    return {
        Id = field(value, 'Id'), Index = field(value, 'Index'), Count = field(value, 'Count'),
        Flags = field(value, 'Flags'), Price = field(value, 'Price'), Extra = bytes(field(value, 'Extra')),
    };
end

local function skill(value, craft)
    if value == nil then return nil; end
    local rawValue = field(value, 'Raw');
    if type(rawValue) ~= 'number' or rawValue % 1 ~= 0 or rawValue < 0 or rawValue > 65535 then return value; end
    if craft then
        return {
            GetSkill = function() return math.floor(rawValue / 32) % 256; end,
            GetRank = function() return rawValue % 32; end,
        };
    end
    return { GetSkill = function() return rawValue % 32768; end };
end

local function active(value)
    return value == true or type(value) == 'number' and value > 0;
end

local function present(party, state)
    local id = party:GetMemberServerId(0);
    if type(id) ~= 'number' or id <= 0 then return false; end
    return active(party:GetMemberActive(0)) or state.zoning == false and id == state.character;
end

local function player(target, party, state)
    return forward(target, {
        GetLoginStatus = function()
            if present(party, state) then return 2; end
            return 0;
        end,
        GetIsZoning = function(self)
            if state.zoning ~= nil then return state.zoning and 1 or 0; end
            return self:GetIsZoning();
        end,
        GetJobLevel = function(self, id)
            local levels = state.jobLevels;
            if levels ~= nil then return levels[id]; end
            if id == self:GetMainJob() then return self:GetMainJobLevel(); end
            if id == self:GetSubJob() then return self:GetSubJobLevel(); end
            return nil;
        end,
        GetHPMax = function(self) return self:GetHealthMax(); end,
        GetMPMax = function(self) return self:GetManaMax(); end,
        GetCraftSkill = function(self, id) return skill(self:GetCraftSkill(id), true); end,
        GetCombatSkill = function(self, id) return skill(self:GetCombatSkill(id), false); end,
        GetHomepointMasks = function() return nil; end,
        HasSpellData = function() return state.spells == true; end,
        HasAbilityData = function() return state.abilities == true; end,
    });
end

local function littleEndian(value)
    if type(value) ~= 'number' or value % 1 ~= 0 or value < 0 or value > 4294967295 then return nil; end
    return string.char(value % 256, math.floor(value / 256) % 256, math.floor(value / 65536) % 256,
        math.floor(value / 16777216));
end

local function readsLate(target)
    for slot = 0, checkedSlots - 1 do
        local found = item(target:GetItem(0, slot));
        if found == nil or found.Extra == nil or readUnsigned(found.Extra, nextItem + 2, 2) ~= slot + 1 then return false; end
    end
    return true;
end

local function realigned(target, id, slot)
    local before, found = item(target:GetItem(id, slot - 1)), item(target:GetItem(id, slot));
    if before == nil or found == nil or before.Extra == nil or found.Extra == nil then return nil; end
    if readUnsigned(before.Extra, nextItem + 2, 2) ~= slot then return nil; end
    local first, second = littleEndian(found.Flags), littleEndian(found.Price);
    if first == nil or second == nil then return nil; end
    return {
        Id = readUnsigned(before.Extra, nextItem, 2), Index = slot, Count = readUnsigned(before.Extra, nextItem + 4, 4),
        Flags = found.Id + found.Index * 65536, Price = found.Count,
        Extra = first .. second .. found.Extra:sub(1, nextItem),
    };
end

local function inventory(target, state)
    local late = readsLate(target);
    return forward(target, {
        GetContainerCountMax = function(self, id)
            local rawValue;
            if late then
                rawValue = state.bagSizes == nil and allSlots or state.bagSizes[id];
            else
                rawValue = self:GetContainerMax(id);
            end
            if type(rawValue) == 'number' and rawValue >= 1 then return rawValue - 1; end
            return nil;
        end,
        GetContainerItem = function(self, id, slot)
            if late then return realigned(self, id, slot); end
            return item(self:GetItem(id, slot));
        end,
        GetEquippedItem = function(self, slot)
            local gear = self:GetEquippedItem(slot);
            if gear == nil then return nil; end
            return { Index = field(gear, 'ItemIndex') };
        end,
    });
end

local function entity(target)
    return forward(target, {
        GetLocalPositionX = function(self, index) return self:GetLocalX(index); end,
        GetLocalPositionY = function(self, index) return self:GetLocalY(index); end,
        GetLocalPositionZ = function(self, index) return self:GetLocalZ(index); end,
    });
end

function adapter.memory(manager, state)
    return forward(manager, {
        GetPlayer = function(self) return player(self:GetPlayer(), self:GetParty(), state); end,
        GetParty = function(self)
            return forward(self:GetParty(), {
                GetMemberIsActive = function(party, index)
                    if index == 0 and present(party, state) then return 1; end
                    return party:GetMemberActive(index);
                end,
            });
        end,
        GetInventory = function(self) return inventory(self:GetInventory(), state); end,
        GetEntity = function(self) return entity(self:GetEntity()); end,
    });
end

local function named(entry)
    if entry == nil then return nil; end
    local names = field(entry, 'Name');
    if names == nil then return { Name = {} }; end
    return { Name = { [1] = field(names, 0), [3] = field(names, 2) } };
end

function adapter.resources(manager)
    if manager == nil then return nil; end
    return forward(manager, {
        GetItemById = function(self, id) return named(self:GetItemById(id)); end,
        GetSpellById = function(self, id) return named(self:GetSpellById(id)); end,
        GetString = function(self, name, id)
            if name == 'keyitems.names' then name = 'keyitems'; end
            return self:GetString(name, id);
        end,
    });
end

local function reset(state, character)
    state.character, state.jobLevels, state.spells, state.abilities = character, nil, nil, nil;
end

function adapter.observe(state, id, data)
    if type(data) ~= 'string' then return; end
    if id == fromGame.zoneEntered then
        local character = readUnsigned(data, 0x04, 4);
        if character ~= nil and character ~= 0 and state.character ~= character then reset(state, character); end
        state.zoning = false;
    elseif id == fromGame.zoneLeft then
        local reason = data:byte(5);
        if reason == 1 or reason ~= nil and reason >= 5 and reason <= 9 then reset(state, nil); end
        state.zoning = true;
    elseif id == fromGame.jobLevels and #data >= 0x60 then
        local levels = {};
        for job = 1, 22 do levels[job] = data:byte(0x48 + job + 1); end
        state.jobLevels = levels;
    elseif id == bagSizes and #data >= 22 then
        local sizes = {};
        for bag = 0, 16 do sizes[bag] = data:byte(5 + bag); end
        state.bagSizes = sizes;
    elseif id == fromGame.spellList then
        state.spells = true;
    elseif id == fromGame.abilityList then
        state.abilities = true;
    end
end

local function probe(object, name, ...)
    if object == nil then return nil; end
    local succeeded, value = pcall(function(target, ...) return target[name](target, ...); end, object, ...);
    if succeeded then return value; end
    return nil;
end

function adapter.status(manager, state)
    local player = probe(manager, 'GetPlayer');
    local party = probe(manager, 'GetParty');
    local zoning = 'unseen';
    if state.zoning ~= nil then zoning = state.zoning and 'zoning' or 'in zone'; end
    return ('party active %s | server id %s | zone %s | name %s | memory zoning %s | packets %s, character %s'):format(
        tostring(probe(party, 'GetMemberActive', 0)), tostring(probe(party, 'GetMemberServerId', 0)),
        tostring(probe(party, 'GetMemberZone', 0)), tostring(probe(party, 'GetMemberName', 0)),
        tostring(probe(player, 'GetIsZoning')), zoning, tostring(state.character));
end

local function toUnsignedWord(value)
    if type(value) == 'number' and value < 0 and value >= -2147483648 then return value + 4294967296; end
    return value;
end

function adapter.unsigned(read)
    return function(address) return toUnsignedWord(read(address)); end;
end

local function call(method, ...)
    if type(method) ~= 'function' then return nil; end
    local succeeded, value = pcall(method, ...);
    if succeeded then return value; end
    return nil;
end

function adapter.realm(memory, read, moduleName, pattern)
    local base = call(memory.get_base, moduleName);
    local size = call(memory.get_size, moduleName);
    local match = call(memory.find, moduleName, 0, pattern, 0, 0);
    local words = {};
    local address = type(match) == 'number' and match > 0 and match + 2 or nil;
    for index = 1, 3 do
        if address == nil then break; end
        words[index] = call(read, address);
        address = toUnsignedWord(words[index]);
        if type(address) ~= 'number' or address < 65536 then address = nil; end
    end
    return ('module base %s size %s | pattern %s | pointer %s -> %s -> value %s'):format(tostring(base), tostring(size),
        tostring(match), tostring(words[1]), tostring(words[2]), tostring(words[3]));
end

return adapter;
