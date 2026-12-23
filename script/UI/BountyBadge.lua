--- The bounty badge: the contract's tier insignia in its tier colour -- a
--- chevron for Petty, more chevrons, then a diamond, a star, a crown, and a
--- winged crown for Dreadnought (LineIcon `bounty1`..`bounty7`) -- set before
--- the name of a ship there is a bounty on wherever it is named: the overview,
--- the world's labels, its targeting reticle.
---
---     local tier = BountyBadge.of(entity)        -- the bounty's tier, or nil
---     if tier then BountyBadge.gui(14, tier) end  -- in an HmGui row
---     BountyBadge.draw(x, y, r, tier, alpha)      -- immediate, centred on x, y
local LineIcon = require("UI.HmGui.Components.LineIcon")
local BountyBoard = require("Modules.Economy.Managers.BountyBoard")

---@class (exact) BountyBadge
---@field of fun(entity: Entity|nil): integer|nil
---@field gui fun(size: number, tier: integer, alpha?: number)
---@field draw fun(x: number, y: number, r: number, tier: integer, alpha?: number)
local BountyBadge = {}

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
    LineIcon.draw(insignia(tier), size * 0.88, col, math.max(1.3, size / 8.5))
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
    LineIcon.drawAt(insignia(tier), x, y, r * 1.75, col, math.max(1.3, r / 4.2))
end

return BountyBadge
