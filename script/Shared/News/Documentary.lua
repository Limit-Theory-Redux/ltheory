local Find = require("Shared.News.Documentary.Find")
local Teller = require("Shared.News.Documentary.Teller")

-- Design: doc/script/news.md ("Documentaries")

---Longer pieces about the past: a quarrel, a realm that is gone, a life, a place. A piece is made from the history
---alone, in chapters; only its last chapter reads the galaxy as it is today. It is never saved as text: its subject,
---the last event it knows and its turn give the same words again.
---@class NewsPiece
---@field title string
---@field open string
---@field chapters NewsChapter[]
---@field place integer|nil The system to show for it
---@field realms integer[]
---@field words integer

local Documentary = {}

local TELL = {
    feud = require("Shared.News.Documentary.Feud"),
    place = require("Shared.News.Documentary.Place"),
    realm = require("Shared.News.Documentary.Realm"),
    life = require("Shared.News.Documentary.Life"),
}
local WORDINGS = {
    feud = require("Shared.News.Documentary.Wordings.Feud"),
    place = require("Shared.News.Documentary.Wordings.Place"),
    realm = require("Shared.News.Documentary.Wordings.Realm"),
    life = require("Shared.News.Documentary.Wordings.Life"),
}

-- How many subjects of each kind the choice looks at, and the fewest words that make a documentary.
local SUBJECTS, FEWEST_WORDS = 12, 300
-- Told lately counts against a subject: its kind for the last 3 pieces, its arc for the last 8.
local KIND_BACK, ARC_BACK = 3, 8

---The words that name more than one realm or person, among the names of `named` (and of `others`).
---@param named table<string, table<integer, boolean>>
---@param others table<string, table<integer, boolean>>|nil
---@return table<string, boolean>
local function clashes(named, others)
    local out = {}
    for word, ids in pairs(named) do
        local n = 0
        for _ in pairs(ids) do n = n + 1 end
        for id in pairs(others and others[word] or {}) do
            if not ids[id] then n = n + 1 end
        end
        if n > 1 then out[word] = true end
    end
    return out
end

local function countWords(text) return select(2, text:gsub("%S+", "")) end

---@param model CivModel
---@param subject { kind: string, a: integer, b: integer|nil }
---@param upTo integer The last event the piece knows
---@param turn integer How many pieces of this kind were told before
---@return NewsPiece
function Documentary.write(model, subject, upTo, turn)
    local kind = subject.kind
    -- Once to see which names it uses: two Syndicates need their own names all through. The last chapter can name
    -- other realms on another day, so its names never change how the chapters before it say theirs.
    local first = Teller.new(model, turn, WORDINGS[kind])
    TELL[kind].tell(first, subject, upTo)
    local named = first.named
    local clash = { early = clashes(named.early), late = clashes(named.late, named.early) }
    local piece = TELL[kind].tell(Teller.new(model, turn, WORDINGS[kind], clash), subject, upTo)
    piece.words = countWords(piece.open)
    for _, chapter in ipairs(piece.chapters) do
        for _, para in ipairs(chapter.paras) do piece.words = piece.words + countWords(para) end
    end
    return piece
end

---The subject to tell next: the best one, less when its kind or its arc was told lately. nil when none is left.
---@param model CivModel
---@param upTo integer
---@param told { kind: string, arc: string, a: integer, b: integer|nil }[] The pieces told, the last one last
---@param turns table<string, integer> How many of each kind were told
---@param options { pause: (fun())|nil, liking: (fun(subject: NewsSubject): number)|nil }|nil `pause` is called
---between subjects; `liking` is a factor on a subject's score (the player's own part of the galaxy counts more)
---@return NewsSubject|nil
function Documentary.next(model, upTo, told, turns, options)
    local pause, liking = options and options.pause or function() end, options and options.liking
    local list = Find.all(model, upTo, SUBJECTS, pause)
    local worth, place, known = {}, {}, {}
    for _, piece in ipairs(told) do known[piece.kind .. ":" .. piece.a .. ":" .. (piece.b or 0)] = true end
    for i, subject in ipairs(list) do
        local factor = liking and liking(subject) or 1
        for k, piece in ipairs(told) do
            local back = #told - k
            if piece.kind == subject.kind and back < KIND_BACK then factor = factor * (0.35 + 0.15 * back) end
            if piece.arc == subject.arc and back < ARC_BACK then factor = factor * 0.5 end
        end
        worth[subject], place[subject] = subject.score * factor, i
    end
    table.sort(list, function(p, q)
        if worth[p] ~= worth[q] then return worth[p] > worth[q] end
        return place[p] < place[q]
    end)
    for _, subject in ipairs(list) do
        if not known[subject.kind .. ":" .. subject.a .. ":" .. (subject.b or 0)] then
            pause()
            local piece = Documentary.write(model, subject, upTo, turns[subject.kind] or 0)
            if piece.words >= FEWEST_WORDS then return subject end
        end
    end
    return nil
end

return Documentary
