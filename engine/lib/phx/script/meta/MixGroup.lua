-- AUTO GENERATED. DO NOT MODIFY!
---@meta

-- A group of sounds that can be turned down or muffled together.
---@class MixGroup
---@field Music integer
---@field Interface integer Clicks, radio and signals.
---@field Effects integer All that happens in the world: the groups below.
---@field Engine integer What lasts of the player's ship: its engine, the hum of its cabin. From no direction.
---@field Own integer What the player's ship does and what hits it. Heard through the hull, from no direction.
---@field World integer Everything else, heard from where it is.
---@field Distant integer The rumble of far fights.
---@field Around integer The place around: wind, a station's hum. From no direction.
MixGroup = {
    Music = 0,
    -- Clicks, radio and signals.
    Interface = 1,
    -- All that happens in the world: the groups below.
    Effects = 2,
    -- What lasts of the player's ship: its engine, the hum of its cabin. From no direction.
    Engine = 3,
    -- What the player's ship does and what hits it. Heard through the hull, from no direction.
    Own = 4,
    -- Everything else, heard from where it is.
    World = 5,
    -- The rumble of far fights.
    Distant = 6,
    -- The place around: wind, a station's hum. From no direction.
    Around = 7,
}
