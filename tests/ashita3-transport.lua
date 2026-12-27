package.path = './?.lua;' .. package.path;
local transports = require('unboundxi_transport_v3');

local sha256 = transports.sha256;
assert(sha256('abc') == 'ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad');
assert(sha256('') == 'e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855');
assert(sha256('nonce\n{}') == 'b7b682d27250aedc2511fed3087e1c422cc6787c62369a5b9f4a8b0513525d2d');
assert(sha256('abcdbcdecdefdefgefghfghighijhijkijkljklmklmnlmnomnopnopq')
    == '248d6a61d20638b8e5c026930c3e6039a33ce45964ff2167f6ecedd419db06c1');
assert(sha256(string.rep('a', 55)) == '9f4390f8d30c2dd92ec9f095b65e2b9ae9b0a925a5258e241c9f1e910f734318');
assert(sha256(string.rep('a', 64)) == 'ffe054fe7ae0cb6dc65c3af9b61d5209f439851db43d0ba5997337df154668eb');
local started = os.clock();
assert(sha256(string.rep('a', 1000000)) == 'cdc76e5c9914fb9281a1c7e284d73e67f1809a48a497200e046d39ccc7112cd0');
local elapsed = os.clock() - started;

local directory = (os.getenv('TEMP') or '.') .. '\\unboundxi-ashita-3-test';
os.execute('mkdir "' .. directory .. '" 2>nul');
local windows = os.getenv('SystemRoot') or 'C:\\Windows';
local now = 0;
local launched = {};
local responses = {};

local function readAll(path)
    local file = io.open(path, 'rb');
    if file == nil then return nil; end
    local data = file:read('*a');
    file:close();
    return data;
end

local function exists(path)
    local file = io.open(path, 'rb');
    if file == nil then return false; end
    file:close();
    return true;
end

local function write(path, data)
    local file = assert(io.open(path, 'wb'));
    file:write(data);
    file:close();
end

local function simulated(shell, arguments)
    local headers, body, head, out, url, done = arguments:match(
        '%-H @"([^"]+)" %-%-data%-binary @"([^"]+)" %-D "([^"]+)" %-o "([^"]+)" "([^"]+)" && %(echo ok>"([^"]+)"%)');
    assert(shell:match('cmd%.exe$') and arguments:sub(1, 11) == '/d /s /c ""', arguments);
    assert(arguments:find('--proto =http,https', 1, true) and arguments:find('--max-time 14', 1, true));
    launched[#launched + 1] = { url = url, headers = readAll(headers), body = readAll(body), done = done, head = head, out = out };
    local response = responses[url];
    if response == nil then return; end
    if response.fail then write(done, 'failed \r\n'); return; end
    write(head, 'HTTP/1.1 100 Continue\r\n\r\nHTTP/1.1 ' .. response.status .. ' Fixture\r\nContent-Type: application/json\r\n\r\n');
    write(out, response.body or '');
    write(done, 'ok\r\n');
end

local opened = {};
local transport = transports.new({
    shell = windows .. '\\System32\\cmd.exe',
    curl = windows .. '\\System32\\curl.exe',
    directory = directory,
    execute = simulated,
    openUrl = function(url) opened[#opened + 1] = url; end,
    list = function() return {}; end,
    now = function() return now; end,
});

assert(transport.openBrowser('https://www.unboundxi.net/import?request=x') and opened[1]:find('unboundxi', 1, true));
assert(not transport.openBrowser('file:///C:/Windows'));

local site = 'http://127.0.0.1:3000';
responses[site .. '/device'] = { status = 200, body = '{"device_code":"fixture"}' };
local state = assert(transport.start(site .. '/device', '{"test":"fixture"}', 'local-fixture'));
local sent = launched[#launched];
assert(sent.body == '{"test":"fixture"}');
assert(sent.headers:find('Authorization: Bearer local-fixture\n', 1, true) and sent.headers:find('Expect:\n', 1, true));
local result, value, status = transport.poll(state);
assert(result == 'complete' and value == '{"device_code":"fixture"}' and status == 200, tostring(value));
for _, suffix in ipairs({ 'json', 'txt', 'head', 'out', 'done' }) do
    assert(not exists((sent.done:gsub('done$', suffix))), suffix);
end
assert(transport.poll(state) == 'error');

responses[site .. '/status'] = { status = 202 };
local check = assert(transport.start(site .. '/status', '{}', nil, true));
assert(not launched[#launched].headers:find('Authorization', 1, true));
result, value, status = transport.poll(check);
assert(result == 'complete' and value == '' and status == 202);

responses[site .. '/missing'] = { status = 404, body = '{"error":"missing"}' };
result, value, status = transport.poll(assert(transport.start(site .. '/missing', '{}')));
assert(result == 'complete' and value == '' and status == 404);

responses[site .. '/oversized'] = { status = 200, body = string.rep('x', 32769) };
result, value = transport.poll(assert(transport.start(site .. '/oversized', '{}')));
assert(result == 'error' and value:find('bad answer', 1, true));

responses[site .. '/offline'] = { fail = true };
result, value = transport.poll(assert(transport.start(site .. '/offline', '{}')));
assert(result == 'error' and value:find('Could not reach the website', 1, true));

local waiting = assert(transport.start(site .. '/slow', '{}'));
assert(transport.poll(waiting) == 'pending');
now = 15;
result, value = transport.poll(waiting);
assert(result == 'error' and value:find('too long to answer', 1, true));
now = 0;

local canceled = assert(transport.start(site .. '/slow', '{}', 'local-fixture'));
local tokenFile = launched[#launched].done:gsub('done$', 'txt');
assert(exists(tokenFile));
transport.cancel(canceled);
assert(not exists(tokenFile));
assert(transport.poll(canceled) == 'error');

assert(transport.start('https://www.unboundxi.net/api"&calc', '{}') == nil);
assert(transport.start(site .. '/device', '{}', 'bad token') == nil);
assert(transport.start(site .. '/device', string.rep('x', 1048577)) == nil);
local missing = transports.new({ shell = windows .. '\\System32\\cmd.exe', curl = directory .. '\\missing-curl.exe',
    directory = directory, execute = simulated, openUrl = function() end, now = function() return 0; end });
local failed, reason = missing.start(site .. '/device', '{}');
assert(failed == nil and reason:find('curl', 1, true));
local unsafe = transports.new({ shell = windows .. '\\System32\\cmd.exe', curl = windows .. '\\System32\\curl.exe',
    directory = directory .. '\\100%', execute = simulated, openUrl = function() end, now = function() return 0; end });
assert(unsafe.start(site .. '/device', '{}') == nil);

local leftover = directory .. '\\ux-00ff.json';
write(leftover, '{}');
write(directory .. '\\keep.json', '{}');
transports.new({ directory = directory, now = function() return 0; end,
    list = function(root, mask) assert(root == directory and mask == 'ux-*'); return { 'ux-00ff.json', 'keep.json' }; end }).purge();
assert(not exists(leftover));
os.remove(directory .. '\\keep.json');

if arg[1] ~= nil then
    local origin = assert(arg[1]:match('^http://127%.0%.0%.1:%d+$'));
    local ffi = require('ffi');
    ffi.cdef[[intptr_t __stdcall ShellExecuteA(void*, const char*, const char*, const char*, const char*, int32_t);]];
    local shell32 = ffi.load('shell32');
    local clock = os.time;
    local live = transports.new({
        shell = windows .. '\\System32\\cmd.exe',
        curl = windows .. '\\System32\\curl.exe',
        directory = directory,
        execute = function(path, arguments) assert(shell32.ShellExecuteA(nil, 'open', path, arguments, nil, 0) > 32); end,
        openUrl = function() end,
        now = clock,
    });
    local function finish(request)
        local outcome, body, code;
        repeat outcome, body, code = live.poll(request) until outcome ~= 'pending';
        return outcome, body, code;
    end
    local body = '{"test":"fixture"}';
    result, value, status = finish(assert(live.start(origin .. '/smoke', body, 'local-fixture')));
    assert(result == 'complete' and value == body and status == 201, tostring(value));
    for _, expected in ipairs({ 202, 204, 410 }) do
        result, value, status = finish(assert(live.start(origin .. '/sign-in-status/' .. expected, '{}', nil, true)));
        assert(result == 'complete' and value == '' and status == expected, tostring(value));
    end
    result, value, status = finish(assert(live.start(origin .. '/device', '{}', 'local-fixture')));
    assert(result == 'complete' and status == 200 and value == '{"device_code":"fixture","name":"R\195\169sum\195\169"}', tostring(value));
    result, value, status = finish(assert(live.start(origin .. '/preview', string.rep('{"x":1}', 60000), 'local-fixture', true)));
    assert(result == 'complete' and status == 204 and value == '', tostring(value));
    result, value = finish(assert(live.start(origin .. '/oversized', '{}')));
    assert(result == 'error' and value:find('bad answer', 1, true), value);
    result, value = finish(assert(live.start('http://127.0.0.1:1/closed', '{}')));
    assert(result == 'error' and value:find('Could not reach the website', 1, true), value);
    print('Live Windows curl checks passed.');
end
os.execute('rmdir "' .. directory .. '" 2>nul');
print(('Ashita v3 transport checks passed. One-megabyte digest took %.2f seconds.'):format(elapsed));
