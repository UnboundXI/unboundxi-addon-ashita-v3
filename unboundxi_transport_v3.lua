local sha256 = require('unboundxi_sha256');
local transport = { sha256 = sha256 };

local responseLimit = 32768;
local bodyLimit = 1048576;
local deadlineSeconds = 15;
local suffixes = { 'json', 'txt', 'head', 'out', 'done' };

local function safePath(path)
    return type(path) == 'string' and #path > 0 and #path < 200 and not path:find('[%%"!^&|<>%c]');
end

local function readFile(path, limit)
    local file = io.open(path, 'rb');
    if file == nil then return nil; end
    local data = file:read(limit + 1) or '';
    file:close();
    return data;
end

local function writeFile(path, data)
    local file = io.open(path, 'wb');
    if file == nil then return false; end
    local written = file:write(data);
    file:close();
    return written ~= nil;
end

function transport.new(options)
    local system = {};
    local sequence = 0;
    math.randomseed((options.now() + math.floor(os.clock() * 1000)) % 2147483647);

    local function files(id)
        local result = {};
        for _, suffix in ipairs(suffixes) do result[suffix] = options.directory .. '\\ux-' .. id .. '.' .. suffix; end
        return result;
    end

    local function release(state)
        if state.files ~= nil then
            for _, path in pairs(state.files) do os.remove(path); end
        end
        state.closed = true;
    end

    function system.now()
        return options.now();
    end

    function system.openBrowser(url)
        if type(url) ~= 'string' or not url:match('^https?://') then return false; end
        return pcall(options.openUrl, url);
    end

    system.sha256 = transport.sha256;

    function system.purge()
        if not safePath(options.directory) or options.list == nil then return; end
        local succeeded, names = pcall(options.list, options.directory, 'ux-*', false);
        if not succeeded or type(names) ~= 'table' then return; end
        for _, name in pairs(names) do
            if type(name) == 'string' and name:match('^ux%-%x+%.%a+$') then
                os.remove(options.directory .. '\\' .. name);
            end
        end
    end

    function system.start(url, body, token, statusOnly)
        if type(url) ~= 'string' or #url > 512 or not url:match('^https?://[%w.:-]+[%w/._~-]*$')
            or type(body) ~= 'string' or #body > bodyLimit
            or token ~= nil and (type(token) ~= 'string' or #token > 192 or not token:match('^[A-Za-z0-9._~-]+$')) then
            return nil, 'Could not prepare the upload.';
        end
        if not safePath(options.directory) or not safePath(options.shell) or not safePath(options.curl) then
            return nil, 'Your Windows temp folder has characters curl cannot use.';
        end
        local probe = io.open(options.curl, 'rb');
        if probe == nil then return nil, 'curl is missing. Update Windows or use Ashita v4.'; end
        probe:close();
        if options.createDirectory ~= nil then pcall(options.createDirectory, options.directory); end
        sequence = sequence + 1;
        local id = ('%04x%04x%04x%04x'):format(math.random(0, 65535), math.random(0, 65535), math.random(0, 65535),
            sequence % 65536);
        local state = { statusOnly = statusOnly, files = files(id) };
        local headers = 'Content-Type: application/json\nAccept: application/json\nExpect:\n';
        if token ~= nil then headers = headers .. 'Authorization: Bearer ' .. token .. '\n'; end
        if not writeFile(state.files.txt, headers) or not writeFile(state.files.json, body) then
            release(state);
            return nil, 'Could not prepare the upload.';
        end
        local arguments = ('/d /s /c ""%s" -s -S --proto =http,https --connect-timeout 3 --max-time %d -H @"%s" '
            .. '--data-binary @"%s" -D "%s" -o "%s" "%s" && (echo ok>"%s") || (echo failed>"%s")"'):format(
            options.curl, deadlineSeconds - 1, state.files.txt, state.files.json, state.files.head, state.files.out,
            url, state.files.done, state.files.done);
        if not pcall(options.execute, options.shell, arguments) then
            release(state);
            return nil, 'Could not reach the website.';
        end
        state.deadline = options.now() + deadlineSeconds;
        return state;
    end

    function system.poll(state)
        if state.closed then return 'error', 'The connection was closed.'; end
        local marker = readFile(state.files.done, 16);
        if marker == nil or not marker:match('^%a+') then
            if options.now() >= state.deadline then
                release(state);
                return 'error', 'The website took too long to answer.';
            end
            return 'pending';
        end
        if not marker:match('^ok') then
            release(state);
            return 'error', 'Could not reach the website.';
        end
        local status;
        for code in (readFile(state.files.head, responseLimit) or ''):gmatch('HTTP/[%d.]+ (%d%d%d)') do
            status = tonumber(code);
        end
        if status == nil or status < 100 or status > 599 then
            release(state);
            return 'error', 'Could not read the answer from the website.';
        end
        if state.statusOnly or status < 200 or status >= 300 then
            release(state);
            return 'complete', '', status;
        end
        local response = readFile(state.files.out, responseLimit) or '';
        release(state);
        if #response > responseLimit then return 'error', 'The website sent a bad answer. Try again later.'; end
        return 'complete', response, status;
    end

    function system.cancel(state)
        if state ~= nil then release(state); end
    end

    return system;
end

return transport;
