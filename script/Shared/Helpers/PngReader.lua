--- Reads a PNG in Lua, for a file the player gives: whatever is wrong with it comes back as a line of text.
--- (`Tex2D.Load` is for the game's own images: the engine ends the game over one it can't decode.)
--- 8-bit RGB and RGBA without interlacing, which is what image editors save.
local bit = require("bit")
local band, rshift, lshift = bit.band, bit.rshift, bit.lshift

local PngReader = {}

local SIGNATURE = "\137PNG\r\n\26\n"
local MAX_BITS = 15

-- Deflate's lengths and distances: what each symbol starts at, and how many more bits it reads
local LENGTH_BASE = { 3, 4, 5, 6, 7, 8, 9, 10, 11, 13, 15, 17, 19, 23, 27, 31, 35, 43, 51, 59, 67, 83, 99, 115, 131,
    163, 195, 227, 258 }
local LENGTH_BITS = { 0, 0, 0, 0, 0, 0, 0, 0, 1, 1, 1, 1, 2, 2, 2, 2, 3, 3, 3, 3, 4, 4, 4, 4, 5, 5, 5, 5, 0 }
local DIST_BASE = { 1, 2, 3, 4, 5, 7, 9, 13, 17, 25, 33, 49, 65, 97, 129, 193, 257, 385, 513, 769, 1025, 1537, 2049,
    3073, 4097, 6145, 8193, 12289, 16385, 24577 }
local DIST_BITS = { 0, 0, 0, 0, 1, 1, 2, 2, 3, 3, 4, 4, 5, 5, 6, 6, 7, 7, 8, 8, 9, 9, 10, 10, 11, 11, 12, 12, 13, 13 }
-- The order a block's code lengths' own lengths come in
local CODE_ORDER = { 16, 17, 18, 0, 8, 7, 9, 6, 10, 5, 11, 4, 12, 3, 13, 2, 14, 1, 15 }

---The Huffman code of `n` symbols whose lengths are `lengths[0 .. n - 1]`: how many codes each length has, and the
---symbols in the order of their codes.
local function huffman(lengths, n)
    local count, offset, symbols = {}, {}, {}
    for l = 0, MAX_BITS do count[l] = 0 end
    for s = 0, n - 1 do count[lengths[s]] = count[lengths[s]] + 1 end
    offset[1] = 0
    for l = 1, MAX_BITS - 1 do offset[l + 1] = offset[l] + count[l] end
    for s = 0, n - 1 do
        local l = lengths[s]
        if l > 0 then
            symbols[offset[l]] = s
            offset[l] = offset[l] + 1
        end
    end
    return { count = count, symbols = symbols }
end

local fixedLiterals, fixedDistances
local function fixedCodes()
    if not fixedLiterals then
        local l, d = {}, {}
        for s = 0, 287 do l[s] = s < 144 and 8 or s < 256 and 9 or s < 280 and 7 or 8 end
        for s = 0, 29 do d[s] = 5 end
        fixedLiterals, fixedDistances = huffman(l, 288), huffman(d, 30)
    end
    return fixedLiterals, fixedDistances
end

---Inflates the zlib stream `data` into `size` bytes. Raises an error for anything that isn't exactly that.
---@param data string
---@param size integer
---@return ffi.cdata* bytes
local function inflate(data, size)
    local out, n = ffi.new("uint8_t[?]", size), 0
    local pos, last = 3, #data -- past the zlib header
    if last < 6 or band(data:byte(1), 15) ~= 8 or (data:byte(1) * 256 + data:byte(2)) % 31 ~= 0 then error("header") end
    local held, bits = 0, 0

    local function read(count)
        while bits < count do
            if pos > last then error("end") end
            held = held + lshift(data:byte(pos), bits)
            pos, bits = pos + 1, bits + 8
        end
        local v = band(held, lshift(1, count) - 1)
        held, bits = rshift(held, count), bits - count
        return v
    end
    local function symbol(code)
        local value, first, index = 0, 0, 0
        for l = 1, MAX_BITS do
            value = value + read(1)
            local count = code.count[l]
            if value - count < first then return code.symbols[index + value - first] end
            index, first = index + count, (first + count) * 2
            value = value * 2
        end
        error("code")
    end

    repeat
        local final, kind = read(1), read(2)
        if kind == 0 then
            held, bits = 0, 0
            if pos + 3 > last then error("end") end
            local length = data:byte(pos) + data:byte(pos + 1) * 256
            pos = pos + 4
            if pos + length - 1 > last or n + length > size then error("size") end
            ffi.copy(out + n, data:sub(pos, pos + length - 1), length)
            pos, n = pos + length, n + length
        elseif kind == 3 then
            error("block")
        else
            local literals, distances = fixedCodes()
            if kind == 2 then
                local nl, nd, nc = read(5) + 257, read(5) + 1, read(4) + 4
                local lengths = {}
                for i = 1, 19 do lengths[CODE_ORDER[i]] = i <= nc and read(3) or 0 end
                local codes, i = huffman(lengths, 19), 0
                lengths = {}
                while i < nl + nd do
                    local s = symbol(codes)
                    if s < 16 then
                        lengths[i], i = s, i + 1
                    else
                        local v = s == 16 and lengths[i - 1] or 0
                        local times = s == 16 and 3 + read(2) or s == 17 and 3 + read(3) or 11 + read(7)
                        if not v or i + times > nl + nd then error("lengths") end
                        for _ = 1, times do lengths[i], i = v, i + 1 end
                    end
                end
                local own = {}
                for k = 0, nd - 1 do own[k] = lengths[nl + k] end
                literals, distances = huffman(lengths, nl), huffman(own, nd)
            end
            while true do
                local s = symbol(literals)
                if s == 256 then break end
                if s < 256 then
                    if n >= size then error("size") end
                    out[n], n = s, n + 1
                else
                    local length = LENGTH_BASE[s - 256] + read(LENGTH_BITS[s - 256])
                    local d = symbol(distances) + 1
                    local back = DIST_BASE[d] + read(DIST_BITS[d])
                    if back > n or n + length > size then error("distance") end
                    for _ = 1, length do out[n], n = out[n - back], n + 1 end
                end
            end
        end
    until final == 1

    -- Its checksum (Adler-32), in the last four bytes
    local a, b = 1, 0
    for i = 0, size - 1 do
        a = (a + out[i]) % 65521
        b = (b + a) % 65521
    end
    pos = pos - math.floor(bits / 8) -- whole bytes read ahead
    local w, x, y, z = data:byte(pos, pos + 3)
    if n ~= size or not z or w * 256 + x ~= b or y * 256 + z ~= a then error("checksum") end
    return out
end

local function u32(data, at)
    local a, b, c, d = data:byte(at, at + 3)
    return d and ((a * 256 + b) * 256 + c) * 256 + d or nil
end

---The size of the PNG `data` holds.
---@param data string the file's content
---@return integer|nil width nil when it is no PNG
---@return integer|nil height
function PngReader.size(data)
    if data:sub(1, 8) ~= SIGNATURE or data:sub(13, 16) ~= "IHDR" then return nil end
    return u32(data, 17), u32(data, 21)
end

---The picture `data` holds, as rows of RGBA bytes from the top.
---@param data string the file's content
---@return ffi.cdata*|nil bytes width x height x 4, nil when it can't be read
---@return integer|string width or what is wrong with it
---@return integer|nil height
function PngReader.decode(data)
    local width, height = PngReader.size(data)
    if not (width and height) then return nil, "not a PNG" end
    local depth, kind, interlaced = data:byte(25), data:byte(26), data:byte(29)
    if depth ~= 8 or (kind ~= 2 and kind ~= 6) then return nil, "not an 8-bit RGB PNG" end
    if interlaced ~= 0 then return nil, "an interlaced PNG" end

    local parts, at = {}, 9
    while true do
        local length, name = u32(data, at), data:sub(at + 4, at + 7)
        if not length or at + 11 + length > #data then return nil, "damaged" end
        if name == "IDAT" then parts[#parts + 1] = data:sub(at + 8, at + 7 + length) end
        if name == "IEND" then break end
        at = at + 12 + length
    end

    local px = kind == 6 and 4 or 3
    local stride = width * px
    local ok, raw = pcall(inflate, table.concat(parts), (stride + 1) * height)
    if not ok then return nil, "damaged" end

    -- Each row's filter undone in place (0 none, 1 left, 2 up, 3 their mean, 4 Paeth's)
    local out = ffi.new("uint8_t[?]", width * height * 4)
    for y = 0, height - 1 do
        local row = y * (stride + 1) + 1
        local filter = raw[row - 1]
        if filter > 4 then return nil, "damaged" end
        for x = 0, stride - 1 do
            local left = x >= px and raw[row + x - px] or 0
            local up = y > 0 and raw[row + x - stride - 1] or 0
            local add = 0
            if filter == 1 then
                add = left
            elseif filter == 2 then
                add = up
            elseif filter == 3 then
                add = rshift(left + up, 1)
            elseif filter == 4 then
                local corner = x >= px and y > 0 and raw[row + x - stride - 1 - px] or 0
                local p = left + up - corner
                local pl, pu, pc = math.abs(p - left), math.abs(p - up), math.abs(p - corner)
                add = (pl <= pu and pl <= pc) and left or pu <= pc and up or corner
            end
            raw[row + x] = band(raw[row + x] + add, 255)
        end
        for x = 0, width - 1 do
            local from, to = row + x * px, (y * width + x) * 4
            out[to], out[to + 1], out[to + 2] = raw[from], raw[from + 1], raw[from + 2]
            out[to + 3] = px == 4 and raw[from + 3] or 255
        end
    end
    return out, width, height
end

return PngReader
