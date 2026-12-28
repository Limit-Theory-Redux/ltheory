---A hull's slots, from what its generator made: a weapon mount for each of its sockets, typed by the
---mount's role; for a ship, an engine slot for each nozzle its generator marked (`HullBuilder:exhaust`),
---or one with no nozzle when it marked none, so every ship can be given thrust; and its internal slots,
---first the ones reserved on its kind of hull (a ship's reactor and thrusters, a station's reactor), then
---its blueprint's (`FitRules.internalSlotTypes`). Engine and internal slots take the size its size class
---gives; a mount keeps its socket's size. Positions are in the hull mesh's space.
---Design: doc/script/fitting.md

local FitRules = require("Modules.Fitting.FitRules")
local FittingData = require("Modules.Fitting.FittingData")
local WeaponMountSizing = require("Shared.Helpers.WeaponMountSizing")
local ScaleConfig = require("Config.Gen.UniverseScaleConfig")

local SlotLayout = {}

---@class SlotPosition
---@field x number
---@field y number
---@field z number

---@class HullSlot
---@field id string Unique on its hull: `mount.<socket>`, `engine.<n>` or `internal.<n>`
---@field kind string mount, engine or internal
---@field type string Its slot type (`FittingData` slotTypes)
---@field size string sm, m, l or xl
---@field position SlotPosition In the hull mesh's space
---@field socketId string|nil A mount's socket
---@field role string|nil A mount's role (`Enums.Weapon.MountRole`), which its weapons are picked by
---@field nozzle integer|nil An engine slot's nozzle, an index into its generator record's exhausts
---@field refuses table<string, string>|nil The module types it leaves to another slot of its hull, each with that
---slot's type (`FitRules.refusedOn`)

---@class HullShape
---@field lower SlotPosition The hull mesh's bounding box
---@field upper SlotPosition
---@field radius number The hull mesh's radius, about its bounding box's centre
---@field scale number Game units per mesh unit (its body's scale)
---@field sockets table[]|nil Its mount sockets (`ShipDataComponent:getGeneratedMountSockets`)
---@field exhausts table[]|nil Its nozzles (`{x, y, z, radius}` in mesh space), as its generator marked them
---@field hullKind string ship or station: a ship has engine slots, and each kind its own reserved slots
---@field blueprint string|nil What its internal slots are of: a ship kind's name, or `Player`

---@class HullSlotLayout
---@field sizeClass integer
---@field lengthM number
---@field slots HullSlot[] Mounts, then engines, then internal slots

-- The share of the hull's length the internal slots are spread over, round its middle.
local INTERNAL_SPREAD = 0.6

local function coords(p)
    if p == nil then return 0, 0, 0 end
    return p.x or p[1] or 0, p.y or p[2] or 0, p.z or p[3] or 0
end

---The shape of a hull: its mesh's bounds, its scale, its sockets and its nozzles.
---@param mesh Mesh
---@param record table|nil Its generator's result (`sockets`, and `generator` with its `exhausts`)
---@param scale number|nil Its body's scale (1 when nil)
---@param hullKind string ship or station
---@param blueprint string|nil A ship kind's name, or `Player`
---@return HullShape
function SlotLayout.shapeOf(mesh, record, scale, hullKind, blueprint)
    local box = mesh:getBound()
    local generator = record and record.generator
    return {
        lower = { x = box.lowerx, y = box.lowery, z = box.lowerz },
        upper = { x = box.upperx, y = box.uppery, z = box.upperz },
        radius = mesh:getRadius(),
        scale = scale or 1,
        sockets = record and record.sockets,
        exhausts = generator and generator.exhausts,
        hullKind = hullKind,
        blueprint = blueprint,
    }
end

---Its length in metres: the diameter of its bounding sphere, its longest reach. Every hull a generator
---normalises to one radius (`HullBuilder:finish`) is then exactly as long as its scale makes it, so all
---the designs of a size get one size class.
---@param shape HullShape
---@return number
function SlotLayout.lengthM(shape)
    return ScaleConfig:toRealMeters(2 * shape.radius * shape.scale, "starSystem")
end

local function mountSize(socket, fallback)
    if socket.mountSizeClass and WeaponMountSizing:isValid(socket.mountSizeClass) then
        return WeaponMountSizing:normalize(socket.mountSizeClass)
    end
    local largest = nil
    for _, size in ipairs(socket.allowedSizeClasses or {}) do
        if WeaponMountSizing:isValid(size) then
            local normalized = WeaponMountSizing:normalize(size)
            if not largest or WeaponMountSizing:order(normalized) > WeaponMountSizing:order(largest) then
                largest = normalized
            end
        end
    end
    return largest or fallback
end

local function addMounts(data, shape, slotSize, slots, taken)
    for i, socket in ipairs(shape.sockets or {}) do
        local id = "mount." .. tostring(socket.socketId or i)
        if taken[id] then id = id .. "." .. i end
        taken[id] = true
        local x, y, z = coords(socket.localPosition)
        slots[#slots + 1] = {
            id = id, kind = "mount", type = FitRules.mountType(data, socket.mountRole),
            size = mountSize(socket, slotSize), position = { x = x, y = y, z = z }, socketId = socket.socketId,
            role = socket.mountRole,
        }
    end
end

local function addEngines(shape, slotSize, slots)
    if shape.hullKind ~= "ship" then return end
    local exhausts = shape.exhausts or {}
    for i, exhaust in ipairs(exhausts) do
        local x, y, z = coords(exhaust)
        slots[#slots + 1] = { id = "engine." .. i, kind = "engine", type = "engine", size = slotSize,
            position = { x = x, y = y, z = z }, nozzle = i }
    end
    if #exhausts == 0 then
        -- At the stern's middle: a nozzle's flame goes +z.
        slots[#slots + 1] = { id = "engine.1", kind = "engine", type = "engine", size = slotSize, position = {
            x = (shape.lower.x + shape.upper.x) / 2, y = (shape.lower.y + shape.upper.y) / 2, z = shape.upper.z } }
    end
end

local function addInternal(data, shape, sizeClass, slotSize, slots)
    local types = FitRules.internalSlotTypes(data, sizeClass, shape.hullKind, shape.blueprint)
    local cx, cy = (shape.lower.x + shape.upper.x) / 2, (shape.lower.y + shape.upper.y) / 2
    local cz, span = (shape.lower.z + shape.upper.z) / 2, (shape.upper.z - shape.lower.z) * INTERNAL_SPREAD
    for i, slotType in ipairs(types) do
        -- From the stern forward, the reserved ones (the reactor, the thrusters) aftmost.
        local z = cz + span / 2 - (i - 0.5) / #types * span
        slots[#slots + 1] = { id = "internal." .. i, kind = "internal", type = slotType,
            size = slotSize, position = { x = cx, y = cy, z = z },
            refuses = FitRules.refusedOn(data, slotType, types) }
    end
end

---The slots of a hull of `shape`.
---@param data FittingTables
---@param shape HullShape
---@return HullSlotLayout
function SlotLayout.build(data, shape)
    local lengthM = SlotLayout.lengthM(shape)
    local sizeClass = FitRules.sizeClassOf(data, lengthM)
    local slotSize = FitRules.slotSize(data, sizeClass)
    local slots = {}
    addMounts(data, shape, slotSize, slots, {})
    addEngines(shape, slotSize, slots)
    addInternal(data, shape, sizeClass, slotSize, slots)
    return { sizeClass = sizeClass, lengthM = lengthM, slots = slots }
end

---The slots of a hull as its generator made it, by the game's fitting data.
---@param mesh Mesh
---@param record table|nil Its generator's result (`sockets`, and `generator` with its `exhausts`)
---@param scale number|nil Its body's scale (1 when nil)
---@param hullKind string ship or station
---@param blueprint string|nil A ship kind's name, or `Player`
---@return HullSlotLayout
function SlotLayout.ofHull(mesh, record, scale, hullKind, blueprint)
    return SlotLayout.build(FittingData.get(), SlotLayout.shapeOf(mesh, record, scale, hullKind, blueprint))
end

---How many of `slots` are of `kind` (and of slot type `slotType`, when given).
---@param slots HullSlot[]
---@param kind string
---@param slotType string|nil
---@return integer
function SlotLayout.count(slots, kind, slotType)
    local n = 0
    for _, slot in ipairs(slots) do
        if slot.kind == kind and (slotType == nil or slot.type == slotType) then n = n + 1 end
    end
    return n
end

return SlotLayout
