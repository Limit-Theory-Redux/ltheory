---What can happen to a person, and how it moves them: `morale` is added to their morale, `opinion` to
---their opinion of the event's subject (who paid them, who commanded the ship they lost, whose faction
---attacked them). Each event is also kept in the person's memory, so later decisions (by their
---traits, their career, their crewmates) can weigh what they lived through. Events are data: a new
---kind is an entry here, reported through `PeopleManager:experience`.

---@class LifeEventDefinition
---@field id string
---@field morale number
---@field opinion number Toward the event's subject
---@field remember boolean Whether it goes into memory (small, frequent events don't)

---@type table<string, LifeEventDefinition>
local LifeEvents = {
    Hired = { id = "Hired", morale = 0.10, opinion = 0.15, remember = true },
    Paid = { id = "Paid", morale = 0.01, opinion = 0.01, remember = false },
    JobDone = { id = "JobDone", morale = 0.005, opinion = 0.005, remember = false },
    Attacked = { id = "Attacked", morale = -0.04, opinion = -0.08, remember = true },
    ShipLost = { id = "ShipLost", morale = -0.25, opinion = -0.20, remember = true },
    -- Their ship destroyed an enemy (toward the enemy's faction).
    Victory = { id = "Victory", morale = 0.08, opinion = -0.05, remember = true },
    -- Someone drove a raider off their ship (toward whoever did).
    Rescued = { id = "Rescued", morale = 0.10, opinion = 0.30, remember = true },
    -- Their ship was taken over, and they with it.
    Captured = { id = "Captured", morale = -0.15, opinion = 0, remember = true },
    Promoted = { id = "Promoted", morale = 0.15, opinion = 0.10, remember = true },
    CommandChanged = { id = "CommandChanged", morale = 0, opinion = 0, remember = true },
    -- An hour on half rations, or with the stores empty (toward their employer, who feeds them).
    Hungry = { id = "Hungry", morale = -0.04, opinion = -0.03, remember = false },
    Starving = { id = "Starving", morale = -0.10, opinion = -0.08, remember = true },
    -- They left a post they were unhappy on, at a station (toward the employer they left).
    WalkedOff = { id = "WalkedOff", morale = 0.05, opinion = -0.20, remember = true },
}

return LifeEvents
