-- The share of a period that timers started together are put off by, from an id, so the work of many
-- of them spreads over frames instead of landing in one. Design: doc/script/nav/navigation.md

---@class Stagger
local Stagger = {}

-- The golden ratio conjugate spreads consecutive ids evenly over the period, however many there are.
local STEP = 0.6180339887498949

---@param id integer
---@return number In [0, 1)
function Stagger.of(id)
    return (id * STEP) % 1
end

---When a thing that was due at `due` (now, or a little before) is due next: a period after it was due, so it keeps
---its own turn. (Counted from the step it was done in, all that came due during one long step would go on together
---for good.) One that has no turn yet (`due` nil), or missed a whole one, takes its id's, within a period from now.
---@param due number|nil
---@param now number
---@param period number
---@param id integer
---@return number
function Stagger.next(due, now, period, id)
    local at = due and due + period
    if at and at > now then return at end
    return now + period * (1 - Stagger.of(id))
end

return Stagger
