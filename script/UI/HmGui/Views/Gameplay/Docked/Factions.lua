-- The Factions screen of the docked station screens (doc/script/docked-screens.md):
-- - **Factions**, as realms: each liege with its sub-factions under it and their loyalty, each with
--   its kind, its stations, ships and colonies here, what it governs (the system, planets) and its levy,
--   how it stands toward the player (or the player's faction), the player's standing with its realm and
--   their legal status there (`Reputation`, doc/script/law.md), and whom it is at war with;
-- - **Your faction**: the charter (its fee, the governor here and its levy) or, once chartered, its
--   liege, loyalty, the levy paid and the standing toward the liege, and independence with what it
--   would bring; and either way the service of the realm here (`PlayerCommission`), joined or resigned;
-- - **Colonies** here: each one's planet, owner, size and people, and what its port needs;
-- - **Relations** of the faction that owns this station toward each other faction.
-- The screen fits the window: the factions, colonies and relations show as many as fit (`Style.beginList`)
-- and the wheel scrolls the rest, and a long name is cut at its column's edge.
-- Data: `FactionManager`, `TerritoryManager`, `PlayerFaction` (doc/script/factions.md), `ColonyInfo`
-- (doc/script/colonies.md).

local Registry = require("Core.ECS.Registry")
local Style = require("UI.HmGui.Views.Gameplay.Docked.Style")
local Factions = require("Modules.Factions.Components")
local NameComponent = require("Modules.Core.Components.NameComponent")
local FactionManager = require("Modules.Factions.Managers.FactionManager")
local TerritoryManager = require("Modules.Factions.Managers.TerritoryManager")
local PlayerFaction = require("Modules.Player.Managers.PlayerFaction")
local PlayerManager = require("Modules.Player.Managers.PlayerManager")
local AccountManager = require("Modules.Economy.Managers.AccountManager")
local ColonyInfo = require("Modules.Colonies.ColonyInfo")
local Reputation = require("Modules.Factions.Managers.Reputation")
local Commissions = require("Modules.Factions.Managers.Commissions")
local LiveHistory = require("Modules.Strategy.Systems.LiveHistorySystem")

local C = Style.Color
local F = Style.Font

local FactionsScreen = {}

-- The list's columns' widths; the faction's own column takes the rest.
local W = { stations = 70, ships = 60, colonies = 100, gap = 20, governs = 160, toward = 110, standing = 130,
    war = 150, talk = 74 }
local COLUMNS = { { "Faction", nil }, { "Stations", W.stations, AlignHorizontal.Right },
    { "Ships", W.ships, AlignHorizontal.Right }, { "Colonies", W.colonies, AlignHorizontal.Right }, { "", W.gap },
    { "Governs", W.governs }, { "Toward you", W.toward, AlignHorizontal.Center }, { "Your standing", W.standing },
    { "At war with", W.war }, { "", W.talk } }
-- The rows' heights (without their rules), and the most colonies shown before the wheel scrolls them.
local FACTION_H, COLONY_H, RELATION_H = 52, 66, 48
local COLONY_ROWS = 3
-- The right-hand column's width and the space between the screen's panels.
local SIDE_W, GAP = 520, 16
local BAR_W = 260
local NOTE_SWORN = "Factions at war attack each other's ships and stations. A liege takes its sub-factions' side, and"
    .. " a realm's traders pay its markets the domestic tax."
local NOTE_INDEPENDENT = "You fly as an independent: the factions are neutral toward you and marauders attack you."
    .. " Charter a faction of your own to join a realm."
local NOTE_SERVING = "You serve %s: its enemies are yours, and marauders attack you."
    .. " Charter a faction of your own and it swears to that realm."
local NOTE_CHARTER = "Chartered here, your faction swears to %s: its markets charge you the domestic tax,"
    .. " it takes your side when you are attacked, and it takes its levy of what you earn."
local NOTE_WAR = "Declaring independence now means war: you have %s here against its %d."
local NOTE_SPLIT = "Declaring independence now is a cold split: with %s here against its %d, it lets you go,"
    .. " cooler toward you; its markets charge you the foreign tax again."
local LOYALTY_W = 90
local INDENT = 28

-- The kinds' names, by `Enums.FactionType`.
local KINDS = {
    [Enums.FactionType.Player] = "Your faction",
    [Enums.FactionType.Corporation] = "Corporation", [Enums.FactionType.TradingGuild] = "Trading guild",
    [Enums.FactionType.Kingdom] = "Kingdom", [Enums.FactionType.DemocraticUnion] = "Democratic union",
    [Enums.FactionType.TribalUnion] = "Tribal union", [Enums.FactionType.Empire] = "Empire",
    [Enums.FactionType.Marauders] = "Marauders",
}

---@param faction Entity
---@return string
local function nameOf(faction)
    return faction:get(Factions.Faction):getName()
end

---Each faction's stations and ships: faction id -> count.
---@return table<integer, integer> stations, table<integer, integer> ships
local function counts()
    local spawner = require("Modules.Spawning.Systems.SpawnerSystem")
    local stations, ships = {}, {}
    for _, entry in ipairs(spawner:getStations()) do
        local faction = FactionManager:factionOf(entry.entity)
        if faction then stations[faction.id] = (stations[faction.id] or 0) + 1 end
    end
    for _, entry in ipairs(spawner:getAgents()) do
        local faction = FactionManager:factionOf(entry.entity)
        if faction then ships[faction.id] = (ships[faction.id] or 0) + 1 end
    end
    local ship = PlayerManager:getShip()
    local own = ship and FactionManager:factionOf(ship)
    if own then ships[own.id] = (ships[own.id] or 0) + 1 end
    return stations, ships
end

---What each faction governs here, as text: "the system", planets by name. Faction id -> text.
---@return table<integer, string>
local function governed()
    local out, planets = {}, {}
    local system = TerritoryManager:systemGovernor()
    if system then out[system.id] = "the system" end
    for planetId, factionId in pairs(TerritoryManager.planets) do
        local planet = Registry:getEntityById(planetId)
        local name = planet and planet:get(NameComponent)
        local list = planets[factionId] or {}
        planets[factionId] = list
        list[#list + 1] = name and name:getOwnName() or "a planet"
    end
    for factionId, list in pairs(planets) do
        table.sort(list)
        local text = table.concat(list, ", ")
        out[factionId] = out[factionId] and (out[factionId] .. ", " .. text) or text
    end
    return out
end

---The factions as realms: each faction sworn to no one here (or to a liege not here), then those
---sworn to it under it, depth first. Each row `{ faction, depth }`.
---@param all Entity[]
---@return { faction: Entity, depth: integer }[]
local function realms(all)
    local subjects, tops = {}, {}
    for _, faction in ipairs(all) do
        local liege = FactionManager:liegeOf(faction)
        if liege then
            subjects[liege.id] = subjects[liege.id] or {}
            table.insert(subjects[liege.id], faction)
        else
            tops[#tops + 1] = faction
        end
    end
    local rows, seen = {}, {}
    local function add(faction, depth)
        if seen[faction.id] then return end
        seen[faction.id] = true
        rows[#rows + 1] = { faction = faction, depth = depth }
        for _, sub in ipairs(subjects[faction.id] or {}) do add(sub, depth + 1) end
    end
    for _, faction in ipairs(tops) do add(faction, 0) end
    -- A ring would leave its members out: they come last, flat.
    for _, faction in ipairs(all) do add(faction, 0) end
    return rows
end

---A bar `width` wide from 0 to 1, filled to `value` in `color`.
local function fillBar(value, width, color)
    Gui:beginStackContainer()
    Gui:setFixedSize(width, 6)
    Style.rect(nil, 6, C.Line3)
    local v = math.max(0, math.min(1, value))
    if v > 0.005 then
        Gui:rect()
        Gui:setFixedSize(width * v, 6)
        Gui:setBackgroundColor(color)
    end
    Gui:endContainer()
end

---A disposition bar `BAR_W` wide: a track from -1 to 1 with a stub from the middle to the value, red
---below 0 and green above.
---@param value number
local function dispositionBar(value)
    local v = math.max(-1, math.min(1, value))
    Gui:beginStackContainer()
    Gui:setFixedSize(BAR_W, 10)
    Style.rect(nil, 4, C.Line3)
    Gui:setVerticalAlignment(AlignVertical.Center)
    local from, to = math.min(0, v), math.max(0, v)
    if to - from > 0.005 then
        Gui:rect()
        Gui:setFixedSize(BAR_W * (to - from) / 2, 4)
        Gui:setBackgroundColor(v < 0 and C.Down or C.Up)
        Gui:setMarginLeft(BAR_W * (from + 1) / 2)
        Gui:setVerticalAlignment(AlignVertical.Center)
    end
    Gui:rect()
    Gui:setFixedSize(1, 10)
    Gui:setBackgroundColor(C.Ink3)
    Gui:setMarginLeft(BAR_W / 2)
    Gui:setVerticalAlignment(AlignVertical.Center)
    Gui:endContainer()
end

---How a faction stands toward the player: a chip.
---@param faction Entity
local function standingChip(faction)
    local stance = PlayerFaction:stanceOf(faction)
    if stance == "own" then
        Style.chip("YOU", C.Cyan, C.HoloDim)
    elseif stance == "liege" then
        Style.chip("YOUR LIEGE", C.Cyan, C.HoloDim)
    elseif stance == "hostile" then
        Style.chip("HOSTILE", C.DownInk, C.DownDim)
    elseif stance == "friendly" then
        Style.chip("FRIENDLY", C.Up)
    else
        Style.chip("NEUTRAL", C.Ink2)
    end
end

---The player's standing with a faction's realm (its level; a dash for a realm the history doesn't
---know) over their legal status there, when it is one: a fine or a bounty.
---@param faction Entity
local function standingCell(faction)
    local level, value, history = Reputation:levelAt(faction)
    local status, row = Reputation:statusAt(faction)
    local color = C.Ink2
    if level.name == "Hostile" or level.name == "Unfriendly" then color = C.DownInk
    elseif level.name == "Friendly" or level.name == "Allied" then color = C.Up end
    Gui:beginVerticalContainer()
    Gui:setFixedWidth(W.standing)
    Gui:setSpacing(2)
    Style.text(history and string.format("%s %+.2f", level.name, value) or "—", 12, color, F.Regular)
    if status == "fined" then
        Style.text(string.format("fined %d", row.fine), 11, C.Warn, F.Regular)
    elseif status == "wanted" or status == "hunted" then
        Style.text(string.format("%s %d", status, math.floor(row.bounty)), 11, C.DownInk, F.Regular)
    end
    Gui:endContainer()
end

---A faction's own column: its colour, name and kind (and its liege when that isn't here), and its
---loyalty when sworn, indented under its liege. It takes what the other columns leave and asks for no
---width (see `Style.rect`), so a long name is cut at its edge rather than widening the list.
---@param faction Entity
---@param depth integer how deep under its top liege
local function factionName(faction, depth)
    local data = faction:get(Factions.Faction)
    local allegiance = faction:get(Factions.Allegiance)
    Gui:beginHorizontalContainer()
    Gui:setFixedWidth(0)
    Gui:setHorizontalAlignment(AlignHorizontal.Stretch)
    Gui:setSpacing(10)
    Gui:setChildrenVerticalAlignment(AlignVertical.Center)
    if depth > 0 then
        Style.gap(INDENT * (depth - 1) + 6, 1)
        Style.rect(INDENT - 12, 1, C.Line2)
    end
    local color = data:getColor()
    Style.rect(4, 30, color and Color(color.r, color.g, color.b, 1) or C.Ink3)
    Gui:beginVerticalContainer()
    Gui:setSpacing(2)
    Style.text(data:getName(), 14, C.Ink, F.Medium)
    local kind = KINDS[data:getType()] or ""
    if allegiance and not FactionManager:liegeOf(faction) then
        kind = string.format("%s · sworn to %s", kind, allegiance:getLiegeName() or "a liege")
    end
    Style.text(kind, 11, C.Ink3, F.Regular)
    if allegiance then
        Gui:beginHorizontalContainer()
        Gui:setSpacing(6)
        Gui:setChildrenVerticalAlignment(AlignVertical.Center)
        fillBar(allegiance:getLoyalty(), LOYALTY_W, allegiance:getLoyalty() < 0.35 and C.Down or C.Up)
        Style.text(string.format("loyalty %d%%", math.floor(allegiance:getLoyalty() * 100 + 0.5)), 10, C.Ink3,
            F.Regular)
        Gui:endContainer()
    end
    Gui:endContainer()
    Gui:endContainer()
end

---Whom a faction is at war with, its enemies' names; nil for no one.
---@param faction Entity
---@param all Entity[]
---@return string|nil
local function enemiesText(faction, all)
    local enemies = {}
    for _, other in ipairs(all) do
        if other.id ~= faction.id and FactionManager:isHostile(faction, other) then
            enemies[#enemies + 1] = nameOf(other)
        end
    end
    return #enemies > 0 and table.concat(enemies, ", ") or nil
end

---What a faction governs here with its levy, or nil for nothing.
---@param faction Entity
---@param governs table<integer, string> `governed()`
---@return string|nil
local function governsText(faction, governs)
    local text = governs[faction.id]
    if not text then return nil end
    return string.format("%s · levy %d%%", text, math.floor(TerritoryManager:levyOf(faction) * 100 + 0.5))
end

---A faction's row in the list: its own column, then its stations, ships and colonies here, what it
---governs, how it stands toward the player, the player's standing there and whom it is at war with.
---@param faction Entity
---@param depth integer
---@param facts { all: Entity[], stations: table, ships: table, settled: table, governs: table, own: Entity|nil }
local function factionRow(faction, depth, facts)
    Gui:beginHorizontalContainer()
    Gui:setFixedHeight(FACTION_H)
    Gui:setPadding(16, 0)
    Gui:setChildrenVerticalAlignment(AlignVertical.Center)
    factionName(faction, depth)
    Style.cell(tostring(facts.stations[faction.id] or 0), W.stations, 14, C.Ink, F.Number, AlignHorizontal.Right)
    Style.cell(tostring(facts.ships[faction.id] or 0), W.ships, 14, C.Ink, F.Number, AlignHorizontal.Right)
    local s = facts.settled[faction.id]
    Style.cell(s and string.format("%d · %s", s.count, ColonyInfo.people(s.people)) or "—", W.colonies, 14,
        s and C.Ink or C.Ink3, F.Number, AlignHorizontal.Right)
    local governs = governsText(faction, facts.governs)
    Style.gap(W.gap, 1)
    Style.cell(governs or "—", W.governs, 12, governs and C.Ink2 or C.Ink3, F.Regular)
    Gui:beginStackContainer()
    Gui:setFixedWidth(W.toward)
    standingChip(faction)
    Gui:setAlignment(AlignHorizontal.Center, AlignVertical.Center)
    Gui:endContainer()
    standingCell(faction)
    local enemies = enemiesText(faction, facts.all)
    Style.cell(enemies or "no one", W.war, 13, enemies and C.Ink2 or C.Ink3, F.Regular)
    -- A realm of the history: its leader can be talked to (`TalkScreen`).
    local realm = LiveHistory.factionOf[faction.id]
    if realm and realm > 0 and not (facts.own and faction.id == facts.own.id) then
        if Style.button("TALK", W.talk, 28, Style.Button.Plain, 12) then
            require("Modules.Map.Screens.RealmsPage").open(realm, true)
        end
    else
        Style.gap(W.talk, 1)
    end
    Gui:endContainer()
    Style.rule()
end

---The factions as realms, as many as fit; the wheel scrolls the rest.
---@param ctx DockedContext
---@param all Entity[]
---@param own Entity|nil
---@param colonies ColonyInfoEntry[]
local function drawList(ctx, all, own, colonies)
    local stations, ships = counts()
    -- Each faction's colonies here and their people: faction id -> { count, people }.
    local settled = {}
    for _, info in ipairs(colonies) do
        if info.owner then
            local s = settled[info.owner.id] or { count = 0, people = 0 }
            s.count, s.people = s.count + 1, s.people + info.people
            settled[info.owner.id] = s
        end
    end
    local facts = { all = all, stations = stations, ships = ships, settled = settled, governs = governed(),
        own = own }
    Style.beginPanel(nil, nil)
    Style.panelHead("Factions", string.format("%d", #all))
    Style.columnHeads(COLUMNS)
    local rows = realms(all)
    local first, last = Style.beginList("factions", #rows, FACTION_H + 1)
    for i = first, last do factionRow(rows[i].faction, rows[i].depth, facts) end
    Style.endList("factions")
    Gui:beginVerticalContainer()
    Gui:setPadding(16, 12)
    -- As wide as the list's rows, inside the panel's border.
    local width = ctx.width - SIDE_W - GAP - 2 - 2 * 16
    local served = FactionManager:served()
    Style.wrapped(own and NOTE_SWORN or served and string.format(NOTE_SERVING, nameOf(served)) or NOTE_INDEPENDENT, 12,
        C.Ink3, F.Regular, width)
    Gui:endContainer()
    Style.endPanel()
end

---A share as a whole percentage.
---@param value number
---@return string
local function percent(value)
    return string.format("%d%%", math.floor(value * 100 + 0.5))
end

---A label and a value on one line.
local function line(label, value, color)
    Gui:beginHorizontalContainer()
    Gui:setHorizontalAlignment(AlignHorizontal.Stretch)
    Style.text(label, 12, C.Ink3, F.Regular)
    Style.fill()
    Style.text(value, 13, color or C.Ink, F.Medium)
    Gui:endContainer()
end

---A line with a button at its end; whether it was clicked.
---@param text string
---@param color any
---@param label string The button's
---@return boolean clicked
local function actionLine(text, color, label)
    Gui:beginHorizontalContainer()
    Gui:setHorizontalAlignment(AlignHorizontal.Stretch)
    Gui:setChildrenVerticalAlignment(AlignVertical.Center)
    Style.cutText(text, 12, color, F.Regular)
    Style.gap(12, 1)
    local clicked = Style.button(label, 180, 28, Style.Button.Plain, 12)
    -- The button's border sits outside its width: without room for it the panel's edge cuts it off.
    Style.gap(2 * Style.borderSize(1), 1)
    Gui:endContainer()
    return clicked
end

---A pirate realm's protection, at its own stations: what is left of the player's pass, and buying one.
---@param ctx DockedContext
local function drawProtection(ctx)
    local PirateRealmSystem = require("Modules.Factions.Systems.PirateRealmSystem")
    local offer = PirateRealmSystem:offerAt(ctx.station)
    if not offer then return end
    local minutes = math.floor(offer.seconds / 60)
    local text = offer.left and string.format("Protected by %s · %d min left", offer.name, math.ceil(offer.left / 60))
        or string.format("%s · protection, %d min", offer.name, minutes)
    local label = string.format("PAY %s CR", Style.thousands(offer.credits))
    if actionLine(text, offer.left and C.UpInk or C.Warn, label) then
        local till, why = PirateRealmSystem:buyPass(ctx.station)
        ctx.notify(till and string.format("%s's raiders spare your ships", offer.name)
            or ("Can't pay: " .. tostring(why)))
    end
end

---The service of the realm here: joining it, or the player's rank and what they are owed, and resigning.
---@param ctx DockedContext
local function drawService(ctx)
    local PlayerCommission = require("Modules.Player.Managers.PlayerCommission")
    if PlayerCommission:serves() then
        local text = string.format("%s · %s", Commissions.RANKS[PlayerCommission:rankNow()], PlayerCommission.name)
        local due = math.floor(PlayerCommission.due or 0)
        if due >= 1 then text = string.format("%s · owes you %s cr", text, Style.thousands(due)) end
        if actionLine(text, C.UpInk, "RESIGN") then
            PlayerCommission:resign()
            ctx.notify("You serve no one now")
        end
        return
    end
    local entry, why = PlayerCommission:offerAt(ctx.station)
    if not entry then return end
    local name = nameOf(entry.entity)
    if why then
        Style.cutText(string.format("Service with %s: %s", name, why), 12, C.Ink3, F.Regular)
        return
    end
    -- A line of its own: a long name may cut the next one short.
    local own = PlayerCommission:toSwear()
    if own then Style.cutText("Joining, your faction swears to them", 12, C.Warn, F.Regular) end
    if actionLine("Service with " .. name, C.Ink2, "TAKE A COMMISSION") then
        local joined, reason = PlayerCommission:join(ctx.station)
        ctx.notify(joined and ("You serve " .. name .. (own and ", and so does your faction" or ""))
            or ("Can't join: " .. tostring(reason)))
    end
end

---What the player owes the law that can be settled here, each with its button.
---@param ctx DockedContext
local function drawDues(ctx)
    local LawSystem = require("Modules.Factions.Systems.LawSystem")
    local dues = LawSystem:duesAt(ctx.station)
    if #dues == 0 then return end
    Style.text("The law", 12, C.Ink3, F.Regular)
    for _, due in ipairs(dues) do
        local what = due.factor == 1 and "owed" or string.format("bounty ×%.1f", due.factor)
        local clicked = actionLine(string.format("%s · %s", due.name, what),
            (due.status == "wanted" or due.status == "hunted") and C.DownInk or C.Warn,
            string.format("SETTLE %s CR", Style.thousands(due.credits)))
        if clicked then
            local paid, why = LawSystem:settle(due.realm, ctx.station)
            ctx.notify(paid and string.format("Settled %s cr with %s", Style.thousands(paid), due.name)
                or ("Can't settle: " .. tostring(why)))
        end
    end
end

---@param ctx DockedContext
---@param own Entity|nil
local function drawYours(ctx, own)
    Style.beginPanel(SIDE_W, false)
    Style.panelHead("Your faction", own and nameOf(own) or "none")
    Gui:beginVerticalContainer()
    Gui:setPadding(20, 16)
    Gui:setSpacing(10)
    if not own then
        local governor = TerritoryManager:governorOf(ctx.station)
        line("Charter fee", Style.thousands(PlayerFaction.charterFee) .. " cr")
        line("Governor here", governor and nameOf(governor) or "no one")
        -- One in a realm's service swears to that realm, wherever they charter. One swears to no pirate
        -- realm: it is everyone's enemy.
        local served = FactionManager:served()
        local liege = served or governor and not FactionManager:isMarauders(governor) and governor or nil
        if liege then
            line(served and "Your realm's levy of your earnings" or "Its levy of your earnings",
                percent(TerritoryManager:levyOf(liege)))
        end
        Style.wrapped(liege and string.format(NOTE_CHARTER, served and nameOf(served) or "the governor")
            or "Chartered here, your faction stands alone.", 12, C.Ink2, F.Regular, 470)
        local why = PlayerFaction:whyNot(ctx.station)
        local look = why and Style.Button.Off or Style.Button.Primary
        if Style.button("CHARTER A FACTION", 220, 34, look, 13) and not why then
            local faction, reason = PlayerFaction:charter(ctx.station)
            ctx.notify(faction and ("Chartered " .. nameOf(faction)) or ("Can't charter: " .. tostring(reason)))
        end
        if why then Style.text(why, 11, C.Ink3, F.Regular) end
    else
        local liege = PlayerFaction:liege()
        local allegiance = own:get(Factions.Allegiance)
        line("Liege", liege and nameOf(liege) or (allegiance and allegiance:getLiegeName()) or "none")
        if allegiance then
            Gui:beginHorizontalContainer()
            Gui:setHorizontalAlignment(AlignHorizontal.Stretch)
            Gui:setChildrenVerticalAlignment(AlignVertical.Center)
            Style.text("Loyalty", 12, C.Ink3, F.Regular)
            Style.fill()
            fillBar(allegiance:getLoyalty(), 160, C.Up)
            Gui:endContainer()
        end
        if liege then
            line("Levy of your earnings", percent(TerritoryManager:levyOf(liege)))
            line("Levy paid", Style.thousands(math.floor(PlayerFaction.levyPaid or 0)) .. " cr")
            Style.text("Standing toward your liege", 12, C.Ink3, F.Regular)
            dispositionBar(FactionManager:relation(own, liege))
            local war, ships, theirs = PlayerFaction:independenceOutlook()
            local yours = ships == 1 and "1 ship" or string.format("%d ships", ships)
            Style.wrapped(string.format(war and NOTE_WAR or NOTE_SPLIT, yours, theirs), 12,
                war and C.DownInk or C.Ink2, F.Regular, 470)
            if Style.button("DECLARE INDEPENDENCE", 240, 34, Style.Button.Plain, 13) then
                local atWar = PlayerFaction:declareIndependence()
                ctx.notify(atWar and "Independent — and at war with your former liege" or "Independent")
            end
        else
            Style.wrapped("Your faction is sworn to no one here.", 12, C.Ink2, F.Regular, 470)
        end
        local player = PlayerManager:getPlayer()
        if player then line("Your credits", Style.thousands(math.floor(AccountManager:balanceOf(player))) .. " cr") end
    end
    drawService(ctx)
    drawDues(ctx)
    drawProtection(ctx)
    Gui:endContainer()
    Style.endPanel()
end

---The colonies here, the most people first: each one's planet and owner, its size and people, and
---what its port needs (and holds of it). The first few show; the wheel scrolls the rest.
---@param colonies ColonyInfoEntry[]
local function drawColonies(colonies)
    if #colonies == 0 then return end
    Style.beginPanel(SIDE_W, false)
    Style.panelHead("Colonies", string.format("%d", #colonies))
    local first, last = Style.beginList("colonies", #colonies, COLONY_H + 1, COLONY_ROWS)
    for i = first, last do
        local info = colonies[i]
        Gui:beginVerticalContainer()
        Gui:setFixedHeight(COLONY_H)
        Gui:setPadding(16, 0)
        Gui:setSpacing(4)
        Gui:setChildrenVerticalAlignment(AlignVertical.Center)
        Gui:beginHorizontalContainer()
        Gui:setHorizontalAlignment(AlignHorizontal.Stretch)
        Gui:setChildrenVerticalAlignment(AlignVertical.Center)
        local color = info.owner and info.owner:get(Factions.Faction):getColor()
        Style.rect(4, 16, color and Color(color.r, color.g, color.b, 1) or C.Ink3)
        Style.gap(8, 1)
        Style.text(info.planetName, 13, C.Ink, F.Medium)
        Style.fill()
        Style.text(string.format("%s · %s", info.sizeName, ColonyInfo.people(info.people)), 13, C.Ink2, F.Number)
        Gui:endContainer()
        Style.text(string.format("%s · port %s", info.ownerName, info.port), 11, C.Ink3, F.Regular)
        Style.text("Needs " .. ColonyInfo.needsText(info), 11, C.Ink2, F.Regular)
        Gui:endContainer()
        Style.rule()
    end
    Style.endList("colonies")
    Style.endPanel()
end

---The relations of the station owner's faction toward each other faction, in the height the panels
---above leave; the wheel scrolls the rest.
---@param owner Entity|nil The faction that owns the station
---@param all Entity[]
local function drawRelations(owner, all)
    Style.beginPanel(SIDE_W, nil)
    Style.panelHead("Relations", owner and nameOf(owner) or "independent station")
    if not owner then
        Gui:beginVerticalContainer()
        Gui:setPadding(20, 18)
        Style.wrapped("This station belongs to no faction.", 14, C.Ink2, F.Regular, 460)
        Gui:endContainer()
        Style.fill()
    else
        local others = {}
        for _, other in ipairs(all) do
            if other.id ~= owner.id then others[#others + 1] = other end
        end
        local first, last = Style.beginList("relations", #others, RELATION_H + 1)
        for i = first, last do
            local other = others[i]
            local value = FactionManager:relation(owner, other)
            local hostile = FactionManager:isHostile(owner, other)
            Gui:beginVerticalContainer()
            Gui:setFixedHeight(RELATION_H)
            Gui:setPadding(16, 0)
            Gui:setSpacing(6)
            Gui:setChildrenVerticalAlignment(AlignVertical.Center)
            Gui:beginHorizontalContainer()
            Gui:setHorizontalAlignment(AlignHorizontal.Stretch)
            Gui:setSpacing(12)
            Style.cutText(nameOf(other), 13, C.Ink, F.Medium)
            Style.text(string.format("%+.2f", value), 13, hostile and C.DownInk or C.Ink2, F.Number)
            Gui:endContainer()
            dispositionBar(value)
            Gui:endContainer()
            Style.rule()
        end
        Style.endList("relations")
    end
    Style.endPanel()
end

---Draws the Factions screen into the content area.
---@param ctx DockedContext
function FactionsScreen.draw(ctx)
    local all = FactionManager:all()
    local own = PlayerFaction:get()
    local colonies = ColonyInfo.all()
    Gui:beginVerticalContainer()
    Gui:setAlignment(AlignHorizontal.Stretch, AlignVertical.Stretch)
    Gui:setSpacing(GAP)
    Style.text("FACTIONS", 22, C.Ink, F.Semibold)
    Gui:beginHorizontalContainer()
    Gui:setAlignment(AlignHorizontal.Stretch, AlignVertical.Stretch)
    Gui:setSpacing(GAP)
    drawList(ctx, all, own, colonies)
    Gui:beginVerticalContainer()
    Gui:setVerticalAlignment(AlignVertical.Stretch)
    Gui:setSpacing(GAP)
    drawYours(ctx, own)
    drawColonies(colonies)
    drawRelations(ctx.station and FactionManager:factionOf(ctx.station), all)
    Gui:endContainer()
    Gui:endContainer()
    Gui:endContainer()
end

return FactionsScreen
