local library = assert(arg[1], 'Pass the Ashita v3 addons/libs directory.');
package.path = './?.lua;' .. library .. '/?.lua;' .. package.path;
package.loaded.ffi = nil;
package.preload.ffi = function() error('Ashita v3 does not provide ffi.'); end;
assert(not pcall(require, 'ffi'));
assert(type(bit) == 'table' and type(bit.tobit) == 'function', 'Ashita v3 provides the bit library.');

local jsonLibrary = require('json.json');
local json = {
    encode = function(value) return jsonLibrary:encode(value); end,
    decode = function(text) return jsonLibrary:decode(text); end,
};
local capture = require('unboundxi_capture');
local endpoint = require('unboundxi_endpoint');
local flow = require('unboundxi_flow');
local legacy = require('unboundxi_memory_v3');
local transports = require('unboundxi_transport_v3');
local pilot = dofile('tests/pilot-fixture.lua');
local fixture = dofile('tests/ashita3-fixture.lua');
local slips = require('unboundxi_slips');

local reference = 1796428800;

local function same(left, right, path)
    path = path or 'snapshot';
    if type(left) ~= type(right) then error(path .. ': ' .. tostring(left) .. ' ~= ' .. tostring(right)); end
    if type(left) ~= 'table' then
        if left ~= right then error(path .. ': ' .. tostring(left) .. ' ~= ' .. tostring(right)); end
        return;
    end
    for key, value in pairs(left) do same(value, right[key], path .. '.' .. tostring(key)); end
    for key, value in pairs(right) do
        if left[key] == nil then error(path .. '.' .. tostring(key) .. ' missing: ' .. tostring(value)); end
    end
end

local function u32(value)
    return string.char(value % 256, math.floor(value / 256) % 256, math.floor(value / 65536) % 256, math.floor(value / 16777216));
end

local function jobInfo(levels)
    local data = string.rep('\0', 0x48);
    for job = 0, 23 do data = data .. string.char(levels[job] or 0); end
    return data .. string.rep('\0', 0x80 - #data);
end

local function loaded(levels)
    local state = {};
    legacy.observe(state, 0x00A, u32(0) .. u32(1234567));
    legacy.observe(state, 0x01B, jobInfo(levels or { [1] = 75, [2] = 37 }));
    legacy.observe(state, 0x0AA, string.rep('\0', 8));
    legacy.observe(state, 0x0AC, string.rep('\0', 8));
    return state;
end

local function modern(options)
    return assert(capture.readCharacter(pilot.memory(options), 'unboundxi-test', '0.1.0', reference, pilot.resources(), nil, slips));
end

local function older(options, state)
    return capture.readCharacter(legacy.memory(fixture.memory(options), state or loaded()), 'unboundxi-test', '0.1.0', reference,
        legacy.resources(fixture.resources()), nil, slips);
end

same(modern(), assert(older()));
same(modern({ storageSlip = true }), assert(older({ storageSlip = true })));
same(modern({ inventoryCapacity = 70 }), assert(older({ inventoryCapacity = 70 })));
same(modern({ spellsReady = false }).fields.spells, assert(older(nil, (function()
    local state = loaded();
    state.spells = nil;
    return state;
end)())).fields.spells);
assert(older({ storageSlip = true }).fields.inventory.slip_item_names['16084'] == "Ares' Mask");

local marked = '';
for index = 1, 28 do marked = marked .. string.char(index); end
local held = {
    [0] = {
        [0] = { Id = 65535, Count = 123456 },
        [1] = { Id = 16645, Count = 1, Flags = 0x05000000, Price = 0, Extra = marked },
        [2] = { Id = 4112, Count = 12, Flags = 0, Price = 70000 },
        [30] = { Id = 4116, Count = 3 },
        [31] = { Id = 4117, Count = 1 },
    },
    [1] = { [50] = { Id = 17000, Count = 1, Flags = 0x19000000 } },
    [5] = { [80] = { Id = 4118, Count = 99 } },
};

local function late(state)
    return assert(capture.readCharacter(legacy.memory(fixture.late(held), state), 'unboundxi-test', '0.1.0', reference,
        legacy.resources(fixture.resources()), nil, slips)).fields;
end

local function record(fields, container, slot)
    for _, entry in ipairs(fields.inventory.value) do
        if entry.container == container and entry.slot == slot then return entry; end
    end
end

local function capacity(fields, container)
    for _, entry in ipairs(fields.inventory.containers) do
        if entry.id == container then return entry.capacity, entry.status; end
    end
end

local sized = loaded();
legacy.observe(sized, 0x01C, string.rep('\0', 4) .. string.char(31, 51) .. string.rep('\0', 3) .. string.char(81)
    .. string.rep('\0', 12));
local fields = late(sized);
assert(fields.gil.status == 'observed' and fields.gil.value == 123456);
assert(#fields.inventory.value == 5);
local first = record(fields, 0, 1);
assert(first.id == 16645 and first.quantity == 1 and first.index == 1 and first.flags == 0x05000000 and first.price == 0);
assert(first.extra_hex == require('unboundxi_reading').toHex(marked));
local second = record(fields, 0, 2);
assert(second.id == 4112 and second.quantity == 12 and second.price == 70000);
assert(record(fields, 0, 30).id == 4116 and record(fields, 0, 31) == nil);
assert(record(fields, 1, 50).flags == 0x19000000 and record(fields, 5, 80).quantity == 99);
assert(capacity(fields, 0) == 30 and capacity(fields, 1) == 50 and capacity(fields, 5) == 80);
assert(select(2, capacity(fields, 2)) == 'unloaded');
assert(fields.equipment.value[1].container == 0 and fields.equipment.value[1].slot == 1);
assert(fields.equipment.value[1].item_id == 16645);

fields = late(loaded());
assert(fields.gil.value == 123456 and #fields.inventory.value == 6);
assert(record(fields, 0, 31).id == 4117 and record(fields, 5, 80).id == 4118);
for container = 0, 16 do assert(capacity(fields, container) == 80); end
assert(fields.equipment.value[1].item_id == 16645);
do
    local resources = fixture.resources();
    resources.GetSpellById = function() return nil; end;
    local unnamed = assert(capture.readCharacter(legacy.memory(fixture.memory({}), loaded({ [1] = 75 })),
        'unboundxi-test', '0.1.0', reference, legacy.resources(resources), nil, slips)).fields.spells;
    assert(unnamed.status == 'partial' and #unnamed.value == 1 and unnamed.value[1].id == 4 and unnamed.value[1].name == nil);
end
dofile('tests/names.lua')(function(unreadable, names)
    local resources = fixture.resources();
    local entry = { Name = unreadable or { [0] = names.default, [1] = names.japanese, [2] = names.english } };
    resources.GetItemById = function() return entry; end;
    resources.GetSpellById = function(_, id) if id == 4 then return entry; end end;
    local observed = { character = 1234567, automaton = { parts = { 8193, 8194, 8224, 8225, 8449 }, equipped = {} } };
    return assert(capture.readCharacter(
        legacy.memory(fixture.memory({ mainJob = 18, puppetmasterLevel = 75, storageSlip = true }), loaded({ [1] = 75, [18] = 75 })),
        'unboundxi-test', '0.1.0', reference, legacy.resources(resources), observed, slips)).fields;
end);
assert(older().fields.crafts.value[1].level == 45 and older().fields.crafts.value[1].rank == 4);
assert(older().fields.combat_skills.value[5].level == 178);
assert(older().fields.equipment.value[1].item_id == 16645);
assert(older().fields.unlocks.status == 'unavailable');
assert(older({ zoning = 1 }) ~= nil);
assert(older({ zoning = 1 }, {}) == nil);
assert(older(nil, {}) ~= nil);
local leaving = loaded();
legacy.observe(leaving, 0x00B, string.rep('\0', 4) .. string.char(2));
assert(leaving.zoning == true and leaving.character == 1234567);
assert(older(nil, leaving) == nil);
legacy.observe(leaving, 0x00A, u32(0) .. u32(1234567));
assert(leaving.zoning == false and older({ zoning = 1 }, leaving) ~= nil);
assert(older({ changeInventory = true }) ~= nil);

local partial = {};
legacy.observe(partial, 0x00A, u32(0) .. u32(1234567));
local early = assert(older(nil, partial));
assert(early.fields.jobs.status == 'partial' and #early.fields.jobs.value == 2);
assert(early.fields.jobs.value[1].level == 75 and early.fields.jobs.value[2].level == 37);
assert(early.fields.spells.status == 'unloaded' and early.fields.weapon_skills.status == 'unloaded');

local synced = loaded({ [1] = 75, [2] = 37, [22] = 12 });
local levels = assert(older(nil, synced)).fields.jobs;
assert(levels.status == 'observed' and #levels.value == 22 and levels.value[22].level == 12);
legacy.observe(synced, 0x00A, u32(0) .. u32(1234567));
assert(synced.jobLevels ~= nil and synced.spells);
legacy.observe(synced, 0x00A, u32(0) .. u32(777777));
assert(synced.jobLevels == nil and synced.spells == nil and synced.character == 777777);
legacy.observe(synced, 0x01B, jobInfo({ [1] = 1 }));
legacy.observe(synced, 0x00B, string.rep('\0', 4) .. string.char(1));
assert(synced.jobLevels == nil and synced.character == nil);

local inactive = fixture.memory();
inactive.GetParty().GetMemberActive = function() return 0; end;
assert(capture.readCharacter(legacy.memory(inactive, {}), nil, '0.1.0', reference, nil) == nil);
assert(capture.readCharacter(legacy.memory(inactive, loaded()), nil, '0.1.0', reference, nil) ~= nil);
local stranger = loaded();
legacy.observe(stranger, 0x00A, u32(0) .. u32(777777));
assert(capture.readCharacter(legacy.memory(inactive, stranger), nil, '0.1.0', reference, nil) == nil);
local status = legacy.status(fixture.memory({ zoning = 1 }), loaded());
assert(status:find('party active 1', 1, true) and status:find('server id 1234567', 1, true), status);
assert(status:find('memory zoning 1', 1, true) and status:find('packets in zone, character 1234567', 1, true), status);
assert(legacy.status({}, {}):find('packets unseen', 1, true));

local address = '203.0.113.17';
local words = { [65538] = 70000, [70000] = 80000, [80000] = 203 + 113 * 65536 + 17 * 16777216 };
local scanner = {
    get_base = function() return 65536; end,
    get_size = function() return 4096; end,
    find = function() return 65536; end,
};
local zone = endpoint.current(scanner, function(pointer) return words[pointer]; end);
assert(zone() == address);
words[70000] = nil;
assert(zone() == nil);
assert(endpoint.current(scanner, function() error('Invalid memory.'); end)() == nil);
words[70000] = 80000;
local signed = { [65538] = 70000, [70000] = 80000, [80000] = 198 + 51 * 256 + 100 * 65536 + 186 * 16777216 - 4294967296 };
local signedZone = endpoint.current(scanner, legacy.unsigned(function(pointer) return signed[pointer]; end));
assert(endpoint.current(scanner, function(pointer) return signed[pointer]; end)() == nil);
assert(signedZone() == '198.51.100.186');
signed[65538] = 3000000000 - 4294967296;
signed[3000000000] = 80000;
assert(signedZone() == '198.51.100.186');
local trace = legacy.realm(scanner, function(pointer) return signed[pointer]; end, endpoint.moduleName,
    endpoint.zoneAddressPattern);
assert(trace == 'module base 65536 size 4096 | pattern 65536 | pointer -1294967296 -> 80000 -> value -1167838266', trace);
assert(legacy.realm({}, function() end, 'x', 'y') == 'module base nil size nil | pattern nil | pointer nil -> nil -> value nil');

local verified = assert(capture.readCharacter(legacy.memory(fixture.memory(), loaded()), nil, '0.1.0', reference,
    legacy.resources(fixture.resources()), nil, slips, zone));
assert(verified.endpoint.ip == address);

local now, payload, requests, links = 0, nil, {}, {};
local site = 'http://127.0.0.1:3000';
local nonce = 'fixture-challenge-ee000';
local fake = {
    now = function() return now; end,
    cancel = function() end,
    openBrowser = function(url) links[#links + 1] = url; return true; end,
    start = function(url, body, token, statusOnly)
        local entry = { url = url, raw = body, body = json.decode(body), token = token, statusOnly = statusOnly };
        requests[#requests + 1] = entry;
        return entry;
    end,
    poll = function()
        local response = assert(payload);
        payload = nil;
        if type(response) == 'number' then return 'complete', '', response; end
        return 'complete', json.encode(response), 200;
    end,
    sha256 = transports.sha256,
};
for _, seconds in ipairs({ 3601, 14 }) do
    local said = {};
    local refused = flow.new({ transport = fake, json = json, origin = site, requireVerifiedSource = true,
        notify = function(message) said[#said + 1] = message; end });
    now = 0;
    assert(refused:begin(verified));
    payload = { client_key = string.rep('a', 43), browser_url = site .. '/auth/addon?request=' .. string.rep('b', 43),
        expires_in = 90, interval = 2 };
    refused:update();
    now = 2;
    refused:update();
    payload = 204;
    refused:update();
    payload = { device_code = 'fixture-device-code-nn', challenge = nonce, expires_in = seconds,
        browser_url = site .. '/import?request=' .. string.rep('c', 43), source_id = 'edenxi' };
    refused:update();
    assert(not refused:isActive() and said[#said]:find('bad answer', 1, true));
end
now, requests, links = 0, {}, {};
local attempt = flow.new({ transport = fake, json = json, origin = site, requireVerifiedSource = true, notify = function() end });
assert(attempt:begin(verified));
payload = { client_key = string.rep('a', 43), browser_url = site .. '/auth/addon?request=' .. string.rep('b', 43),
    expires_in = 90, interval = 2 };
attempt:update();
now = 2;
attempt:update();
payload = 204;
attempt:update();
assert(requests[#requests].url == site .. '/api/transfer/device');
assert(requests[#requests].body.endpoint.ip == address and requests[#requests].body.preview == true);
payload = { device_code = 'fixture-device-code-nn', challenge = nonce, expires_in = 3600,
    browser_url = site .. '/import?request=' .. string.rep('c', 43), source_id = 'edenxi' };
attempt:update();
local upload = requests[#requests];
assert(upload.url == site .. '/api/transfer/preview' and upload.statusOnly);
assert(upload.body.digest == transports.sha256(nonce .. '\n' .. upload.body.snapshot));
local sent = json.decode(upload.body.snapshot);
assert(sent.source_id == 'edenxi' and sent.endpoint.ip == address);
sent.source_id, verified.source_id = nil, nil;
same(verified, sent);
payload = 204;
attempt:update();
assert(not attempt:isActive() and links[#links] == site .. '/import?request=' .. string.rep('c', 43));

local events, output, started = {}, {}, {};
now = 0;
local realPrint = print;
function string.args(text)
    local words = {};
    for word in text:gmatch('%S+') do words[#words + 1] = word; end
    return words;
end
package.preload.common = function() end;
package.preload.unboundxi_settings = function()
    return { origin = site, allowCapture = true, requireVerifiedSource = false, source = 'edenxi' };
end;
package.loaded.unboundxi_transport_v3 = {
    new = function(options)
        assert(options.shell:match('\\System32\\cmd%.exe$') and options.curl:match('\\System32\\curl%.exe$'));
        assert(options.directory:match('\\unboundxi%-ashita%-3$'));
        return {
            now = function() return now; end,
            purge = function() started.purged = true; end,
            openBrowser = function() return true; end,
            sha256 = transports.sha256,
            start = function(url, body, token) started[#started + 1] = { url = url, body = body, token = token }; return {}; end,
            poll = function() return 'pending'; end,
            cancel = function() end,
        };
    end,
};
_addon = {};
local shown = {};
local fontObject = {
    SetFontFamily = function() end, SetFontHeight = function() end, SetColor = function() end,
    SetPositionX = function() end, SetPositionY = function() end,
    SetVisibility = function(_, value) shown.visible = value; end, SetText = function(_, value) shown.text = value:gsub('|c%x%x%x%x%x%x%x%x|', ''):gsub('|r', ''); end,
    GetBackground = function() return { SetColor = function() end, SetVisibility = function() end }; end,
};
local clock = 1796428800;
os.time = function() return clock; end;
AshitaCore = {
    GetFontManager = function()
        return { Create = function() return fontObject; end, Delete = function() shown.deleted = true; end };
    end,
    GetDataManager = function() return fixture.memory(); end,
    GetResourceManager = fixture.resources,
};
ashita = {
    register_event = function(kind, callback)
        assert(events[kind] == nil, kind);
        events[kind] = callback;
    end,
    file = { create_dir = function() return true; end, get_dir = function() return {}; end },
    misc = { execute = function() end, open_url = function() end },
    memory = { get_base = scanner.get_base, get_size = scanner.get_size, find = scanner.find, read_uint32 = function(pointer) return words[pointer]; end },
};
print = function(value) output[#output + 1] = value; end;

dofile('unboundxi-ashita-3.lua');
assert(_addon.name == 'unboundxi-ashita-3' and _addon.author == 'UnboundXI');
for _, kind in ipairs({ 'command', 'load', 'incoming_packet', 'outgoing_packet', 'render', 'unload' }) do
    assert(events[kind] ~= nil, kind);
end
local uploaded;
local encodeSnapshot = jsonLibrary.encode;
jsonLibrary.encode = function(self, value)
    if type(value) == 'table' and value.fields ~= nil then uploaded = value; end
    return encodeSnapshot(self, value);
end;
local function said(text) return table.concat(output, '\n'):find(text, 1, true) ~= nil; end
local function frame(seconds)
    clock = clock + (seconds or 1);
    now = now + (seconds or 1);
    events.render();
end
local function receive(id, data) assert(events.incoming_packet(id, #data + 4, u32(0) .. data, nil, false) == false); end
local function ticked(label) return shown.text:find('[x] ' .. (label == 'Quests' and 'Items, quests' or label), 1, true) ~= nil; end
local function questLog(port, first) receive(0x056, first .. string.rep('\0', 32 - #first) .. u32(port)); end

events.load();
assert(started.purged and said('Follow the checklist on your screen'));
assert(events.command('/say fixture', 1) == false);
receive(0x00A, u32(1234567) .. string.rep('\0', 0x100));
events.incoming_packet(0x01B, 0x80, jobInfo({ [1] = 75, [2] = 37, [3] = 50 }), nil, false);
receive(0x0AA, string.rep('\0', 0x80));
receive(0x0AC, string.rep('\0', 0xE0));
frame();
assert(not shown.visible);
output = {};
assert(events.command('/unbound export', 1) == true);
frame(6);
assert(#started == 0 and said('Finish zoning'));
receive(0x01D, u32(1) .. u32(0));
receive(0x055, string.rep('\0', 28) .. string.char(32) .. string.rep('\0', 99) .. u32(1));
questLog(0x50, string.char(2));
questLog(0xFFFF, u32(2) .. u32(14));
frame();
assert(ticked('Quests') and not ticked('Outpost') and not ticked('Currencies'));
output = {};
assert(events.command('/unbound export', 1) == true);
frame(6);
assert(#started == 0 and said('- Outpost warps') and said('- Currencies'));
receive(0x034, u32(0x1100001) .. string.rep('\0', 0x2A - 8) .. string.char(240, 0, 247, 127) .. string.rep('\0', 4));
output = {};
assert(events.command('/unboundxi export', 1) == true);
assert(#started == 0 and said('- Currencies') and not said('- Outpost warps'));
for _ = 1, 2 do
    events.outgoing_packet(0x10F, 0x04, string.rep('\0', 4), '', false);
    frame(15);
end
assert(ticked('Currencies (not available on this server)'));
assert(events.command('/unboundxi export', 1) == true);
assert(#started == 1 and started[1].url == site .. '/api/addon/login' and started[1].token == nil);
assert(uploaded.source_character.name == 'Wayfarer' and #uploaded.fields.jobs.value == 22);
assert(uploaded.fields.jobs.value[3].level == 50 and uploaded.fields.key_items.value[1].id == 741);
assert(events.command('/unbound cancel', 1) == true);
receive(0x113, string.rep('\0', 0xF4));
frame();
assert(ticked('Currencies'));
events.outgoing_packet(0x036, 0x40, string.rep('\0', 0x40), '', false);
frame();
assert(not ticked('Currencies'));
output = {};
events.command('/unbound status', 1);
assert(said('name Wayfarer') and said('module base 65536 size 4096 | pattern 65536'));
events.command('/unbound checklist', 1);
frame();
assert(shown.visible == false and #started == 1);
events.unload();
assert(shown.deleted);
print = realPrint;
print('Ashita v3 addon passed the capture parity, flow, checklist, and event checks.');
