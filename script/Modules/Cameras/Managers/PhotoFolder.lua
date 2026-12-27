-- Where photo mode's pictures go, and how much room they may take together: `GameState.render.photoSpace` GB, set in
-- photo mode's panel. No picture is ever deleted: once they fill that room no more are saved.
local PhotoFolder = {}

local GB = 1e9

-- Bytes and number of photo mode's pictures, as last looked at.
local used, count = 0, 0

---Looks into the folder again.
function PhotoFolder.refresh()
    used, count = 0, 0
    local folder = Config.render.photo.shotDir
    local dir = File.IsDir(folder) and Directory.Open(folder:sub(1, -2)) or nil
    local item = dir and dir:getNext()
    while item ~= nil do -- a C string; NULL after the last
        local name = ffi.string(item)
        if name:match("^photo .+%.webp$") or name:match("^photo .+%.png$") then
            local size = File.Size(folder .. name)
            if size ~= nil then used, count = used + tonumber(size[0]), count + 1 end
        end
        item = dir:getNext()
    end
end

---@return number bytes
function PhotoFolder.used() return used end

---@return integer pictures
function PhotoFolder.count() return count end

---@return number bytes
function PhotoFolder.limit() return GameState.render.photoSpace * GB end

---Whether another picture may be saved. The one that fills the room may go over the limit.
---@return boolean
function PhotoFolder.hasRoom() return used < PhotoFolder.limit() end

---A new picture's file, its folder made.
---@return string path
function PhotoFolder.newPath()
    local dir = Config.render.photo.shotDir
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

---A size in words: "850 MB", "1.25 GB".
---@param bytes number
---@return string
function PhotoFolder.sizeText(bytes)
    if bytes >= GB then return (string.format("%.2f", bytes / GB):gsub("%.?0+$", "")) .. " GB" end
    return string.format("%.0f MB", bytes / 1e6)
end

return PhotoFolder
