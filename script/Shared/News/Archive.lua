local NewsDefs = require("Shared.Definitions.NewsDefs")
local Documentary = require("Shared.News.Documentary")

-- Design: doc/script/news.md ("When a documentary comes")

---@class NewsPieceEntry A documentary the player can read
---@field kind string
---@field a integer
---@field b integer|nil
---@field arc string
---@field upTo integer The last event it knows
---@field turn integer How many of its kind were told before
---@field at number When it came (seconds of play)
---@field read boolean|nil

---The documentaries told so far: the last ones to read again, the older ones only to know that they were told.
---@class NewsArchive
---@overload fun(self: NewsArchive): NewsArchive class internal
---@overload fun(): NewsArchive class external
local NewsArchive = Class("NewsArchive", function(self)
    self:clear()
end)

function NewsArchive:clear()
    ---@type NewsPieceEntry[] The last one last
    self.pieces = {}
    ---@type { kind: string, a: integer, b: integer|nil, arc: string }[] Those before them
    self.older = {}
    ---@type table<string, integer> How many of each kind were told
    self.turns = {}
    self.nextAt = 0
end

---Whether the next documentary may come: some hours after the last, and not while one waits to be read.
---@param now number
---@return boolean
function NewsArchive:due(now)
    if now < self.nextAt then return false end
    for _, piece in ipairs(self.pieces) do
        if not piece.read then return false end
    end
    return true
end

---Finds the next documentary and takes it in. A long search: `pause` is called all through it.
---@param model CivModel
---@param now number
---@param liking (fun(subject: NewsSubject): number)|nil
---@param pause fun()|nil
---@return NewsPieceEntry|nil
function NewsArchive:search(model, now, liking, pause)
    local told, upTo = {}, #model.events
    for _, piece in ipairs(self.older) do told[#told + 1] = piece end
    for _, piece in ipairs(self.pieces) do told[#told + 1] = piece end
    local subject = Documentary.next(model, upTo, told, self.turns, { liking = liking, pause = pause })
    self.nextAt = now + NewsDefs.Documentary.everyS
    if not subject then return nil end
    local kind = subject.kind
    local piece = {
        kind = kind, a = subject.a, b = subject.b, arc = subject.arc, upTo = upTo, turn = self.turns[kind] or 0, at = now,
    }
    self.turns[kind] = piece.turn + 1
    self.pieces[#self.pieces + 1] = piece
    if #self.pieces > NewsDefs.Documentary.kept then
        local old = table.remove(self.pieces, 1)
        self.older[#self.older + 1] = { kind = old.kind, a = old.a, b = old.b, arc = old.arc }
    end
    return piece
end

---The text of a documentary: the same words each time, but for its last chapter, which reads the galaxy of today.
---@param model CivModel
---@param piece NewsPieceEntry
---@return NewsPiece
function NewsArchive:text(model, piece)
    return Documentary.write(model, piece, piece.upTo, piece.turn)
end

---@return table data
function NewsArchive:data()
    return { pieces = self.pieces, older = self.older, turns = self.turns, nextAt = self.nextAt }
end

---@param data table|nil
function NewsArchive:load(data)
    self:clear()
    if not data then return end
    self.pieces, self.older = data.pieces or {}, data.older or {}
    self.turns, self.nextAt = data.turns or {}, data.nextAt or 0
end

return NewsArchive
