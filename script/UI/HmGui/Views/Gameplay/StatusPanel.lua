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
local BountyBoard = require("Modules.Economy.Managers.BountyBoard")
local BountyBadge = require("UI.BountyBadge")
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

--- Truncate `dynamic` with `EdgeStyle.truncate` while preserving `prefix` and `suffix` within `WIDTH`.
---@param prefix string
---@param dynamic string
---@param suffix string
---@param font Font
---@return string
local function fitWithSuffix(prefix, dynamic, suffix, font)
    local fixedW = math.ceil(font:getSize(prefix .. suffix).z)
    local availW = math.max(16, WIDTH - fixedW)
    return prefix .. E.truncate(dynamic, font, availW) .. suffix
end

---@param seconds number|nil
---@return string
local function formatClock(seconds)
    seconds = math.max(0, math.floor(seconds or 0))
    return string.format("%d:%02d", math.floor(seconds / 60), seconds % 60)
end

--- Live status line and color for an active station contract in flight.
---@param game Meridian
---@param k Contract
---@return string text, Color color
local function contractStatus(game, k)
    if k.ready then
        local _, label = ContractBoard.handInAt(k)
        return "Done: hand it in at " .. (label or "?"), HULL_OK
    end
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
            if remStr ~= "" then
                return fitWithSuffix("Escorting → ", dest, remStr, E.font(12)), HULL_OK
            end
            return "Escorting → " .. dest, HULL_OK
        end
    elseif ContractBoard.isMark(k.kind) then
        if k.record and not k.record.dead and not k.record.removed then
            return "Target active in system", HULL_BAD
        end
        return "Locate target in system", HULL_LOW
    elseif k.kind == "survey" then
        local prog = k.progress or 0
        local goal = k.goal or #(k.surveySystems or {})
        return string.format("Survey %d / %d systems · %s", prog, goal, k.issuerLabel or "?"), SHIELD
    elseif k.kind == "suppress" then
        local prog = k.progress or 0
        local goal = k.goal or 1
        return string.format("Suppress %d / %d hostiles · %s", prog, goal, k.issuerLabel or "?"), HULL_LOW
    elseif ContractBoard.carries(k.kind) then
        local hold = PlayerCargo:get()
        local have = k.itemId and hold:count(k.itemId) or 0
        local dest = k.destLabel or "?"
        local destSystem = k.destSystem and game.galaxy and game.galaxy.systems[k.destSystem]
        if destSystem and k.destSystem ~= game.currentSystemId then
            dest = dest .. ", " .. destSystem.name
        end
        if have < (k.units or 0) then
            return string.format("Missing cargo (%d/%d) · %s", have, k.units or 0, dest), HULL_BAD
        end
        return "Deliver → " .. dest, SHIELD
    else
        local hold = PlayerCargo:get()
        local have = k.itemId and hold:count(k.itemId) or 0
        local need = k.units or 0
        local issuer = k.issuerLabel or "?"
        if have >= need then
            return "Ready — return to " .. issuer, HULL_OK
        end
        return string.format("%d / %d in hold · %s", have, need, issuer), DIM
    end
end

---@param game Meridian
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
    Gui:text(tostring(#contracts), E.mono(E.type.mono), DIM)
    Gui:endContainer()

    for _, k in ipairs(contracts) do
        local kc = ContractBoard.KIND_COLORS and ContractBoard.KIND_COLORS[k.kind]
        local titleColor = kc and E.rgb(kc, 1) or TEXT
        local statusText, statusColor = contractStatus(game, k)
        local left = k.expiresAt and (k.expiresAt - now) or nil

        Gui:beginVerticalContainer()
        Gui:setFixedWidth(WIDTH)
        Gui:setSpacing(2)

        local clockText = left and formatClock(left) or nil
        local clockColor = left and (left < 120 and HULL_BAD or (left < 300 and HULL_LOW or DIM)) or DIM
        E.splitRow(WIDTH, k.title or "Contract", clockText, {
            leftFont = E.font(E.type.body, "medium"),
            leftColor = titleColor,
            rightFont = E.mono(E.type.mono),
            rightColor = clockColor,
        })

        E.cell(statusText, WIDTH, E.font(12), statusColor)
        Gui:endContainer()
    end

    Gui:endContainer()
end

--- Where a bounty's target is, as its second line.
---@param game Meridian
---@param k BountyContract
---@return string text, Color color
local function bountyStatus(game, k)
    if k.revenge then return "Hunting you", HULL_BAD end
    if not k.systemId or k.systemId == game.currentSystemId then
        if not k.record or k.record.dead or k.record.removed then return "Last seen in this system", HULL_LOW end
        -- What the sensors make of it (Meridian:mapNpcs): in range, a
        -- signal, or only where it was last seen and by whom
        local seen = k.sighting
        if seen and seen.kind == "identified" then return "In sensor range", HULL_BAD end
        if seen and seen.kind == "signal" then
            return string.format("%s signal · position estimated", seen.strength or "Faint"), HULL_LOW
        end
        if seen and seen.kind == "lead" then
            local mins = math.floor((seen.age or 0) / 60)
            local ago = mins < 1 and "just now" or string.format("%d min ago", mins)
            return string.format("Last seen %s · %s", ago, seen.source or "report"), HULL_LOW
        end
        return "In this system", HULL_BAD
    end
    local jumps = BountyBoard.jumpsBetween(game.galaxy, game.currentSystemId, k.systemId)
    local jumpSuffix = jumps and string.format(" · %d jump%s", jumps, jumps == 1 and "" or "s") or ""
    if jumpSuffix ~= "" then
        return fitWithSuffix("In ", k.systemName or "?", jumpSuffix, E.font(12)), DIM
    end
    return "In " .. (k.systemName or "?"), DIM
end

--- The bounties taken, under the contracts: name (with its badge), time
--- left, and where the target is.
---@param game Meridian
local function renderBounties(game)
    local bounties = BountyBoard.contracts
    if not bounties or #bounties == 0 then return end
    if game.windowsShowing and game:windowsShowing() then return end

    local now = game.simTime or 0
    Gui:beginVerticalContainer()
    Gui:setFixedWidth(WIDTH)
    Gui:setSpacing(8)

    Gui:beginHorizontalContainer()
    Gui:setSpacing(8)
    Gui:setChildrenAlignment(AlignHorizontal.Left, AlignVertical.Center)
    E.label("Bounties")
    Gui:text(tostring(#bounties), E.mono(E.type.mono), DIM)
    Gui:endContainer()

    for _, k in ipairs(bounties) do
        local tc = BountyBoard.tierColor(k.tier)
        local statusText, statusColor = bountyStatus(game, k)
        local left = k.expiresAt and (k.expiresAt - now) or nil

        Gui:beginVerticalContainer()
        Gui:setFixedWidth(WIDTH)
        Gui:setSpacing(2)

        local clockText = left and formatClock(left) or nil
        local clockColor = left and (left < 120 and HULL_BAD or (left < 300 and HULL_LOW or DIM)) or DIM
        local callsign = string.format("'%s'", k.callsign or "?")
        local badgeColor = E.rgb(tc, 1)
        E.splitRow(WIDTH, function(availW)
            local f = E.font(E.type.body, "medium")
            Gui:beginHorizontalContainer()
            Gui:setFixedWidth(availW)
            Gui:setClipping(true)
            Gui:setAlignment(AlignHorizontal.Left, AlignVertical.Center)
            Gui:setChildrenAlignment(AlignHorizontal.Left, AlignVertical.Center)
            Gui:setSpacing(6)
            BountyBadge.gui(13, k.tier)
            Gui:text(E.truncate(callsign, f, math.max(16, availW - 19)), f, badgeColor)
            Gui:endContainer()
        end, clockText, {
            rightFont = E.mono(E.type.mono),
            rightColor = clockColor,
        })

        E.cell(statusText, WIDTH, E.font(12), statusColor)
        Gui:endContainer()
    end

    Gui:endContainer()
end

function StatusPanel.render()
    local game = Meridian
    if not (game and game.playerShip and game.playerShip:isValid() and game.isTravelGame and game:isTravelGame())
        or (game.isFlightHudVisible and not game:isFlightHudVisible()
            or (not game.isFlightHudVisible and (game.docked or game.hudHidden))) then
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
    Gui:circle(E.rgb(c, 1), false)
    Gui:endContainer()
    if system then Gui:text(system.name:upper(), E.font(14, "medium"), E.color.text) end
    if level then E.label(level.name) end
    Gui:endContainer()

    -- The system's contest: a thin bar of its shares, the player's brightest
    local Polities = require("Modules.NPC.Polities")
    local shares = Polities:sharesOf(game.currentSystemId or 1) --[[@as { id: string, share: number }[] ]]
    if #shares > 0 then
        local barW = 220
        ---@type number
        local used = 0
        Gui:beginHorizontalContainer()
        Gui:setFixedSize(barW, 3)
        Gui:setSpacing(0)
        for i, sh in ipairs(shares) do
            ---@type number
            local sw = i == #shares and (barW - used) or math.floor(barW * sh.share + 0.5)
            if sw > 0 then
                local _, col = Polities:holderName(sh.id)
                Gui:beginStackContainer()
                Gui:setFixedSize(sw, 3)
                Gui:setBackgroundColor(E.rgb(col, sh.id == Polities.PLAYER and 1 or 0.6))
                Gui:endContainer()
                used = used + sw
            end
        end
        Gui:endContainer()
        local mine = Polities:shareOf(game.currentSystemId or 1, Polities.PLAYER)
        if mine >= 0.005 then
            Gui:text(string.format("System Influence: %d%%", math.floor(mine * 100 + 0.5)), E.font(E.type.caption), E.color.dim)
        end
    end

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
            Gui:setBackgroundColor(E.alpha(E.color.teal, homeHover and 0.22 or 0.12))
        end
        Gui:text("Home", E.mono(E.type.mono, true), (homeHover or game.pendingHomeDock) and E.color.teal or E.color.sub)
        Gui:text(tostring(game.homeStation.name), E.font(12, "medium"),
            (homeHover or game.pendingHomeDock) and E.color.text or E.color.sub)
        Gui:endContainer()
        if homeHover and Input:mouse():isPressed(MouseControl.Left) then
            homeClicked = true
        end
    end

    Gui:endContainer()
    if not (game.windowsShowing and game:windowsShowing()) then
        require("UI.HmGui.Views.Gameplay.AcademyView").tracker(WIDTH)
    end
    renderContracts(game)
    renderBounties(game)
    Gui:endContainer()
    Gui:endContainer()

    if homeHover then require("Input.UIMouse").claim() end
    if homeClicked then
        require("Shared.Audio.Sfx").play("ui_click", 0.7)
        game:navigateHome()
    end
end

return StatusPanel
