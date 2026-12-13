-- Top left of the flight HUD: where you are, and the contracts in hand.
--
--   o WATAHUSATTE  PEACEFUL
--   WANTED  * * - - -   (with stars)
--   CONTRACTS 2
--   Deliver ore        4:12
--   12 / 20 in hold · Oriacor
--
-- No boxes: text over the scene. Hidden with the HUD, on the maps, docked,
-- in the pause menu, and the contracts while the drawer is open.

local ContractBoard = require("Modules.Economy.Managers.ContractBoard")
local PlayerCargo = require("Modules.Economy.Managers.PlayerCargo")
local UniverseScaleConfig = require("Config.Gen.UniverseScaleConfig")
local E = require("UI.HmGui.Styles.EdgeStyle")

local StatusPanel = {}

local DIM = E.color.dim
local TEXT = E.color.text
local SHIELD = E.color.teal
local HULL_OK = E.color.friendly
local HULL_LOW = E.color.gold
local HULL_BAD = E.color.hostile

local WIDTH = 300

local function clip(str, max)
    str = tostring(str or "")
    if #str <= max then return str end
    return str:sub(1, max - 1) .. "…"
end

local function formatClock(seconds)
    seconds = math.max(0, math.floor(seconds or 0))
    return string.format("%d:%02d", math.floor(seconds / 60), seconds % 60)
end

--- Live status line and color for an active station contract in flight.
local function contractStatus(game, k)
    if k.kind == "escort" then
        local c = k.record and k.record.convoy
        local dest = k.escortTo and k.escortTo.label or "destination"
        if not c or (k.record and (k.record.dead or k.record.removed)) then
            return "Convoy lost", HULL_BAD
        elseif c.ambushed then
            return "Convoy under attack", HULL_BAD
        elseif c.hold then
            local distStr = (c.escortDist and c.escortDist < math.huge)
                and (" (" .. UniverseScaleConfig:formatDistance(c.escortDist) .. ")") or ""
            return "Waiting for escort" .. distStr, HULL_LOW
        else
            local remStr = (c.remaining and c.remaining > 0)
                and (" · " .. UniverseScaleConfig:formatDistance(c.remaining)) or ""
            return "Escorting → " .. clip(dest, 22) .. remStr, HULL_OK
        end
    elseif ContractBoard.isMark(k.kind) then
        if k.record and not k.record.dead and not k.record.removed then
            return "Target active in system", HULL_BAD
        end
        return "Locate target in system", HULL_LOW
    elseif ContractBoard.carries(k.kind) then
        local hold = PlayerCargo:get()
        local have = k.itemId and hold:count(k.itemId) or 0
        local dest = k.destLabel or "?"
        if k.destSystem and k.destSystem ~= game.currentSystemId and k.destSystemName then
            dest = dest .. ", " .. k.destSystemName
        end
        if have < (k.units or 0) then
            return string.format("Missing cargo (%d/%d) · %s", have, k.units or 0, clip(dest, 18)), HULL_BAD
        end
        return "Deliver → " .. clip(dest, 30), SHIELD
    else
        local hold = PlayerCargo:get()
        local have = k.itemId and hold:count(k.itemId) or 0
        local need = k.units or 0
        local issuer = k.issuerLabel or "?"
        if have >= need then
            return "Ready — return to " .. clip(issuer, 22), HULL_OK
        end
        return string.format("%d / %d in hold · %s", have, need, clip(issuer, 20)), DIM
    end
end

local function renderContracts(game)
    local contracts = ContractBoard.contracts
    if not contracts or #contracts == 0 then return end
    if game.windowsShowing and game:windowsShowing() then return end

    local now = game.simTime or 0
    Gui:beginVerticalContainer()
    Gui:setFixedWidth(WIDTH)
    Gui:setSpacing(8)

    Gui:beginHorizontalContainer()
    Gui:setSpacing(8)
    Gui:setChildrenAlignment(AlignHorizontal.Left, AlignVertical.Center)
    E.label("Contracts")
    Gui:text(tostring(#contracts), E.mono(10), DIM)
    Gui:endContainer()

    for _, k in ipairs(contracts) do
        local kc = ContractBoard.KIND_COLORS and ContractBoard.KIND_COLORS[k.kind]
        local titleColor = kc and Color(kc[1], kc[2], kc[3], 1) or TEXT
        local statusText, statusColor = contractStatus(game, k)
        local left = k.expiresAt and (k.expiresAt - now) or nil

        Gui:beginVerticalContainer()
        Gui:setFixedWidth(WIDTH)
        Gui:setSpacing(2)

        Gui:beginStackContainer()
        Gui:setFixedWidth(WIDTH)
        Gui:text(clip(k.title or "Contract", 34), E.font(13, "medium"), titleColor)
        Gui:setAlignment(AlignHorizontal.Left, AlignVertical.Center)
        if left then
            local tc = left < 120 and HULL_BAD or (left < 300 and HULL_LOW or DIM)
            Gui:text(formatClock(left), E.mono(11), tc)
            Gui:setAlignment(AlignHorizontal.Right, AlignVertical.Center)
        end
        Gui:endContainer()

        Gui:text(statusText, E.font(12), statusColor)
        Gui:endContainer()
    end

    Gui:endContainer()
end

function StatusPanel.render()
    local game = Meridian
    if not (game and game.playerShip and game.playerShip:isValid() and game.isTravelGame and game:isTravelGame())
        or game.docked or game.hudHidden or (game.mapMode or 0) ~= 0 or game.pauseMenuOpen then
        return
    end

    Gui:beginStackContainer()
    Gui:setScale(E.hudScale())
    Gui:setAlignment(AlignHorizontal.Stretch, AlignVertical.Stretch)
    Gui:setChildrenAlignment(AlignHorizontal.Left, AlignVertical.Top)
    Gui:setPadding(32, 26)

    Gui:beginVerticalContainer()
    Gui:setSpacing(16)

    -- The system chip: a dot in the hostility's colour, the name, the level
    local system = game.galaxy and game.galaxy.systems and game.galaxy.systems[game.currentSystemId]
    local level = game.currentHostility and game:currentHostility()
    Gui:beginVerticalContainer()
    Gui:setAlignment(AlignHorizontal.Left, AlignVertical.Top)
    Gui:setSpacing(4)
    Gui:beginHorizontalContainer()
    Gui:setChildrenAlignment(AlignHorizontal.Left, AlignVertical.Center)
    Gui:setSpacing(12)
    local c = level and level.color or { 0.25, 0.82, 0.75 }
    Gui:beginStackContainer()
    Gui:setFixedSize(8, 8)
    Gui:circle(Color(c[1], c[2], c[3], 1), false)
    Gui:endContainer()
    if system then Gui:text(system.name:upper(), E.font(14, "medium"), E.color.text) end
    if level then E.label(level.name) end
    Gui:endContainer()

    -- The law: stars here, and the fine that clears them
    local Wanted = require("Modules.NPC.Wanted")
    local stars = Wanted:stars()
    if stars > 0 then
        Gui:text(string.format("WANTED  %s%s", string.rep("* ", stars), string.rep("- ", 5 - stars)),
            E.font(13, "medium"), E.color.hostile)
        Gui:text(string.format("Fine %s  ·  %s", require("Modules.Economy.Managers.PlayerWallet").format(Wanted:fine()),
            stars >= Config.game.wanted.refuseAt and "lawful stations closed" or "paid on docking"),
            E.font(12), E.color.dim)
    end

    -- Quick navigate & dock to home station (top-left, clear of action bar)
    local homeClicked, homeHover = false, false
    if game.homeStation and game.homeStation.name then
        Gui:beginHorizontalContainer()
        Gui:setSpacing(6)
        Gui:setPadding(6, 2)
        Gui:setChildrenAlignment(AlignHorizontal.Left, AlignVertical.Center)
        homeHover = Gui:isMouseOver(FocusType.Mouse)
        if homeHover or game.pendingHomeDock then
            Gui:setBackgroundColor(Color(0.25, 0.82, 0.75, homeHover and 0.22 or 0.12))
        end
        Gui:text("Home", E.mono(10, true), (homeHover or game.pendingHomeDock) and E.color.teal or E.color.sub)
        Gui:text(tostring(game.homeStation.name), E.font(12, "medium"),
            (homeHover or game.pendingHomeDock) and E.color.text or E.color.sub)
        Gui:endContainer()
        if homeHover and Input:mouse():isPressed(MouseControl.Left) then
            homeClicked = true
        end
    end

    Gui:endContainer()
    renderContracts(game)
    Gui:endContainer()
    Gui:endContainer()

    if homeHover then require("Input.UIMouse").claim() end
    if homeClicked then
        require("Shared.Audio.Sfx").play("ui_click", 0.7)
        game:navigateHome()
    end
end

return StatusPanel
