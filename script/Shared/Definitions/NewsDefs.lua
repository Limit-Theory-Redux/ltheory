-- The news (doc/script/news.md): how far and how fast it travels, how much of it is kept, what a story is worth,
-- and how often a documentary comes.

local NewsDefs = {}

---Seconds of play between two looks at what the history wrote.
NewsDefs.LookS = 600

---How far news travels (jumps), and the seconds of play it takes for each.
NewsDefs.Reach = 6
NewsDefs.JumpS = 180

---The stories a station tells at one visit.
NewsDefs.AtDock = 8

---The stories kept, and the earlier chapters kept of each.
NewsDefs.Kept = 60
NewsDefs.Chapters = 6

---What a story is worth by its event, 1 (small) to 10. `NewsDefs.worthOf` says more for some.
---@type table<string, number>
NewsDefs.Worth = {
    conquest = 6, assassination = 9, fallen = 7, collapse = 8, extinction = 6, warDeclared = 8, treaty = 7,
    seizure = 5, coup = 6, schism = 8, allegiance = 6, succession = 4, haven = 4, dominance = 4, plague = 5, colony = 4,
    battle = 3, stationLost = 7, deed = 4, goodDeed = 4, accord = 5,
    strike = 8, shortage = 4, shortageOver = 2, convoy = 5, shipLost = 6, robbery = 2, built = 3,
}
---@type number For an event the table doesn't have
NewsDefs.WorthElse = 3
---Ships lost from which on a battle is worth more, and how much.
NewsDefs.BigBattles = { { ships = 20, worth = 8 }, { ships = 8, worth = 6 } }
---What the player's own deed is worth, by its outcome.
---@type table<string, number>
NewsDefs.Deeds = { station = 8, lost = 8, built = 5, fight = 6, raiders = 6, saved = 6 }
---What an agreement's news is worth, by its outcome.
---@type table<string, number>
NewsDefs.Accords = { truce = 7, ["truce broken"] = 7, ["trade broken"] = 6, ["trade ended"] = 3, ["trade refused"] = 2,
    ["truce refused"] = 4 }

---Events that make no story of their own.
---@type table<string, boolean>
NewsDefs.Silent = { firstContact = true, warEnded = true, raid = true, foothold = true, discovery = true, founding = true }

---A story counts for `1 / (1 + PerJump * jumps)`, `Mine` times as much when it is about the player, and for half
---after `HalfLifeS` of play; one that was read counts for `Read`.
NewsDefs.Rank = { PerJump = 0.12, Mine = 2, HalfLifeS = 36000, Read = 0.3 }
---Below this a story is too small and too far away to be told at all.
NewsDefs.Least = 1.5
---From this worth on a story is a big one: no documentary comes beside it.
NewsDefs.Big = 7

---Documentaries: the seconds of play between two, how long after a big story it is quiet again, how many of them
---are kept, and what one near the player counts for.
NewsDefs.Documentary = { everyS = 14400, quietS = 1800, kept = 12, near = 1.5 }

---The front page: how many stories stand on it before the rest go under "Earlier" (one not read stays), how long a
---read one stays, the documentaries listed, up to how many jumps away is near, and the seconds after which the
---story in the big place counts as read.
NewsDefs.Front = { top = 8, freshS = 14400, pieces = 4, near = 1, readS = 2 }

---@param event string The kind of event, or the desk's name
---@param outcome string|nil
---@param ships number|nil Ships lost
---@return number
function NewsDefs.worthOf(event, outcome, ships)
    if event == "conquest" and outcome == "capital" then return 10 end
    if (event == "deed" or event == "goodDeed") and NewsDefs.Deeds[outcome] then return NewsDefs.Deeds[outcome] end
    if event == "accord" and NewsDefs.Accords[outcome] then return NewsDefs.Accords[outcome] end
    if event == "battle" then
        for _, step in ipairs(NewsDefs.BigBattles) do
            if (ships or 0) >= step.ships then return step.worth end
        end
    end
    return NewsDefs.Worth[event] or NewsDefs.WorthElse
end

return NewsDefs
