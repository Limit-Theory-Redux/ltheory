-- Where photo mode's pictures go, and how much room they may take: `GameState.render.photoSpace` GB, set in photo
-- mode's panel. The player's own pictures are never deleted: once they fill that room no more are saved. Pictures of
-- what a photo commission asks for have a folder of their own, and the oldest of them make room for new ones.
local PhotoFolder = {}

local GB = 1e9
local CONTRACTS = "contracts/"

---@class PhotoFile
---@field path string
---@field name string Starts with its date: by name is by age
---@field size number Bytes

---@type PhotoFile[]
local own, contracts = {}, {}

---@param folder string With its closing slash
---@return PhotoFile[] pictures Photo mode's own, the oldest first; none if the folder isn't there
local function picturesIn(folder)
    local list = {}
    local dir = File.IsDir(folder) and Directory.Open(folder:sub(1, -2)) or nil
    local item = dir and dir:getNext()
    while item ~= nil do -- a C string; NULL after the last
        local name = ffi.string(item)
        if name:match("^photo .+%.webp$") or name:match("^photo .+%.png$") then
            local size = File.Size(folder .. name)
            if size ~= nil then list[#list + 1] = { path = folder .. name, name = name, size = tonumber(size[0]) } end
        end
        item = dir:getNext()
    end
    table.sort(list, function(a, b) return a.name < b.name end)
    return list
end

---@param list PhotoFile[]
---@return number bytes
local function sizeOf(list)
    local sum = 0
    for _, file in ipairs(list) do sum = sum + file.size end
    return sum
end

---Looks into the folders again.
function PhotoFolder.refresh()
    local dir = Config.render.photo.shotDir
    own, contracts = picturesIn(dir), picturesIn(dir .. CONTRACTS)
end

---@return number bytes All pictures', as last looked at
function PhotoFolder.used() return sizeOf(own) + sizeOf(contracts) end

---@return integer pictures
function PhotoFolder.count() return #own + #contracts end

---@return number bytes
function PhotoFolder.limit() return GameState.render.photoSpace * GB end

---Whether the player's own pictures leave room for another. The one that fills it may go over the limit.
---@return boolean
function PhotoFolder.hasRoom() return sizeOf(own) < PhotoFolder.limit() end

---A new picture's file, its folder made.
---@param forContract boolean It shows what a photo commission asks for
---@return string path
function PhotoFolder.newPath(forContract)
    local dir = Config.render.photo.shotDir .. (forContract and CONTRACTS or "")
    -- Directory.Create makes one folder, not the ones it is in.
    for at in dir:gmatch("()/") do
        local folder = dir:sub(1, at - 1)
        if not File.IsDir(folder) then Directory.Create(folder) end
    end
    local t = Time.GetLocal()
    local stamp = string.format("%04d-%02d-%02d %02d-%02d-%02d",
        t.year, t.month, t.dayOfMonth, t.hour, t.minute, t.second)
    local path = string.format("%sphoto %s.webp", dir, stamp)
    local n = 1
    while File.Exists(path) do
        n = n + 1
        path = string.format("%sphoto %s (%d).webp", dir, stamp, n)
    end
    return path
end

---Deletes the oldest commissions' pictures until all fit the limit.
---@param saved string The picture just saved, which stays
---@return integer deleted
function PhotoFolder.trim(saved)
    PhotoFolder.refresh()
    local over, deleted = PhotoFolder.used() - PhotoFolder.limit(), 0
    for _, file in ipairs(contracts) do
        if over <= 0 then break end
        if file.path ~= saved and os.remove(file.path) then
            over, deleted = over - file.size, deleted + 1
        end
    end
    if deleted > 0 then PhotoFolder.refresh() end
    return deleted
end

---A size in words: "850 MB", "1.2 GB".
---@param bytes number
---@return string
function PhotoFolder.sizeText(bytes)
    if bytes >= GB then return (string.format("%.2f", bytes / GB):gsub("%.?0+$", "")) .. " GB" end
    return string.format("%.0f MB", bytes / 1e6)
end

return PhotoFolder
