--- The bounty badge: a dark disc ringed in the contract's tier colour with
--- the tier's insignia in it -- a chevron for Petty, more chevrons, then a
--- diamond, a star, a crown, and a ringed crown for Dreadnought (LineIcon
--- `bounty1`..`bounty7`) -- set before the name of a ship there is a bounty
--- on wherever it is named: the overview, the world's labels, its targeting
--- reticle.
---
---     local tier = BountyBadge.of(entity)        -- the bounty's tier, or nil
---     if tier then BountyBadge.gui(14, tier) end  -- in an HmGui row
---     BountyBadge.draw(x, y, r, tier, alpha)      -- immediate, centred on x, y
local DrawEx = require("UI.DrawEx")
local LineIcon = require("UI.HmGui.Components.LineIcon")
local BountyBoard = require("Modules.Economy.Managers.BountyBoard")

---@class BountyBadge
local BountyBadge = {}

local INK = { 0.04, 0.05, 0.07 }
local TIERS = 7

--- The tier of the bounty on `entity`, or nil when there is none.
---@param entity Entity|nil
---@return integer|nil
function BountyBadge.of(entity)
    if not entity then return nil end
    for _, c in ipairs(BountyBoard.contracts) do
        local r = c.record
        if r and r.entity and not r.dead and r.entity.id == entity.id then
            return c.tier or 1
        end
    end
    return nil
end

---@param tier integer
---@return string
local function insignia(tier)
    return "bounty" .. math.max(1, math.min(TIERS, tier))
end

--- The badge as an HmGui widget `size` across, its centre on the row's.
---@param size number
---@param tier integer
---@param alpha number|nil
function BountyBadge.gui(size, tier, alpha)
    local a = alpha or 1
    local c = BountyBoard.tierColor(tier)
    local col = Color(c[1], c[2], c[3], a)
    Gui:beginStackContainer()
    Gui:setFixedSize(size, size)
    Gui:setAlignment(AlignHorizontal.Left, AlignVertical.Center)
    Gui:setChildrenAlignment(AlignHorizontal.Center, AlignVertical.Center)
    Gui:circle(Color(INK[1], INK[2], INK[3], 0.9 * a), false)
    Gui:arc(col, math.max(1, size / 14), 0, 360)
    Gui:setFixedSize(size, size)
    LineIcon.draw(insignia(tier), size * 0.78, col, math.max(1.25, size / 9))
    Gui:endContainer()
end

--- The badge drawn straight to the screen, centred on (x, y), `r` pixels
--- from its centre to its edge.
---@param x number
---@param y number
---@param r number
---@param tier integer
---@param alpha number|nil
function BountyBadge.draw(x, y, r, tier, alpha)
    local a = alpha or 1
    local c = BountyBoard.tierColor(tier)
    local col = Color(c[1], c[2], c[3], a)
    local ink = Color(INK[1], INK[2], INK[3], 0.9 * a)
    local n = math.max(12, math.min(28, math.floor(r * 2.5)))
    local px, py = x + r, y
    for i = 1, n do
        local ang = i / n * math.pi * 2
        local nx, ny = x + math.cos(ang) * r, y + math.sin(ang) * r
        DrawEx.SimpleTri(x, y, px, py, nx, ny, ink)
        DrawEx.SimpleLine(px, py, nx, ny, col, math.max(1, r / 7))
        px, py = nx, ny
    end
    LineIcon.drawAt(insignia(tier), x, y, r * 1.56, col, math.max(1.25, r / 4.5))
end

return BountyBadge
