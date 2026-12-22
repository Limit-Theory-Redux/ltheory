-- TODO : Don't be an ass, Josh.
local dir = './screenshot/'

---@param n integer
---@return string
local function getPath(n)
    local time = Time.GetLocal()
    local path = dir
    local ext = '.png'
    local month = time.month
    local day = time.dayOfMonth
    local nStr = n < 10 and ('0' .. n) or tostring(n)
    local monthStr = month < 10 and ('0' .. month) or tostring(month)
    local dayStr = day < 10 and ('0' .. day) or tostring(day)

    path = path .. time.year .. '-' .. monthStr .. '-' .. dayStr
    path = path .. ' ' .. nStr .. ext
    return path
end

local function screenshot()
    local self = Tex2D.ScreenCapture()
    Directory.Create(dir)
    if not File.IsDir(dir) then
        Log.Error('Failed to create screenshot directory <%s>', dir)
    end

    local n = 0
    local path = getPath(n)
    while File.Exists(path) do
        n = n + 1
        path = getPath(n)
    end
    self:save(path)
    Log.Info('Screenshot saved to <%s>', path)
end

return screenshot
