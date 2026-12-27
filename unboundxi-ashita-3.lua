_addon.author = 'UnboundXI';
_addon.name = 'unboundxi-ashita-3';
_addon.version = '0.1.15';

require('common');

local backup = require('unboundxi_backup');
local capture = require('unboundxi_capture');
local checklist = require('unboundxi_checklist');
local endpoint = require('unboundxi_endpoint');
local flow = require('unboundxi_flow');
local legacy = require('unboundxi_memory_v3');
local packets = require('unboundxi_packets');
local slipCatalog = require('unboundxi_slips');
local transports = require('unboundxi_transport_v3');
local jsonLibrary = require('json.json');
local configured, settings = pcall(require, 'unboundxi_settings');
if not configured or type(settings) ~= 'table' then settings = {}; end

local json = {
    encode = function(value) return jsonLibrary:encode(value); end,
    decode = function(text) return jsonLibrary:decode(text); end,
};
local windows = os.getenv('SystemRoot') or 'C:\\Windows';
local transport = transports.new({
    shell = windows .. '\\System32\\cmd.exe',
    curl = windows .. '\\System32\\curl.exe',
    directory = (os.getenv('TEMP') or os.getenv('TMP') or windows .. '\\Temp') .. '\\unboundxi-ashita-3',
    createDirectory = ashita.file.create_dir,
    list = ashita.file.get_dir,
    execute = function(path, arguments) ashita.misc.execute(path, arguments, 0); end,
    openUrl = ashita.misc.open_url,
    now = os.time,
});

local requireVerifiedSource = settings.requireVerifiedSource ~= false;
local source;
local readZoneAddress;
if requireVerifiedSource then
    readZoneAddress = endpoint.current(ashita.memory, legacy.unsigned(function(address)
        return ashita.memory.read_uint32(address);
    end));
else
    source = settings.source or 'unboundxi-test';
end
local confirmed;
local checklistShown = settings.allowCapture == true;
local checklistTime;
local observed = {};
local backupState = {};
local legacyState = {};

local function message(text)
    if text ~= nil then print('[UnboundXI] ' .. text); end
end

local transfer = flow.new({
    transport = transport,
    json = json,
    notify = message,
    complete = function() checklistShown = false; end,
    origin = settings.origin or 'https://www.unboundxi.net',
    requireVerifiedSource = requireVerifiedSource,
});

local function requestInProgress()
    return transfer:isActive();
end

local function help()
    if settings.allowCapture then
        message('/unbound export | Bring your character to UnboundXI.');
        message('/unbound backup | Save a copy of your character on this PC. Nothing is uploaded.');
        message('/unbound checklist | Show or hide the checklist.');
    end
    message('/unbound cancel | Stop an upload.');
end

local function gameMemory()
    return legacy.memory(AshitaCore:GetDataManager(), legacyState);
end

local function currentItems()
    local memory, now = gameMemory(), os.time();
    if capture.isZoning(memory, observed, now) then return nil; end
    local succeeded, items = pcall(checklist.items, memory, observed, now);
    return succeeded and items or nil;
end

local overlay;
local overlayName = '__unboundxi_checklist';

local textColors = { gold = 0xFFF5C761, green = 0xFF4DC778, white = 0xFFF2F5FA, gray = 0xFF9EA6B5, dim = 0xFF737A8A };

local function colored(color, text)
    return ('|c%08X|%s|r'):format(textColors[color], text);
end

local function wrap(text, longestLine)
    local lines, line = {}, '';
    for word in text:gmatch('%S+') do
        if line ~= '' and #line + #word + 1 > longestLine then
            lines[#lines + 1], line = line, '';
        end
        line = line == '' and word or line .. ' ' .. word;
    end
    lines[#lines + 1] = line;
    return lines;
end

local function checklistText(items)
    local summary = checklist.summary(items);
    local lines = {
        colored('white', 'Bring your character to UnboundXI   ')
            .. colored('gold', ('%d / %d'):format(summary.done, summary.total)),
        '',
    };
    for _, item in ipairs(items) do
        local mark = item.done and colored('green', '[x]') or colored('gray', '[  ]');
        local color = item.done and 'dim' or item == summary.nextItem and 'white' or 'gray';
        lines[#lines + 1] = mark .. ' ' .. colored(color, item.label .. (item.optional and ' (optional)' or ''));
    end
    for _, card in ipairs(checklist.cards(summary)) do
        lines[#lines + 1] = '';
        lines[#lines + 1] = colored(card.color, card.title);
        for _, line in ipairs(wrap(card.text, 52)) do lines[#lines + 1] = colored('white', line); end
    end
    return table.concat(lines, '\n');
end

local function drawChecklist(text)
    if overlay == nil then
        if text == nil then return; end
        overlay = AshitaCore:GetFontManager():Create(overlayName);
        overlay:SetFontFamily('Segoe UI');
        overlay:SetFontHeight(11);
        overlay:SetColor(0xFFFFFFFF);
        overlay:SetPositionX(30);
        overlay:SetPositionY(220);
        overlay:GetBackground():SetColor(0xEB10121A);
        overlay:GetBackground():SetVisibility(true);
    end
    overlay:SetVisibility(text ~= nil);
    if text ~= nil then overlay:SetText(text); end
end

local function removeChecklist()
    if overlay ~= nil then AshitaCore:GetFontManager():Delete(overlayName); end
    overlay = nil;
end

local steadyItems;

local function refreshChecklist()
    local time = os.time();
    if time == checklistTime then return; end
    checklistTime = time;
    local memory = gameMemory();
    pcall(capture.rememberWyvernName, memory, observed);
    local succeeded, items = pcall(checklist.steadyItems, memory, observed, time, steadyItems);
    if succeeded then steadyItems = items; end
    items = checklistShown and steadyItems or nil;
    pcall(drawChecklist, items and checklistText(items));
end

local function takeCapture()
    if not settings.allowCapture then return nil, 'Export is turned off.'; end
    if requestInProgress() then return nil, 'An upload is already running.'; end
    local succeeded, snapshot, problem = pcall(capture.readCharacter, gameMemory(), source,
        _addon.version, os.time(), legacy.resources(AshitaCore:GetResourceManager()),
        observed, slipCatalog, readZoneAddress);
    if not succeeded then return nil, 'Could not read your character. Try again.'; end
    return snapshot, problem;
end

local function reviewExport()
    local items = currentItems();
    if items == nil then
        message('Finish zoning, then type /unbound export again.');
        return false;
    end
    local ready, lines, confirmation = checklist.review(items, confirmed, os.time());
    for _, line in ipairs(lines) do message(line); end
    if not ready then
        confirmed = confirmation;
        checklistShown = true;
    end
    return ready;
end

local function exportCharacter()
    if not settings.allowCapture then return message('Export is turned off.'); end
    if transfer:canRetry(observed.character) then
        local succeeded, result = transfer:retry();
        return message(succeeded and 'Sending the same character again.' or result);
    end
    if transfer:isActive() and transfer.active.kind == 'retry' then transfer:finish(); end
    if requestInProgress() then return message('An upload is already running.'); end
    if not reviewExport() then return; end
    confirmed = nil;
    local snapshot, problem = takeCapture();
    if snapshot == nil then return message(problem); end
    local succeeded, result = transfer:begin(snapshot);
    message(succeeded and 'Your character is being sent. Your browser will open in a moment.' or result);
end

local function saveBackup()
    if not settings.allowCapture then return message('Export is turned off.'); end
    local memory = gameMemory();
    if capture.isZoning(memory, observed, os.time()) then
        return message('Finish zoning, then type /unbound backup again.');
    end
    local succeeded, snapshot, problem = pcall(capture.readCharacter, memory, 'backup', _addon.version, os.time(),
        legacy.resources(AshitaCore:GetResourceManager()),
        observed, slipCatalog);
    if not succeeded then return message('Could not read your character. Try again.'); end
    if snapshot == nil then return message(problem); end
    local built, document, count = pcall(backup.build, memory, snapshot, observed, backupState);
    if not built then return message('Could not make the backup.'); end
    local root = AshitaCore:GetAshitaInstallPath():gsub('[\\/]+$', '') .. '\\config';
    local path, problem = backup.save(document, { root, root .. '\\unboundxi', root .. '\\unboundxi\\backups' },
        ashita.file.create_dir, json.encode, os.time());
    if path == nil then return message(problem); end
    message(('Backup of %s saved on this PC with %d item stacks. Nothing was uploaded.')
        :format(document.character.name, count));
    message(path);
    for _, part in ipairs(document.not_captured) do message('Not in this backup: ' .. part .. '.'); end
end

local commands = {
    export = exportCharacter,
    backup = saveBackup,
    checklist = function()
        checklistShown, checklistTime = not checklistShown, nil;
    end,
    cancel = function()
        confirmed = nil;
        transfer:finish('Export canceled.');
    end,
    status = function()
        message(legacy.status(AshitaCore:GetDataManager(), legacyState));
        if readZoneAddress ~= nil then message('realm address ' .. tostring(readZoneAddress())); end
        message(legacy.realm(ashita.memory, function(address) return ashita.memory.read_uint32(address); end,
            endpoint.moduleName, endpoint.zoneAddressPattern));
    end,
};

ashita.register_event('command', function(command)
    local args = command:args();
    local prefix = args[1] and args[1]:lower();
    if prefix ~= '/unbound' and prefix ~= '/unboundxi' then return false; end
    local name = args[2] and args[2]:lower() or 'help';
    local handler = commands[name] or help;
    handler();
    return true;
end);

ashita.register_event('load', function()
    transport.purge();
    if settings.allowCapture then
        message('Follow the checklist on your screen, then type /unbound export.');
    end
end);

if settings.allowCapture then
    ashita.register_event('incoming_packet', function(id, _, packet, _, blocked)
        if blocked or type(packet) ~= 'string' then return false; end
        legacy.observe(legacyState, id, packet);
        local character = observed.character;
        local event = { id = id, data = packet, blocked = false, injected = false };
        capture.receivePacket(observed, event, os.time());
        backup.receivePacket(backupState, event, observed.character);
        if character ~= nil and character ~= observed.character then confirmed = nil; end
        return false;
    end);
    ashita.register_event('outgoing_packet', function(id, _, packet, modified, blocked)
        capture.noticeSentPacket(observed, { id = id, blocked = blocked }, os.time());
        if id == packets.fromPlayer.position then
            if modified == '' then modified = nil; end
            capture.rememberFacing(observed, {
                id = id, data = packet, data_modified = modified, blocked = blocked,
            }, os.time());
        end
        return false;
    end);
end

ashita.register_event('render', function()
    if settings.allowCapture then refreshChecklist(); end
    if not transfer:isActive() then return; end
    local succeeded = pcall(transfer.update, transfer);
    if not succeeded then transfer:finish('The export failed.'); end
end);

ashita.register_event('unload', function()
    transfer:finish();
    pcall(removeChecklist);
end);
