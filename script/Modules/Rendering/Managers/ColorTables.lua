local PngReader = require("Shared.Helpers.PngReader")

--- The colour tables (LUTs) a picture can be graded with: the game's (`res/lut`, made by tools/lut/make_lut.py) and
--- the player's own files. A table maps a display value to a display value: size^3 entries, red fastest, then green,
--- then blue. A file is a PNG strip (`size` wide, `size`^2 tall, slice blue from the top, red across, green down) or
--- a `.cube`. One that can't be used is left out with a line that says why (`problem`).
---@class ColorTables
local ColorTables = {}

---@class ColorTable
---@field key string the name of its file in res/lut, or "own:" and the player's file's
---@field name string what a menu calls it
---@field file string its file's name
---@field grade string|nil the grade it is (Enums.ColorGrades), when it is no table
---@field path string
---@field tex Tex3D|nil its entries, once loaded
---@field size integer|nil entries along a side
---@field problem string|nil why it can't be used

local GRADE = "grade:"
local OWN = "own:"
local MAX_SIZE = 65 -- entries along a side: the largest the tools that make tables write
local MAX_BYTES = 16 * 1024 * 1024
local NOT_DISPLAY = "is not for colours from 0 to 1"

---@type table<string, ColorTable>
local byKey = {}
---@type ColorTable[] the player's, by name
local own = {}
local list = nil

---The folder of the player's own tables, with its trailing slash.
---@return string
function ColorTables.folder()
    return Config.paths.files .. "looks/"
end

---@param size integer
---@param bytes ffi.cdata* size^3 RGBA entries
---@return Tex3D
local function volume(size, bytes)
    local tex = Tex3D.Create(size, size, size, TexFormat.RGBA8)
    tex:setDataBytes(Bytes.FromData(bytes, size * size * size * 4), PixelFormat.RGBA, DataFormat.U8)
    return tex
end

---@param data string
---@return ffi.cdata*|nil bytes
---@return integer|string size or the problem
local function readStrip(data)
    local w, h = PngReader.size(data)
    if not w then return nil, "is not a PNG" end
    if w < 2 or w > MAX_SIZE or h ~= w * w then
        return nil, string.format("is %d x %d, not a strip like 32 x 1024", w, h)
    end
    local bytes, problem = PngReader.decode(data)
    if not bytes then return nil, "is " .. problem end
    return bytes, w
end

---@param data string
---@return ffi.cdata*|nil bytes
---@return integer|string size or the problem
local function readCube(data)
    local size, bytes, n, count = nil, nil, 0, 0
    for line in data:gmatch("[^\r\n]+") do
        local r, g, b = line:match("^%s*([%d%.eE+-]+)%s+([%d%.eE+-]+)%s+([%d%.eE+-]+)%s*$")
        if r then
            r, g, b = tonumber(r), tonumber(g), tonumber(b)
            if not (bytes and r and g and b) or n >= count then return nil, "is damaged" end
            bytes[4 * n] = math.floor(Math.Clamp(r, 0, 1) * 255 + 0.5)
            bytes[4 * n + 1] = math.floor(Math.Clamp(g, 0, 1) * 255 + 0.5)
            bytes[4 * n + 2] = math.floor(Math.Clamp(b, 0, 1) * 255 + 0.5)
            bytes[4 * n + 3] = 255
            n = n + 1
        elseif line:match("^%s*LUT_1D_SIZE") then
            return nil, "has no 3D table"
        elseif line:match("^%s*LUT_3D_SIZE") then
            size = tonumber(line:match("LUT_3D_SIZE%s+(%d+)"))
            if not size or size < 2 or size > MAX_SIZE or bytes then
                return nil, string.format("has a size the game can't use (2 to %d)", MAX_SIZE)
            end
            count = size * size * size
            bytes = ffi.new("uint8_t[?]", count * 4)
        elseif line:match("^%s*DOMAIN_M") then
            local want = line:match("DOMAIN_MIN") and 0 or 1
            for v in line:gmatch("%s([%d%.eE+-]+)") do
                if tonumber(v) ~= want then return nil, NOT_DISPLAY end
            end
        elseif line:match("^%s*LUT_3D_INPUT_RANGE") then
            local from, to = line:match("LUT_3D_INPUT_RANGE%s+(%S+)%s+(%S+)")
            if tonumber(from) ~= 0 or tonumber(to) ~= 1 then return nil, NOT_DISPLAY end
        end
    end
    if not size then return nil, "is no .cube table" end
    if n ~= count then return nil, "is damaged" end
    return bytes, size
end

---What is in the file at `path`, read by the engine: on Windows `io.open` can't open a path with an accent in it.
---@param path string
---@return string|nil
local function read(path)
    local bytes = File.Exists(path) and File.ReadBytes(path) or nil
    if bytes == nil then return nil end -- (NULL, too)
    local size = bytes:getSize()
    if size > MAX_BYTES then return nil end
    local data = ffi.new("uint8_t[?]", size)
    bytes:read(data, size)
    return ffi.string(data, size)
end

---@param entry ColorTable
local function load(entry)
    local data = read(entry.path)
    local bytes, size
    if data then
        bytes, size = (entry.path:lower():match("%.cube$") and readCube or readStrip)(data)
    else
        size = "can't be read"
    end
    if bytes then
        entry.tex, entry.size = volume(size, bytes), size
    else
        entry.problem = size
        Log.Warn("Colour table %s %s", entry.path, size)
    end
end

---@param key string
---@param name string
---@param path string
---@return ColorTable
local function entryOf(key, name, path)
    local entry = byKey[key]
    if not entry then
        entry = { key = key, name = name, path = path, file = path:match("[^/]*$") }
        byKey[key] = entry
    end
    return entry
end

local identity = nil

---A table that changes nothing, for a pass that has to read one.
---@return Tex3D
---@return integer size
function ColorTables.identity()
    if not identity then
        local data = ffi.new("uint8_t[32]")
        for i = 0, 7 do
            data[4 * i], data[4 * i + 1], data[4 * i + 2], data[4 * i + 3] =
                (i % 2) * 255, (math.floor(i / 2) % 2) * 255, math.floor(i / 4) * 255, 255
        end
        identity = volume(2, data)
    end
    return identity, 2
end

---The key of a colour grade (Enums.ColorGrades) in the choice.
---@param mode string
---@return string
function ColorTables.gradeKey(mode)
    return GRADE .. mode
end

---The looks to choose from: the colour grades (`Config.render.photo.grades`), the game's tables
---(`Config.render.photo.tables`), then the player's. A grade is no table: the grade pass has it (filter/colorgrade),
---before the tone curve, and its entry's volume changes nothing.
---@return ColorTable[]
function ColorTables.list()
    if not list then
        list = {}
        for _, mode in ipairs(Config.render.photo.grades) do
            local entry = entryOf(ColorTables.gradeKey(mode), mode, "")
            entry.grade = mode
            entry.tex, entry.size = ColorTables.identity()
            list[#list + 1] = entry
        end
        for _, t in ipairs(Config.render.photo.tables) do
            list[#list + 1] = entryOf(t[1], t[2], "./res/lut/" .. t[1] .. ".png")
        end
        for _, entry in ipairs(own) do list[#list + 1] = entry end
    end
    return list
end

---Looks into the player's folder again, making it when it isn't there, and reads its files anew when they are next
---asked for.
function ColorTables.refresh()
    for _, entry in ipairs(own) do byKey[entry.key] = nil end
    own, list = {}, nil
    local folder = ColorTables.folder()
    local dir = Directory.Create(folder:sub(1, -2)) and Directory.Open(folder:sub(1, -2))
    local item = dir and dir:getNext()
    while item ~= nil do -- a C string; NULL after the last
        local file = ffi.string(item)
        local name = file:match("^([^%.].*)%.[Pp][Nn][Gg]$") or file:match("^([^%.].*)%.[Cc][Uu][Bb][Ee]$")
        if name then own[#own + 1] = entryOf(OWN .. file, name, folder .. file) end
        item = dir:getNext()
    end
    table.sort(own, function(a, b) return a.key:lower() < b.key:lower() end)
end

---Whether the choice holds the table `key`, and where in the list it is.
---@param key string
---@return integer|nil
function ColorTables.index(key)
    for i, entry in ipairs(ColorTables.list()) do
        if entry.key == key then return i end
    end
    return nil
end

---The table `key`, loaded now if it wasn't: one of the list, or any other of res/lut.
---@param key string
---@return ColorTable|nil nil when it can't be used
function ColorTables.get(key)
    local entry = byKey[key]
    if not entry then
        if key:sub(1, #OWN) == OWN then return nil end
        entry = entryOf(key, key, "./res/lut/" .. key .. ".png")
    end
    if not entry.tex and not entry.problem then load(entry) end
    return entry.tex and entry or nil
end

---Takes the table `key` out of the choice when it can't be used.
---@param key string
---@return ColorTable|nil it, when it was taken out
function ColorTables.drop(key)
    for i, entry in ipairs(ColorTables.list()) do
        if entry.key == key and entry.problem then
            table.remove(list, i)
            return entry
        end
    end
    return nil
end

---Loads the first `count` tables of the choice that aren't yet: a frame's share of them. Stops at one that can't be
---used, and takes it out of the choice.
---@param count integer
---@return ColorTable|nil broken that one
function ColorTables.loadSome(count)
    for _, entry in ipairs(ColorTables.list()) do
        if count <= 0 then return nil end
        if not entry.tex then
            load(entry)
            if entry.problem then return ColorTables.drop(entry.key) end
            count = count - 1
        end
    end
    return nil
end

return ColorTables
