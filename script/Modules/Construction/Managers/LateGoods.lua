local ConstructionConfig = require("Config.Economy.ConstructionConfig")

-- Design: doc/script/construction.md, "Late goods"

---What a site bids more for goods that keep it waiting (`ConstructionConfig.late`): a good made in the system that
---hasn't come for a while, or that is among the last ones missing. The last few units make a load too small to pay
---a hauler's trip, so a part of the extra is a sum a trip, shared over what is missing.
---@class LateGoods
local LateGoods = {}

---The most a site ever pays over its usual bids for a good, however long it waits and in however many loads it comes.
---@param price number The usual bid
---@param count integer Units the building takes
---@return number
function LateGoods.most(price, count)
    local late = ConstructionConfig.late
    return late.share * price * count + late.trip
end

---Counts a good's wait: what came since the last look starts it anew, and each `afterS` of it, `endAfterS` near the
---end, is a step, up to `steps`. Near the end it has one at once. A step stays once taken: a hauler on its way finds
---the bid it set out for.
---@param g ConstructionGoods The site's own entry
---@param missing integer
---@param nearEnd boolean
---@param now number
function LateGoods.wait(g, missing, nearEnd, now)
    local late = ConstructionConfig.late
    local came = (g.missing or missing) - missing
    if came > 0 then g.tripPaid = (g.tripPaid or 0) + came * (g.tripEach or 0) end
    if came > 0 or not g.since then g.since = now end
    g.missing = missing
    local steps = g.steps or 0
    if nearEnd and steps == 0 then
        steps, g.since = 1, now
    elseif steps < late.steps and now - g.since >= (nearEnd and late.endAfterS or late.afterS) then
        steps, g.since = steps + 1, now
    end
    g.steps = steps
end

---What to bid over the usual price for each unit missing, out of credits nothing else needs.
---@param g ConstructionGoods The site's own entry, its wait counted (`wait`)
---@param price number The usual bid
---@param spare number The credits left once every good the site misses is paid at its usual price
---@return integer extra
function LateGoods.extra(g, price, spare)
    local late = ConstructionConfig.late
    g.tripEach = 0
    if (g.steps or 0) == 0 or g.missing <= 0 then return 0 end
    local part = g.steps / late.steps
    local each = math.max(0, part * late.trip - (g.tripPaid or 0)) / g.missing
    local extra = math.floor(math.min(part * late.share * price + each, math.max(0, spare) / g.missing))
    g.tripEach = math.min(each, extra)
    return extra
end

return LateGoods
