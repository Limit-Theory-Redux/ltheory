--- The bounty badge: a small disc in the contract's tier colour with a dark
--- "B" in it, set before the name of a ship there is a bounty on wherever it
--- is named -- the overview, the world's labels, its targeting reticle --
--- instead of the word "Bounty".
---
---     local c = BountyBadge.of(entity)        -- the tier colour, or nil
---     if c then BountyBadge.gui(14, c) end     -- in an HmGui row
---     BountyBadge.draw(x, y, r, c, alpha)      -- immediate, centred on x, y
local DrawEx = require("UI.DrawEx")
local BountyBoard = require("Modules.Economy.Managers.BountyBoard")

---@class BountyBadge
local BountyBadge = {}

local FONT = "RobotoBold"
local INK = { 0.06, 0.06, 0.07 }

--- The tier colour of the bounty on `entity`, or nil when there is none.
---@param entity Entity|nil
---@return number[]|nil
function BountyBadge.of(entity)
    if not entity then return nil end
    for _, c in ipairs(BountyBoard.contracts) do
        local r = c.record
        if r and r.entity and not r.dead and r.entity.id == entity.id then
            return BountyBoard.tierColor(c.tier)
        end
    end
    return nil
end

--- The badge as an HmGui widget `size` across, its centre on the row's.
---@param size number
---@param color number[]
---@param alpha number|nil
function BountyBadge.gui(size, color, alpha)
    local a = alpha or 1
    Gui:beginStackContainer()
    Gui:setFixedSize(size, size)
    Gui:setAlignment(AlignHorizontal.Left, AlignVertical.Center)
    Gui:setChildrenAlignment(AlignHorizontal.Center, AlignVertical.Center)
    Gui:circle(Color(color[1], color[2], color[3], a), false)
    Gui:text("B", Cache.Font(FONT, math.max(7, math.floor(size * 0.68 + 0.5))), Color(INK[1], INK[2], INK[3], a))
    Gui:setAlignment(AlignHorizontal.Center, AlignVertical.Center)
    Gui:endContainer()
end

--- The badge drawn straight to the screen, centred on (x, y), `r` pixels
--- from its centre to its edge.
---@param x number
---@param y number
---@param r number
---@param color number[]
---@param alpha number|nil
function BountyBadge.draw(x, y, r, color, alpha)
    local a = alpha or 1
    local c = Color(color[1], color[2], color[3], a)
    local n = math.max(12, math.min(28, math.floor(r * 2.5)))
    local px, py = x + r, y
    for i = 1, n do
        local ang = i / n * math.pi * 2
        local nx, ny = x + math.cos(ang) * r, y + math.sin(ang) * r
        DrawEx.SimpleTri(x, y, px, py, nx, ny, c)
        px, py = nx, ny
    end
    local size = math.max(7, math.floor(r * 1.36 + 0.5))
    DrawEx.TextAlpha(FONT, "B", size, x - r, y - r, 2 * r, 2 * r, INK[1], INK[2], INK[3], a, 0.5, 0.5)
end

return BountyBadge
