local UIMouse = require("Input.UIMouse")
local ControlsHelp = require("Input.ControlsHelp")
local GeneralActions = require("Input.ActionBindings.GeneralActions")
local ContextMenu = require("UI.HmGui.Views.Gameplay.ContextMenu")
local SystemOverview = require("Modules.Navigation.Systems.SystemOverview")
local PhysicsComponents = require("Modules.Physics.Components")
local ConstructComponents = require("Modules.Constructs.Components")
local CoreComponents = require("Modules.Core.Components")
local UniverseScaleConfig = require("Config.Gen.UniverseScaleConfig")
local HudLanes = require("UI.HmGui.Components.Hud.HudLanes")

-- The targets, top centre: a card for each thing the player has targeted
-- (Meridian:targetList), ships and rocks. A card shows what it is,
-- how far, and how much is left of it (shield and hull, or ore) as text
-- and thin bars; the active target (the guns' focus, or the mining laser's
-- rock) is bright, the others dim, and one being attacked is orange.
--
--   left click    make it the active target
--   X             clear it
--   right click   the menu: make active, attack / hold fire, mine, look at,
--                 approach, show on map, clear
--
-- With the cursor free (the overview open, a window up), as the action bar.

local TargetsPanel = {}

local E = require("UI.HmGui.Styles.EdgeStyle")
local C = E.color

local CARD_W, CARD_H = 220, 54
local TOP_PAD = 22
local LANE_GAP = 8


---@param value string
---@param limit integer
---@return string
local function clip(value, limit)
    if #value <= limit then return value end
    return value:sub(1, limit - 2) .. ".."
end

---@param entity Entity
---@return Position|nil, number
local function place(entity)
    local rbCmp = entity:get(PhysicsComponents.RigidBody)
    local body = rbCmp and rbCmp:getRigidBody()
    if body then return body:getPos(), body:getBoundingRadius() or 0 end
    local t = entity:get(PhysicsComponents.Transform)
    return t and t:getPos(), 0
end

--- How far to it, surface to ship.
---@param game Meridian
---@param entry TargetListEntry
---@return string
local function distanceText(game, entry)
    local here = game.playerShip and place(game.playerShip)
    local there, radius = place(entry.entity)
    if entry.kind == "rock" and entry.rock then radius = game:rockRadius(entry.rock) end
    if not here or not there then return "" end
    local dx, dy, dz = there.x - here.x, there.y - here.y, there.z - here.z
    return UniverseScaleConfig:formatDistance(math.max(0, math.sqrt(dx * dx + dy * dy + dz * dz) - radius))
end

--- Its shield and hull, two thin bars side by side; ore for a rock.
---@param game Meridian
---@param entry TargetListEntry
---@param dim boolean
---@param cardW number
local function drawStatus(game, entry, dim, cardW)
    local barW = (cardW - 4) / 2
    if entry.kind == "rock" then
        local rock = entry.rock and entry.rock.rock
        local mining = game.miningJob and game.miningJob.rock
            and SystemOverview.same(game.miningJob.rock.entity, entry.entity)
        E.bar(1, cardW, mining and C.teal or (dim and C.faint or C.rock))
        Gui:beginStackContainer()
        Gui:setFixedWidth(cardW)
        E.label(mining and "Mining" or "Rock", mining and C.teal or C.dim)
        Gui:setAlignment(AlignHorizontal.Left, AlignVertical.Center)
        E.label(rock and string.format("%d units", math.floor(rock.yield)) or "-")
        Gui:setAlignment(AlignHorizontal.Right, AlignVertical.Center)
        Gui:endContainer()
        return
    end
    local defense = entry.entity:get(ConstructComponents.Defense)
    local health = entry.entity:get(CoreComponents.Health)
    local sh = defense and defense:getMaxShield() > 0 and defense:getCurrentShield() / defense:getMaxShield() or 0
    local hu = health and health:getMaxHealth() > 0 and health:getCurrentHealth() / health:getMaxHealth() or 0
    Gui:beginHorizontalContainer()
    Gui:setSpacing(4)
    E.bar(sh, barW, dim and C.faint or C.teal)
    E.bar(hu, barW, dim and C.faint or (hu < 0.35 and C.hostile or C.sub))
    Gui:endContainer()
    Gui:beginStackContainer()
    Gui:setFixedWidth(cardW)
    E.label(string.format("Shield %d", math.floor(sh * 100 + 0.5)))
    Gui:setAlignment(AlignHorizontal.Left, AlignVertical.Center)
    E.label(string.format("Hull %d", math.floor(hu * 100 + 0.5)))
    Gui:setAlignment(AlignHorizontal.Right, AlignVertical.Center)
    Gui:endContainer()
end

--- One target: its name and distance, its bars. The active one is bright;
--- one being attacked has an orange name. Returns what was clicked:
--- "card", "x", "menu" or nil.
---@param game Meridian
---@param entry TargetListEntry
---@return "card"|"x"|"menu"|nil, boolean
local function drawCard(game, entry)
    local active = game:isActiveTarget(entry)
    local attacking = entry.kind == "ship" and (entry.attack or (active and game.attacking))
    local clicked = nil
    local cardW = E.fitWidth(CARD_W)
    local cardH = E.fitWidth(CARD_H)

    Gui:beginStackContainer()
    Gui:setFixedSize(cardW + 16, cardH)
    Gui:setPadding(8, 4)
    local hover = Gui:isMouseOver(FocusType.Mouse)
    Gui:setBackgroundColor(hover and C.hover or C.none)

    Gui:beginVerticalContainer()
    Gui:setAlignment(AlignHorizontal.Left, AlignVertical.Top)
    Gui:setSpacing(5)
    local nameColor = (attacking or (entry.kind == "ship" and game:isHostileFaction(entry.faction))) and C.hostile
        or (entry.kind == "rock" and C.rock or C.text)
    Gui:beginStackContainer()
    Gui:setFixedWidth(cardW)
    Gui:text(clip(entry.name or "target", 20), E.font(E.type.title, active and "medium" or "regular"),
        active and nameColor or C.dim)
    Gui:setAlignment(AlignHorizontal.Left, AlignVertical.Center)
    if not hover then
        Gui:text(distanceText(game, entry), E.mono(E.type.mono), C.dim)
        Gui:setAlignment(AlignHorizontal.Right, AlignVertical.Center)
    end
    Gui:endContainer()
    drawStatus(game, entry, not active, cardW)
    Gui:endContainer()

    -- The x, top right in place of the distance, while the cursor is on it
    Gui:beginStackContainer()
    Gui:setFixedSize(18, 18)
    Gui:setAlignment(AlignHorizontal.Right, AlignVertical.Top)
    local overX = Gui:isMouseOver(FocusType.Mouse)
    if hover or overX then
        Gui:text("x", E.mono(E.type.mono), overX and C.hostile or C.dim)
        Gui:setAlignment(AlignHorizontal.Center, AlignVertical.Center)
    end
    Gui:endContainer()

    Gui:endContainer()

    local mouse = Input:mouse()
    if overX and mouse:isPressed(MouseControl.Left) then
        clicked = "x"
    elseif hover and mouse:isPressed(MouseControl.Left) then
        clicked = "card"
    elseif (hover or overX) and mouse:isPressed(MouseControl.Right) then
        clicked = "menu"
    end
    return clicked, hover or overX
end

--- What can be done to a target, in menu order.
---@param game Meridian
---@param entry TargetListEntry a target list entry (Meridian:targetList)
---@return ContextMenuAction[]
local function actionsFor(game, entry)
    ---@type ContextMenuAction[]
    local items = {}
    ---@param label string
    ---@param run fun()
    ---@param key string|nil
    local function add(label, run, key) items[#items + 1] = { label = label, run = run, key = key } end
    local active = game:isActiveTarget(entry)

    if entry.kind == "ship" then
        if not active then add("Make active", function() game:activateTarget(entry) end) end
        local attacking = entry.attack or (active and game.attacking)
        if attacking then
            add("Hold fire", function() game:holdFire(entry) end)
        elseif not game:isHostileFaction(entry.faction) then
            add("Attack", function() game:attackTarget(entry.entity, entry.name, entry.faction) end)
        end
        -- Orbit at optimal: what the O key does for the locked target
        local orbitKey = ControlsHelp.keyOf(GeneralActions.OrbitTarget)
        if game:isOrbitingEntity(entry.entity) then
            add("Stop orbiting", function() game:orbitAtOptimal(entry.entity) end, orbitKey)
        else
            add(string.format("Orbit at optimal (%s)",
                UniverseScaleConfig:formatDistance(game:orbitRangeFor(entry.entity))),
                function() game:orbitAtOptimal(entry.entity) end, orbitKey)
        end
    else
        if not active then add("Make mining target", function() game:activateTarget(entry) end) end
        local mining = game.miningJob and game.miningJob.rock
            and SystemOverview.same(game.miningJob.rock.entity, entry.entity)
        if mining then
            add("Stop mining", function() game:stopMining("Mining stopped.") end)
        elseif game:miningMount() then
            add("Mine", function()
                game:activateTarget(entry)
                if game.miningJob then game:stopMining() end
                game:toggleMining()
            end)
        end
    end

    if SystemOverview.same(game.lookingAt, entry.entity) then
        add("Stop looking", function() game:lookAtShip(true) end)
    else
        add("Look at", function() game:lookAt(entry.entity, entry.name) end)
    end
    add("Approach", function() game:approach(entry.entity, entry.name) end)
    add("Show on map", function() game:showOnMap(entry.entity, entry.name) end)
    add("Clear target", function() game:releaseTarget(entry.entity) end)
    return items
end

--- Close the menu (Escape). Returns whether one was open.
---@return boolean
function TargetsPanel.closeMenu()
    return ContextMenu.close()
end

function TargetsPanel.render()
    local game = Meridian
    if not (game and game.playerShip and game.isTravelGame and game:isTravelGame())
        or game.docked or game.hudHidden or (game.mapMode or 0) ~= 0 or game.pauseMenuOpen then
        return
    end
    local list = game:targetList()
    if #list == 0 then
        return
    end

    local s = E.hudScale()
    local topY = HudLanes.topCenterNextY(TOP_PAD, LANE_GAP, s)
    local over = false
    local action, actionEntry = nil, nil

    Gui:beginStackContainer()
    Gui:setScale(s)
    Gui:setAlignment(AlignHorizontal.Stretch, AlignVertical.Stretch)
    Gui:setChildrenAlignment(AlignHorizontal.Center, AlignVertical.Top)
    Gui:setPaddingEx(0, topY, 0, 0)

    Gui:beginVerticalContainer()
    Gui:setChildrenAlignment(AlignHorizontal.Center, AlignVertical.Top)
    Gui:setSpacing(2)
    Gui:beginHorizontalContainer()
    Gui:setSpacing(16)
    for _, entry in ipairs(list) do
        if entry.entity:isValid() then
            local clicked, hover = drawCard(game, entry)
            if hover then over = true end
            if clicked then action, actionEntry = clicked, entry end
        end
    end
    Gui:endContainer()
    E.label(string.format("%d / %d locked", #list, game:maxTargets()), C.muted)
    local stackPos, stackSize = Gui:containerPos(), Gui:containerSize()
    local cardH = E.fitWidth(CARD_H, s)
    local labelH = math.ceil(E.effectiveSize(E.type.label, s) * 1.35)
    local fallbackBottom = HudLanes.toWindowPx(topY + cardH + 2 + labelH, s)
    local bottomY = (stackSize.y > 0) and (stackPos.y + stackSize.y) or fallbackBottom
    HudLanes.reserveTopCenter(bottomY)
    Gui:endContainer()
    Gui:endContainer()


    if action == "x" and actionEntry then
        game:releaseTarget(actionEntry.entity)
    elseif action == "card" and actionEntry then
        game:activateTarget(actionEntry)
    elseif action == "menu" and actionEntry then
        local entity = actionEntry.entity
        ContextMenu.open(actionEntry.name or "target", function()
            local entry = game:findTarget(entity)
            return entry and actionsFor(game, entry) or {}
        end, {
            alive = function() return game:findTarget(entity) ~= nil and entity:isValid() end,
            info = actionEntry.kind ~= "rock" and { kind = "ship", entity = entity, name = actionEntry.name or "Ship" } or nil,
        })
    end

    if over then UIMouse.claim() end
end

return TargetsPanel
