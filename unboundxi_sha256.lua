local roundConstants = {
    0x428a2f98, 0x71374491, 0xb5c0fbcf, 0xe9b5dba5, 0x3956c25b, 0x59f111f1, 0x923f82a4, 0xab1c5ed5,
    0xd807aa98, 0x12835b01, 0x243185be, 0x550c7dc3, 0x72be5d74, 0x80deb1fe, 0x9bdc06a7, 0xc19bf174,
    0xe49b69c1, 0xefbe4786, 0x0fc19dc6, 0x240ca1cc, 0x2de92c6f, 0x4a7484aa, 0x5cb0a9dc, 0x76f988da,
    0x983e5152, 0xa831c66d, 0xb00327c8, 0xbf597fc7, 0xc6e00bf3, 0xd5a79147, 0x06ca6351, 0x14292967,
    0x27b70a85, 0x2e1b2138, 0x4d2c6dfc, 0x53380d13, 0x650a7354, 0x766a0abb, 0x81c2c92e, 0x92722c85,
    0xa2bfe8a1, 0xa81a664b, 0xc24b8b70, 0xc76c51a3, 0xd192e819, 0xd6990624, 0xf40e3585, 0x106aa070,
    0x19a4c116, 0x1e376c08, 0x2748774c, 0x34b0bcb5, 0x391c0cb3, 0x4ed8aa4a, 0x5b9cca4f, 0x682e6ff3,
    0x748f82ee, 0x78a5636f, 0x84c87814, 0x8cc70208, 0x90befffa, 0xa4506ceb, 0xbef9a3f7, 0xc67178f2,
};
local initialState = {
    0x6a09e667, 0xbb67ae85, 0x3c6ef372, 0xa54ff53a, 0x510e527f, 0x9b05688c, 0x1f83d9ab, 0x5be0cd19,
};

local function bigEndian(value)
    return string.char(math.floor(value / 16777216) % 256, math.floor(value / 65536) % 256,
        math.floor(value / 256) % 256, value % 256);
end

return function(message)
    if type(message) ~= 'string' or type(bit) ~= 'table' then return nil; end
    local band, bor, bxor, bnot = bit.band, bit.bor, bit.bxor, bit.bnot;
    local rshift, lshift, tobit = bit.rshift, bit.lshift, bit.tobit;
    local function rotate(value, count) return bor(rshift(value, count), lshift(value, 32 - count)); end
    local length = #message;
    local bits = length * 8;
    local padded = message .. '\128' .. string.rep('\0', (55 - length) % 64)
        .. bigEndian(math.floor(bits / 4294967296)) .. bigEndian(bits % 4294967296);
    local state = {};
    for index = 1, 8 do state[index] = tobit(initialState[index]); end
    local words = {};
    for block = 1, #padded, 64 do
        for index = 0, 15 do
            local a, b, c, d = padded:byte(block + index * 4, block + index * 4 + 3);
            words[index + 1] = tobit(a * 16777216 + b * 65536 + c * 256 + d);
        end
        for index = 17, 64 do
            local early, late = words[index - 15], words[index - 2];
            local sigma0 = bxor(rotate(early, 7), rotate(early, 18), rshift(early, 3));
            local sigma1 = bxor(rotate(late, 17), rotate(late, 19), rshift(late, 10));
            words[index] = tobit(words[index - 16] + sigma0 + words[index - 7] + sigma1);
        end
        local a, b, c, d, e, f, g, h = unpack(state);
        for index = 1, 64 do
            local sigma1 = bxor(rotate(e, 6), rotate(e, 11), rotate(e, 25));
            local choice = bxor(band(e, f), band(bnot(e), g));
            local mixed = h + sigma1 + choice + roundConstants[index] + words[index];
            local sigma0 = bxor(rotate(a, 2), rotate(a, 13), rotate(a, 22));
            local majority = bxor(band(a, b), band(a, c), band(b, c));
            h, g, f, e, d, c, b, a = g, f, e, tobit(d + mixed), c, b, a, tobit(mixed + sigma0 + majority);
        end
        for index, value in ipairs({ a, b, c, d, e, f, g, h }) do state[index] = tobit(state[index] + value); end
    end
    local hexWords = {};
    for index = 1, 8 do
        local value = state[index] % 4294967296;
        hexWords[index] = ('%04x%04x'):format(math.floor(value / 65536), value % 65536);
    end
    return table.concat(hexWords);
end
