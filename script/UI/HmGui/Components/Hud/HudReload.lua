-- Lua hot reloading's part for the HUD (doc/script/hot-reload.md): an element is made once, so a size its
-- constructor gives it, or its default place, wouldn't change with a saved edit. This makes an element again in
-- place: the table its views hold stays, and reads and writes go to the new one. A default place that moved is
-- moved in the HUD profile too, for every item that still sits at the old one; a place the player chose stays.
-- Loaded only while hot reloading is on.

local LuaReload = require("Core.Reload.LuaReload")

local HudReload = {}

---@class HudReloadRecord
---@field id string
---@field args table|nil as given to `HudElement.create`

---@type table<table, HudReloadRecord>
local made = setmetatable({}, { __mode = "k" })
---@type table<string, HudPlace> The default places, as of the last reload
local homes = {}
local remaking = false

---The module, which requires this one.
local function elements()
    return require("UI.HmGui.Components.Hud.HudElement")
end

---Keeps how `HudElement.create` made an element.
---@param new table
---@param id string
---@param args table|nil
function HudReload.track(new, id, args)
    if remaking then return end
    made[new] = { id = id, args = args }
    homes[id] = homes[id] or elements().defaultPlace(elements().declaration(id))
end

---Makes `old` again: its table stands for the new one from now on.
---@param old table
---@param record HudReloadRecord
---@return boolean ok
---@return string|nil err
local function remake(old, record)
    remaking = true
    local ok, new = pcall(elements().create, record.id, record.args)
    remaking = false
    if not ok then return false, tostring(new) end
    new.shown = old.shown
    setmetatable(old, nil)
    for key in pairs(old) do old[key] = nil end
    setmetatable(old, { __index = new, __newindex = new })
    return true
end

local function samePlace(a, b)
    return a.anchor == b.anchor and a.x == b.x and a.y == b.y
end

---@param reports table<string, ReloadReport> by path
local function onReload(reports)
    local moved, again, any = {}, {}, false
    for id, home in pairs(homes) do
        local declaration = elements().declaration(id)
        local now = declaration and elements().defaultPlace(declaration)
        if now and not samePlace(home, now) then moved[id], any = { from = home, to = now }, true end
        homes[id] = now or home
    end
    for old, record in pairs(made) do
        local declaration = elements().declaration(record.id)
        local source = declaration and debug.getinfo(declaration.new, "S").source:gsub("^@", "")
        local report = source and reports[source]
        -- A changed value of the file can be one that the constructor takes; what only draws goes in by itself.
        local newInside = report and (#report.changed > 0 or report.makers[declaration.new])
        if declaration and (moved[record.id] or newInside) then again[old] = report or false end
    end
    local told = {}
    for old, report in pairs(again) do
        local record = made[old]
        local ok, err = remake(old, record)
        any = true
        if report then
            local maker = elements().declaration(record.id).new
            report.makers[maker], report.remade[maker] = nil, ok or nil
        end
        if not told[record.id] then
            told[record.id] = true
            if ok then
                Log.Info("RELOAD hud element=%s made again%s", record.id,
                    moved[record.id] and " at its new place" or "")
            else
                Log.Warn("RELOAD hud element=%s can't be made again, the old one stays: %s", record.id, err)
            end
        end
    end
    if any then require("UI.HmGui.Components.Hud.HudProfile").defaultsMoved(moved) end
end

LuaReload.listeners.hud = onReload

return HudReload
