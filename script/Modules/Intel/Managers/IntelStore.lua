local IntelDefs = require("Shared.Definitions.IntelDefs")

-- Design: doc/script/intel.md

---The pieces of intel the player holds. A piece is plain data and names everything it is about by name: the
---ships, factions and wrecks of a system are other entities after a load or a return to it.
---@class IntelStore
---@overload fun(self: IntelStore): IntelStore class internal
---@overload fun(): IntelStore class external
local IntelStore = Class("IntelStore", function(self)
    self:clear()
end)

---@class IntelPiece
---@field id integer
---@field key string What it is about, for good: the same loss or sighting is one piece
---@field who string|nil Of ships seen: who they are, the same each time they are seen
---@field what IntelWhat
---@field how IntelHow
---@field name string The ship lost, the station; the faction of a fleet; a battle's two sides
---@field faction string|nil Whose ship, fleet or station it is; a battle's first side
---@field other string|nil Who killed the ship (its faction); a battle's other side
---@field otherName string|nil The ship that killed it
---@field kind string|nil The lost ship's `ShipKindDefs` key
---@field job string|nil What the lost ship was doing, in words
---@field ships integer|nil Warships seen
---@field system integer|nil The galaxy's system it happened in
---@field place string|nil What it happened near
---@field passing integer|nil The wormhole it tells of (`PassingWormhole.id`)
---@field at number When it happened (`MarketplaceSystem:now()`)
---@field worth number What it is worth before anyone's interest in it
---@field fee number What decrypting it costs
---@field locked boolean Encrypted: only whose ship it was can be told
---@field story string|nil The last entry of a log from the history: it does not grow old

local function now()
    return require("Modules.Economy.Systems.MarketplaceSystem"):now()
end

---Forgets everything (the game ended).
function IntelStore:clear()
    ---@type IntelPiece[] The latest learned last
    self.pieces = {}
    ---@type table<string, table<string, boolean>> By a piece's key, the factions it was sold to, by name: kept
    ---when the piece goes, so the same loss learned again does not sell to them again
    self.sold = {}
    self.lastId = 0
end

---The share of its value a piece still has: it halves with the time since it happened.
---@param piece IntelPiece
---@return number 0..1
function IntelStore:freshness(piece)
    if piece.story then return 1 end
    return 0.5 ^ (math.max(0, now() - piece.at) / IntelDefs.HalfLifeS[piece.what])
end

---What a station found is kept by: names repeat from system to system, so with its system's.
---@param system integer|nil
---@param name string
---@return string
function IntelStore.stationKey(system, name)
    return string.format("station %s %s", tostring(system), name)
end

---@param key string
---@return IntelPiece|nil
function IntelStore:find(key)
    for _, piece in ipairs(self.pieces) do
        if piece.key == key then return piece end
    end
    return nil
end

---Whether a piece, or the one of a key, was sold to anyone.
---@param piece IntelPiece|{ key: string }
---@return boolean
function IntelStore:isSold(piece)
    return self.sold[piece.key] ~= nil
end

---@param piece IntelPiece
---@param faction string Its name
---@return boolean
function IntelStore:isSoldTo(piece, faction)
    local sold = self.sold[piece.key]
    return sold ~= nil and sold[faction] == true
end

---How many factions a piece was sold to.
---@param piece IntelPiece
---@return integer
function IntelStore:timesSold(piece)
    local count = 0
    for _ in pairs(self.sold[piece.key] or {}) do count = count + 1 end
    return count
end

---@param piece IntelPiece
---@param faction string Its name
function IntelStore:markSold(piece, faction)
    self.sold[piece.key] = self.sold[piece.key] or {}
    self.sold[piece.key][faction] = true
end

---Keeps a piece. One about the same thing takes its place when it is the better source (a black box after
---the log read in passing), and is left alone otherwise.
---@param piece IntelPiece
---@return IntelPiece|nil kept Nil when the player knew it already
function IntelStore:add(piece)
    local known = self:find(piece.key)
    if known then
        if IntelDefs.Rarity[piece.how] <= IntelDefs.Rarity[known.how] then return nil end
        self:remove(known)
    end
    self.lastId = self.lastId + 1
    piece.id, piece.locked = self.lastId, piece.locked == true
    self.pieces[#self.pieces + 1] = piece
    self:trim()
    Log.Info("[Intel] %s of %s learned (%s%s)", piece.what, piece.name, piece.how, piece.locked and ", encrypted" or "")
    return piece
end

---@param piece IntelPiece
function IntelStore:remove(piece)
    for i, other in ipairs(self.pieces) do
        if other == piece then
            table.remove(self.pieces, i)
            -- Ships seen at a time are not learned again.
            if piece.who then self.sold[piece.key] = nil end
            return
        end
    end
end

---Forgets the sightings that are old news, and what was sold and is worth no more.
function IntelStore:update()
    for i = #self.pieces, 1, -1 do
        local piece = self.pieces[i]
        if (piece.how == "sighting" or self:isSold(piece)) and self:freshness(piece) < IntelDefs.Forgotten then
            self:remove(piece)
        end
    end
end

---Past the most kept, those sold go first, then those that have lost the most, the oldest of equals first.
---Ships sold and still in sight stay (`Sighting.renewS`): seen again they would be a new piece.
function IntelStore:trim()
    while #self.pieces > IntelDefs.Kept do
        local worst, worstScore
        for _, piece in ipairs(self.pieces) do
            local sold, sight = self:isSold(piece), IntelDefs.Sighting.renewS
            local score = piece.worth * self:freshness(piece) - (sold and 1e9 or 0)
            if not (sold and piece.who and now() - piece.at < sight) and (not worstScore or score < worstScore) then
                worst, worstScore = piece, score
            end
        end
        if not worst then return end
        self:remove(worst)
    end
end

-- Saving ----------------------------------------------------------------------------------------------

---@return table
function IntelStore:data()
    return { lastId = self.lastId, pieces = self.pieces, sold = self.sold }
end

---@param data table (`IntelStore:data`)
function IntelStore:load(data)
    self:clear()
    self.lastId, self.sold = data.lastId or 0, data.sold or {}
    for _, piece in ipairs(data.pieces or {}) do
        -- One about something this build does not know could be neither priced nor shown.
        if IntelDefs.HalfLifeS[piece.what] and IntelDefs.Rarity[piece.how] then
            -- A station's piece kept by its name alone takes its system into the key, with its sales.
            if piece.what == "station" and piece.system and piece.key == "station " .. piece.name then
                local key = IntelStore.stationKey(piece.system, piece.name)
                self.sold[key], self.sold[piece.key] = self.sold[piece.key], nil
                piece.key = key
            end
            self.pieces[#self.pieces + 1] = piece
        end
    end
end

return IntelStore()
