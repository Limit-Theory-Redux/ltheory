local StoryDefs = require("Shared.Definitions.StoryDefs")

-- Design: doc/script/story.md ("The recording")

---How the galaxy's map changed while the player played: who holds a system, its stations, the wars, and which system
---the player is in. Only changes are kept, each with the value from before it, so the map of any moment follows from
---today's (`StoryFilm`) and a quiet hour costs nothing. Plain data.
---@class PlayRecorder
---@field changes PlayChange[] The oldest first
---@overload fun(self: PlayRecorder): PlayRecorder class internal
---@overload fun(): PlayRecorder class external
local PlayRecorder = Class("PlayRecorder", function(self)
    self.changes = {}
    ---@type { model: CivModel, owners: integer[], stations: integer[], wars: table<number, true>, here: integer }|nil The
    ---map at the last look
    self.last = nil
end)

---@class PlayChange Kept as an array: { at, what, id, old }
---@field [1] number Seconds of play
---@field [2] integer A `PlayRecorder.What`
---@field [3] integer The system, the pair at war (`CivModel.pairKey`), or 0
---@field [4] integer What it was before

PlayRecorder.What = { Owner = 1, Stations = 2, War = 3, Here = 4 }
local What = PlayRecorder.What

---The map now, in the recorder's terms.
---@param model CivModel
---@param here integer The system the player is in
---@return integer[] owners, integer[] stations, table<number, true> wars, integer here
function PlayRecorder.now(model, here)
    local owners, stations, wars = {}, {}, {}
    for i, s in ipairs(model.systems) do
        owners[i], stations[i] = s.owner or 0, math.floor(s.stations or 0)
    end
    for key in pairs(model.activeWars) do wars[key] = true end
    return owners, stations, wars, here
end

---Writes down what is not as it was at the last look; the first look of a game only remembers.
---@param model CivModel
---@param here integer The system the player is in
---@param now number Seconds of play
function PlayRecorder:look(model, here, now)
    local last = self.last
    if not last or last.model ~= model then
        local owners, stations, wars = PlayRecorder.now(model, here)
        self.last = { model = model, owners = owners, stations = stations, wars = wars, here = here }
        return
    end
    local changes, at = self.changes, math.floor(now)
    local function put(what, id, old) changes[#changes + 1] = { at, what, id, old } end
    if last.here ~= here then
        put(What.Here, 0, last.here)
        last.here = here
    end
    local owners, stations = last.owners, last.stations
    for i, s in ipairs(model.systems) do
        local owner, count = s.owner or 0, math.floor(s.stations or 0)
        if owner ~= owners[i] then
            put(What.Owner, i, owners[i] or 0)
            owners[i] = owner
        end
        if count ~= stations[i] then
            put(What.Stations, i, stations[i] or 0)
            stations[i] = count
        end
    end
    -- In the pairs' order: the same play makes the same recording.
    local turned = {}
    for key in pairs(model.activeWars) do if not last.wars[key] then turned[#turned + 1] = key end end
    for key in pairs(last.wars) do if not model.activeWars[key] then turned[#turned + 1] = key end end
    table.sort(turned)
    for _, key in ipairs(turned) do
        local was = last.wars[key]
        put(What.War, key, was and 1 or 0)
        last.wars[key] = not was or nil
    end
    if #changes > StoryDefs.Changes then self:makeRoom() end
end

---Drops the oldest changes: those of stations first, and any when that is not enough.
function PlayRecorder:makeRoom()
    local over = #self.changes - math.floor(StoryDefs.Changes * StoryDefs.Room)
    for _, only in ipairs({ What.Stations, false }) do
        local kept = {}
        for _, change in ipairs(self.changes) do
            if over > 0 and (not only or change[2] == only) then over = over - 1 else kept[#kept + 1] = change end
        end
        self.changes = kept
    end
end

---What a save keeps.
---@return table
function PlayRecorder:data() return { changes = self.changes } end

---@param data table
function PlayRecorder:load(data)
    self.changes, self.last = {}, nil
    for _, c in ipairs(type(data.changes) == "table" and data.changes or {}) do
        local whole = type(c) == "table"
        for i = 1, 4 do whole = whole and type(c[i]) == "number" end
        if whole then self.changes[#self.changes + 1] = { c[1], c[2], c[3], c[4] } end
    end
end

return PlayRecorder
