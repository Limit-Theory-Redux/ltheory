-- Design: doc/script/careers.md

---How people get into posts and out of them, by plain numbers: the history's officers (`CivFigure`) and the
---live game's people go by the same rules.
---
---A **record** is what a person did: their experience by field ("war", "trade", "industry"), and their `trust`,
---how the goals they were given ended, 0 to 1, recent ones counting more (`settle`). Who fills a post follows from
---the record's fit for it, its trust and the candidate's loyalty, weighed by the character of the one who picks
---(`score`): a just one takes the ablest, a cruel or cautious one the most loyal.
---@class Careers
local Careers = {}

---@class CareerRecord
---@field experience table<string, number>|nil By field
---@field trust number|nil 0..1, `Careers.START_TRUST` when nil
---@field loyalty number|nil To who picks, 0..1, 0.5 when nil

---@class CareerPost
---@field name string
---@field fields table<string, number> What experience counts for it, by field: shares that come to 1
---@field rank integer Higher commands lower

---@type table<string, CareerPost>
Careers.Posts = {
    Leader = { name = "Leader", rank = 6, fields = { war = 0.4, trade = 0.3, industry = 0.3 } },
    Admiral = { name = "Admiral", rank = 5, fields = { war = 1 } },
    Governor = { name = "Governor", rank = 5, fields = { trade = 0.5, industry = 0.5 } },
    Captain = { name = "Captain", rank = 3, fields = { war = 0.34, trade = 0.33, industry = 0.33 } },
    Mate = { name = "Mate", rank = 2, fields = { war = 0.34, trade = 0.33, industry = 0.33 } },
    Hand = { name = "Hand", rank = 1, fields = { war = 0.34, trade = 0.33, industry = 0.33 } },
}

---The field an activity of a job counts for (`CareerComponent`'s activities).
Careers.FieldOf = { war = "war", patrol = "war", raid = "war", bounty = "war", trade = "trade", mining = "industry",
    industry = "industry", refining = "industry" }

Careers.START_TRUST = 0.5
-- The experience at which half of what it can give is reached: the first deeds teach the most.
local HALF_EXPERIENCE = 10
-- How far one goal's end moves the trust in whoever had it, and where to.
local TRUST_STEP = 0.3
local TRUST_OF = { reached = 1, held = 0.75, ended = 0.5, failed = 0 }
-- An officer is relieved when the trust in them is under this; the character of who decides moves it.
local RELIEVE_AT = 0.28

---How fit a person is for a post by what they have done, 0 to 1.
---@param experience table<string, number>|nil
---@param post string
---@return number
function Careers.fit(experience, post)
    local fit = 0
    for field, share in pairs(Careers.Posts[post].fields) do
        local e = experience and experience[field] or 0
        fit = fit + share * e / (e + HALF_EXPERIENCE)
    end
    return fit
end

---How much one who picks cares for a candidate's ability over their loyalty, -1 (loyalty) to 1 (ability).
---@param character table<string, number>|nil `Character` values of the one who picks
---@return number
function Careers.taste(character)
    if not character then return 0 end
    return math.max(-1, math.min(1, (character.fairness or 0.5) * 2 - 1 - ((character.caution or 0.5) - 0.5)))
end

---What a candidate is worth for a post to the one who picks; the highest gets it.
---@param record CareerRecord
---@param post string
---@param character table<string, number>|nil Of the one who picks
---@return number
function Careers.score(record, post, character)
    local taste = Careers.taste(character)
    local fit = 0.25 + Careers.fit(record.experience, post)
    local trust = 0.25 + (record.trust or Careers.START_TRUST)
    local loyalty = 0.25 + (record.loyalty or 0.5)
    return fit ^ (1 + 0.6 * taste) * trust * loyalty ^ (1 - 0.6 * taste)
end

---The best of the candidates for a post, or nil. `recordOf` gives a candidate's record, nil for one who is no
---choice; of equals the first is taken.
---@generic T
---@param candidates T[]
---@param post string
---@param character table<string, number>|nil
---@param recordOf fun(candidate: T): CareerRecord|nil
---@return T|nil best, number score
function Careers.pick(candidates, post, character, recordOf)
    local best, most = nil, -1
    for _, candidate in ipairs(candidates) do
        local record = recordOf(candidate)
        local score = record and Careers.score(record, post, character) or -1
        if score > most then best, most = candidate, score end
    end
    return best, most
end

---The trust in an officer once a goal of theirs ended: "reached", "held", "ended" (it no longer mattered) or
---"failed".
---@param trust number|nil
---@param outcome string
---@return number
function Careers.settle(trust, outcome)
    local now = trust or Careers.START_TRUST
    return now + ((TRUST_OF[outcome] or 0.5) - now) * TRUST_STEP
end

-- What an enemy destroyed adds to the trust in whoever did it, of what is missing: a share for each solo hull it was
-- worth, up to the most one can add.
local KILL_STEP, KILL_MOST = 0.02, 0.3

---The trust in someone who destroyed an enemy of whoever judges them.
---@param trust number|nil
---@param worth number In solo hulls
---@return number
function Careers.earn(trust, worth)
    local now = trust or Careers.START_TRUST
    return now + (1 - now) * math.min(KILL_MOST, KILL_STEP * worth)
end

---Whether an officer is relieved of their post, for the trust left in them. A cruel or impatient superior does so
---sooner.
---@param trust number|nil
---@param character table<string, number>|nil Of the superior
---@return boolean
function Careers.relieved(trust, character)
    local at = RELIEVE_AT + 0.1 * ((character and character.aggression or 0.5) - 0.5)
    return (trust or Careers.START_TRUST) < at
end

---What an officer's ability adds to a fight they lead: nothing for a beginner, up to `most` for the best.
---@param experience table<string, number>|nil
---@param most number
---@return number A factor, 1 or more
function Careers.edge(experience, most)
    return 1 + most * Careers.fit(experience, "Admiral")
end

return Careers
