-- The docked screens' cache of slow reads: lists that walk the economy (stations, bids, agents,
-- projects) and checks built from them. A screen asks for a value by key each frame; the cache keeps
-- it for `REFRESH_S`, as `DockedScreen` keeps the market's rows. It also empties the frame after any
-- click, so what the player just changed shows at once. Values may name entities destroyed since;
-- the screens read those as gone (`Entity:get` gives nil).
--
-- Design: doc/script/docked-screens.md

local Style = require("UI.HmGui.Views.Gameplay.Docked.Style")

---@class DockedCache
local DockedCache = {}

local REFRESH_S = 0.25

---@type table<string, table> The values by key, each packed (`{ n = count, ... }`) so nil is kept too
local entries = {}
local age = 0
local clicked = false

local function pack(...) return { n = select("#", ...), ... } end

---Empties the cache: the next read of each key computes it again.
function DockedCache.clear()
    entries = {}
    age = 0
end

---Ages the cache by a frame; called once per frame by `DockedScreen`, before the screens draw. It
---empties every `REFRESH_S`, and the frame after a click (the click acts while the screens draw).
---@param dt number
function DockedCache.tick(dt)
    age = age + dt
    if clicked or age >= REFRESH_S then DockedCache.clear() end
    clicked = Style.pressed()
end

---The value under `key`, from `compute(...)` the first time it is asked for since the cache emptied.
---Put every argument that changes the value into `key`.
---@param key string
---@param compute function
---@param ... any passed to `compute`
---@return any ...
function DockedCache.get(key, compute, ...)
    local entry = entries[key]
    if not entry then
        entry = pack(compute(...))
        entries[key] = entry
    end
    return unpack(entry, 1, entry.n)
end

return DockedCache
