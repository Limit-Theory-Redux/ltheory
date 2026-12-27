local CameraActions = require("Input.ActionBindings.CameraActions")
local ControlsHelp = require("Input.ControlsHelp")
local PhotoActions = require("Input.ActionBindings.PhotoActions")

-- Design: doc/script/missions.md

---What a photo commission's live check (`PhotoMissions.aim`) tells the player: the list of what the picture
---needs, the one thing to do next, and what would make a picture that passes pay more.
---@class PhotoAdvice
local PhotoAdvice = {}

-- A share from which more of it is not worth a word.
local GOOD = 0.95
-- Scores this close are the same picture's.
local SAME = 0.005

---A binding's first keys, as Settings > Controls names them.
---@param binding ActionBinding
---@return string
local function key(binding)
    return ControlsHelp.keysOf(binding):match("^[^,]+") or "?"
end

---@param share number
---@return string
local function percent(share)
    local p = share * 100
    if p > 0 and p < 0.1 then return "under 0.1%" end
    return string.format(p < 10 and p ~= math.floor(p) and "%.1f%%" or "%.0f%%", p)
end

---@param n number
---@return string
local function count(n) return string.format("%d", n) end

-- Each check's line, and how its value reads.
local CHECKS = {
    outside = { "You are outside it" },
    frame = { "In the frame" },
    size = { "Large in the picture", percent },
    clear = { "Nothing in front of it", percent },
    light = { "Its sunlit side", percent },
    ships = { "Ships in the frame", count },
    wide = { "Ships larger than dots", count },
    shown = { "Ships in sight", count },
}

---@class PhotoAdviceRow
---@field label string
---@field ok boolean|nil nil while it can't be told
---@field value string|nil What the picture has, and while that is too little what it needs

---The checks of a verdict as the player reads them, in the order they decide.
---@param verdict PhotoVerdict
---@return PhotoAdviceRow[]
function PhotoAdvice.rows(verdict)
    local rows = {}
    for i, check in ipairs(verdict.checks or {}) do
        local line = CHECKS[check.id]
        local value
        if line[2] and check.ok ~= nil then
            value = line[2](check.value)
            if not check.ok then value = value .. " / " .. line[2](check.need) end
        end
        rows[i] = { label = line[1], ok = check.ok, value = value }
    end
    return rows
end

-- What to do about each problem a verdict names.
local STEPS = {
    gone = function() return "It is not here any more." end,
    noStorm = function() return "There is no storm strong enough now. Come back when one has built up." end,
    noBattle = function(def)
        return string.format("Nobody is fighting now. Find %d or more ships that fire at each other.", def.minShips)
    end,
    inside = function() return "Fly out of it, then look back." end,
    frame = function()
        return string.format("Turn the camera to it (%s): follow the arrow.",
            key(CameraActions.MouseCapture):lower())
    end,
    cut = function() return "The frame cuts most of it off. Turn to it, or go further off." end,
    size = function()
        return string.format("It is too small. Fly closer, or zoom in with the %s.", key(PhotoActions.Fov):lower())
    end,
    clear = function() return "Something is in front of it. Move until you see all of it." end,
    light = function(_, verdict)
        if verdict.eclipsed then return "Another world shades it. Come back when it is out of that shadow." end
        return "You see its dark side. Fly round it, to the side its star lights."
    end,
    fewShips = function() return "Take in more of the battle: turn to it, go further off or zoom out." end,
    tinyShips = function()
        return string.format("Its ships are too small. Fly closer, or zoom in with the %s.",
            key(PhotoActions.Fov):lower())
    end,
    hiddenShips = function() return "Move until more of its ships are in sight." end,
}

---The one thing to do next.
---@param aim PhotoAim
---@return string
function PhotoAdvice.step(aim)
    local verdict = aim.verdict
    if not verdict.ok then return STEPS[verdict.problem](aim.def, verdict) end
    if aim.kept and verdict.score <= aim.kept.score + SAME then
        return verdict.score >= aim.kept.score - SAME and "You have a picture as good as this one."
            or "It passes, but the one you have is better."
    end
    return string.format("Press %s to take it for the contract, or %s to save a file too.",
        key(PhotoActions.ContractShot), key(PhotoActions.HiResShot))
end

---What would make a passing picture pay more: the weakest thing about it. Nil for one that does not pass, or
---that has nothing left to gain.
---@param aim PhotoAim
---@return string|nil
function PhotoAdvice.better(aim)
    local verdict = aim.verdict
    if not verdict.ok then return nil end
    local size = math.min(1, verdict.fill / aim.def.goodFill)
    local least = math.min(size, verdict.clear, verdict.light)
    if least >= GOOD then return nil end
    if least == size then return "Larger in the picture, it pays more." end
    if least == verdict.light then return "With more of its sunlit side, it pays more." end
    return "With less in front of it, it pays more."
end

return PhotoAdvice
