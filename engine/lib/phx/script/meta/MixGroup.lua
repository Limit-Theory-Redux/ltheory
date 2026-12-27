-- AUTO GENERATED. DO NOT MODIFY!
---@meta

-- A group of sounds that can be turned down or muffled together.
---@class MixGroup
---@field Music integer
---@field Interface integer Clicks, radio and signals.
---@field Effects integer All that happens in the world: the groups below.
---@field Own integer The player's ship and what hits it. Heard through the hull, from no direction.
---@field World integer Everything else, heard from where it is.
---@field Distant integer The rumble of far fights.
---@field Around integer The place around: wind, a station's hum. From no direction.
MixGroup = {
    Music = 0,
    -- Clicks, radio and signals.
    Interface = 1,
    -- All that happens in the world: the groups below.
    Effects = 2,
    -- The player's ship and what hits it. Heard through the hull, from no direction.
    Own = 3,
    -- Everything else, heard from where it is.
    World = 4,
    -- The rumble of far fights.
    Distant = 5,
    -- The place around: wind, a station's hum. From no direction.
    Around = 6,
}
