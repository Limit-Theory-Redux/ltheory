local MapStyle = require("Modules.Map.MapStyle")
local MapBattles = require("Modules.Map.MapBattles")
local MapOutliner = require("Modules.Map.MapOutliner")
local OutlinerRows = require("Modules.Map.OutlinerRows")
local MapActions = require("Input.ActionBindings.MapActions")
local PlayerAssets = require("Modules.Player.Managers.PlayerAssets")
local PlayerFleet = require("Modules.Player.Managers.PlayerFleet")
local PlayerWings = require("Modules.Player.Managers.PlayerWings")
local CommandList = require("Modules.Player.Managers.CommandList")
local FarAssets = require("Modules.Player.Managers.FarAssets")
local FleetOdds = require("Modules.Player.Managers.FleetOdds")

-- What the player does with the Command screen's list (`MapOutliner`) and with ships by the mouse (doc/script/map.md,
-- "Command"): clicks on its rows, drags of ships and wings onto each other and onto things on the map, the menus a
-- right click opens there, and the names typed into it.
--
-- `pick` is the row the card at the left is about, when that is no single thing on the map (a wing, a mission, a
-- project, a system elsewhere); it goes when the player selects something else.

local DOUBLE_CLICK_SECONDS = 0.35
-- How far the pointer moves with the button held before it drags (pixels at scale 1).
local DRAG_MIN_PX = 6
-- What a quick order is called at the cursor.
local QUICK_NAMES = { attack = "ATTACK", guard = "GUARD", dock = "DOCK", follow = "FOLLOW", jump = "JUMP" }
-- How far from the star ships can be sent to a point, in radii of the system as the map frames it.
local MOVE_REACH = 2
-- The most characters typed into the list's search.
local FIND_LENGTH = 24

-- Keys that type, and what they type without and with Shift.
local TYPED = { [Button.KeyboardSpace] = { " ", " " }, [Button.KeyboardMinus] = { "-", "-" },
    [Button.KeyboardQuote] = { "'", "'" }, [Button.KeyboardPeriod] = { ".", "." } }
for c in ("ABCDEFGHIJKLMNOPQRSTUVWXYZ"):gmatch(".") do TYPED[Button["Keyboard" .. c]] = { c:lower(), c } end
for n = 0, 9 do TYPED[Button["KeyboardKey" .. n]] = { tostring(n), tostring(n) } end

---@param n integer
---@return string
local function shipsText(n) return OutlinerRows.counted(n, "ship") end

---@param MapView table
return function(MapView)
    local sameTarget = MapView.sameTarget

    -- The pick -------------------------------------------------------------------------------

    ---Makes a row of the list what the card is about.
    ---@param row { kind: string, key: string, wing: integer|nil }|nil
    function MapView:setPick(row)
        self.listPicked = row and { kind = row.kind, key = row.key, wing = row.wing, selection = self.selected } or nil
    end

    ---The row the card is about, while the selection is still the one it was picked with.
    ---@return { kind: string, key: string, wing: integer|nil }|nil
    function MapView:listPick()
        local pick = self.listPicked
        if not pick then return nil end
        if pick.selection ~= self.selected and not sameTarget(pick.selection, self.selected) then
            self.listPicked = nil
            return nil
        end
        return pick
    end

    ---Selects a row's thing on the map of the player's system.
    ---@param entity Entity|{ id: integer }
    local function selectOnMap(self, entity)
        if self.away then
            self:showSystem(self.here)
            self:scanBodies()
        end
        self:selectEntity(entity)
        if self.selected then self:select(self.selected) end
    end

    ---Picks a row as a click does: a ship to take orders (with `add`, beside those picked), a wing with all its
    ---ships, or whatever else it stands for. One already picked is taken out by `add`.
    ---@param row OutlinerRow
    ---@param add boolean|nil
    function MapView:pickRow(row, add)
        if row.kind == "wing" then
            if add then
                local ships = PlayerFleet:selected()
                for _, ship in ipairs(row.ships) do ships[#ships + 1] = ship end
                PlayerFleet:select(ships)
                self.listPicked = nil
                if row.ships[1] then self:selectEntity(row.ships[1], true) end
                return
            end
            PlayerFleet:select(row.ships, row.wing)
            if self.away then
                self:showSystem(self.here)
                self:scanBodies()
            end
            if row.ships[1] then self:selectEntity(row.ships[1], true) else self.selected = nil end
            self:setPick(row)
        elseif row.kind == "ship" then
            self.listPicked = nil
            local at = row.entity
            if not add then
                PlayerFleet:select({ at })
            elseif not PlayerFleet:togglePicked(at) then
                -- Taken out: the card is about one that is still picked.
                local left = PlayerFleet:selected()
                at = left[#left]
            end
            if at then selectOnMap(self, at) else self:select(nil) end
        elseif row.entity then
            selectOnMap(self, row.entity)
        elseif row.kind == "project" or row.kind == "mission" or row.kind == "far" then
            self.selected = nil
            self:setPick(row)
        end
    end

    ---Picks every ship from the row clicked last to this one, as the list has them now, with those that were picked
    ---when that row was clicked. With ships picked elsewhere since (the map, a group key) it goes from the last of them.
    ---@param row OutlinerRow
    function MapView:pickRange(row)
        local from = self.rangeFrom
        if not from or from.selection ~= PlayerFleet.selection then
            local picked = PlayerFleet:selected()
            from = { key = #picked > 0 and CommandList.assetKey(picked[#picked]) or nil, ships = picked }
        end
        local rows = MapOutliner.model(self.overlay).rows
        local first, last = nil, nil
        for i, other in ipairs(rows) do
            if other.key == from.key then first = i end
            if other.key == row.key then last = i end
        end
        if not (first and last) then
            self:pickRow(row, true)
            return self:startRange(row)
        end
        local ships = {}
        for _, ship in ipairs(from.ships) do ships[#ships + 1] = ship end
        for i = math.min(first, last), math.max(first, last) do
            local other = rows[i]
            for _, ship in ipairs(other.kind == "wing" and other.ships or other.kind == "ship" and { other.entity } or {}) do
                ships[#ships + 1] = ship
            end
        end
        if #ships == 0 then return self:pickRow(row) end
        PlayerFleet:select(ships)
        local at = row.kind == "wing" and row.ships[1] or row.entity
        if at then selectOnMap(self, at) end
        self.listPicked = nil
        -- The next one starts at the same row.
        self.rangeFrom = { key = from.key, ships = from.ships, selection = PlayerFleet.selection }
    end

    ---Has the next range (`pickRange`) begin at a row.
    ---@param row OutlinerRow
    function MapView:startRange(row)
        local ships = (row.kind == "ship" or row.kind == "wing") and PlayerFleet:selected() or {}
        self.rangeFrom = { key = row.key, ships = ships, selection = PlayerFleet.selection }
    end

    ---Flies the view to what a row stands for.
    ---@param row OutlinerRow
    function MapView:flyToRow(row)
        if row.far then
            self:flyTo({ system = row.far.system })
        elseif self.selected then
            self:flyTo(self.selected)
        end
        if row.kind == "wing" then self:setPick(row) end
    end

    ---A click on a row: with Ctrl it is picked beside the others or taken out, with Shift all from the last one to it.
    ---@param row OutlinerRow
    ---@param add boolean Whether Ctrl was held
    ---@param range boolean Whether Shift was held
    function MapView:clickRow(row, add, range)
        if row.kind == "group" then return CommandList:toggleFold(row.key) end
        if self.typing then self:endTyping() end
        if self.adding and row.kind == "ship" then return self:addToWing({ row.entity }) end
        if range then
            self.lastRow = nil
            return self:pickRange(row)
        end
        local again = not add and self.lastRow == row.key and self.time - (self.lastRowAt or -1) < DOUBLE_CLICK_SECONDS
        self:pickRow(row, add)
        self:startRange(row)
        if again then self:flyToRow(row) end
        self.lastRow, self.lastRowAt = row.key, self.time
    end

    ---The next row that needs the player, or without one the next idle ship: picked, and the view flies there.
    function MapView:nextTrouble()
        local list = MapOutliner.model(self.overlay).attention
        if #list == 0 then return PlayerFleet:tell("Nothing needs you, and no ship is idle") end
        local at = 0
        for i, row in ipairs(list) do if row.key == self.lastTrouble then at = i end end
        -- Those that need the player come round before the idle.
        local needing = 0
        for _, row in ipairs(list) do if row.sign.needs then needing = needing + 1 end end
        local row = list[at % (needing > 0 and needing or #list) + 1]
        self.lastTrouble = row.key
        self:pickRow(row)
        self:flyToRow(row)
    end

    -- Typing ---------------------------------------------------------------------------------

    ---Starts typing into the list: a wing's name ("wing", `n`), or what to find ("find").
    ---@param typing { kind: string, text: string, n: integer|nil, fresh: boolean|nil } `fresh`: the first key replaces the text
    function MapView:beginTyping(typing)
        self:endSearch(false)
        self.typing = typing
    end

    ---Ends the typing; a wing's name is taken unless `drop`.
    ---@param drop boolean|nil
    function MapView:endTyping(drop)
        local typing = self.typing
        self.typing = nil
        if typing and typing.kind == "wing" and not drop then PlayerWings:rename(typing.n, typing.text) end
    end

    ---Reads the keys typed into the list.
    function MapView:typeIntoList()
        local typing = self.typing
        local most = typing.kind == "wing" and PlayerWings.NAME_LENGTH or FIND_LENGTH
        local shift = Input:isKeyboardShiftDown() and 2 or 1
        for button, chars in pairs(TYPED) do
            if Input:isPressed(button) then
                if typing.fresh then typing.text, typing.fresh = "", nil end
                if #typing.text < most then typing.text = typing.text .. chars[shift] end
            end
        end
        if Input:isPressed(Button.KeyboardBackspace) then
            typing.text = typing.fresh and "" or typing.text:sub(1, -2)
            typing.fresh = nil
        end
        if Input:isPressed(Button.KeyboardEnter) then
            if typing.kind == "find" then
                for _, row in ipairs(MapOutliner.model(self.overlay).rows) do
                    if row.kind ~= "group" and row.name:lower():find(typing.text:lower(), 1, true) then
                        self:pickRow(row)
                        self:flyToRow(row)
                        break
                    end
                end
            end
            self:endTyping()
        end
    end

    ---Lets go of all the list has under way: the map leaves Command, or closes.
    function MapView:letGoList()
        self:endTyping()
        self.drag, self.press, self.adding, self.listPicked, self.battle = nil, nil, nil, nil, nil
        CommandList.changed = true
    end

    ---Closes the window on a battle. Returns whether one was open.
    ---@return boolean
    function MapView:closeBattle()
        local open = self.isOpen and self.battle ~= nil
        self.battle = nil
        return open
    end

    ---Lets go of the keyboard or the drag the map has (Escape): the drag stops without a change, a name typed is
    ---dropped, adding ships to a wing ends, or the search ends.
    function MapView:letGoKeys()
        if self.drag then
            self.drag, self.press = nil, nil
            CommandList.changed = true
        elseif self.typing then
            self:endTyping(true)
        elseif self.adding then
            self.adding = nil
        else
            self:endSearch(true)
        end
    end

    -- Wings ----------------------------------------------------------------------------------

    ---Makes a wing of these ships and lets the player name it.
    ---@param ships Entity[]
    ---@param keep boolean|nil The ships stay in their other wings
    function MapView:createWing(ships, keep)
        local n = PlayerWings:create(ships, keep)
        if not n then return PlayerFleet:tell("All ten wings are in use") end
        CommandList.folded["ships"] = nil
        self:pickRow({ kind = "wing", key = CommandList.wingKey(n), wing = n, ships = PlayerFleet:group(n) })
        self:nameWing(n)
    end

    ---@param n integer
    function MapView:nameWing(n)
        self:beginTyping({ kind = "wing", n = n, text = PlayerWings:nameOf(n), fresh = true })
    end

    ---Puts ships in wing `n`, or with nil in none. The ships picked with a wing follow what is in it.
    ---@param ships Entity[]
    ---@param n integer|nil
    ---@param keep boolean|nil The ships stay in their other wings
    function MapView:moveToWing(ships, n, keep)
        PlayerWings:move(ships, n, keep)
        local picked = self:listPick()
        if picked and picked.wing then PlayerFleet:select(PlayerFleet:group(picked.wing), picked.wing) end
    end

    ---Puts ships in the wing the player adds to.
    ---@param ships Entity[]
    function MapView:addToWing(ships)
        local n = self.adding
        PlayerWings:move(ships, n)
        self:pickRow({ kind = "wing", key = CommandList.wingKey(n), wing = n, ships = PlayerFleet:group(n) })
    end

    ---The next clicks on ships put them in wing `n`, until Escape.
    ---@param n integer
    function MapView:beginAdding(n)
        self.adding = n
    end

    -- Orders for a target --------------------------------------------------------------------

    ---What ships can be told to do with a thing on the map: menu rows; none for a thing no order is about.
    ---@param ships Entity[]
    ---@param entry table
    ---@return { [1]: string, [2]: fun() }[]
    function MapView:sendRows(ships, entry)
        local items = {}
        if #ships == 0 or entry.remembered then return items end
        local AgentCommands = require("Modules.Economy.Managers.AgentCommands")
        local suffix = string.format(" (%s)", shipsText(#ships))
        ---How the ships would do against a target, in words.
        local function chance(target)
            local odds = FleetOdds:against(ships, target)
            return odds and (odds.known and FleetOdds.WORDS[odds.standing] or "strength unknown") or nil
        end
        local function offer(kind, target, label, hint)
            local note = PlayerFleet:passNote(kind, target)
            for _, ship in ipairs(ships) do
                local why = AgentCommands:canTake(ship, kind, target)
                if why == nil or why == "at truce" and note then
                    items[#items + 1] = { label .. suffix .. (note and ", " .. note or ""), function()
                        PlayerFleet:command(ships, kind, target)
                        PlayerAssets:rebuild()
                    end, hint = hint }
                    return true
                end
            end
            return false
        end
        if entry.kind == "battle" then
            local title, send = MapBattles.sendAction(entry)
            local report = MapBattles.reportOf(entry)
            local odds = send and FleetOdds:joining(MapBattles.shipsToSend(), report)
            if send then items[1] = { title, send, hint = odds and FleetOdds.WORDS[odds.standing] } end
        elseif entry.kind == "gate" then
            if entry.gateToward then offer("jump", entry.gateToward, "Jump to " .. FarAssets:systemName(entry.gateToward)) end
        elseif entry.kind == "player" then
            offer("follow", entry.entity, "Follow you")
            offer("guard", entry.entity, "Guard you")
        elseif entry.kind == "ship" or entry.kind == "station" then
            local odds = entry.stance == "hostile" and chance(entry.entity) or nil
            local hostile = offer("attack", entry.entity, "Attack it", odds)
            if hostile then
                offer("assault", entry.entity, "Assault it and its defenders", odds)
            else
                offer("guard", entry.entity, "Guard it")
            end
            if not hostile and entry.kind == "station" and entry.entity:get(require("Modules.Docking.Components").DockingPorts) then
                offer("dock", entry.entity, "Dock there")
            end
        end
        return items
    end

    ---What a right click on a thing of the map has the picked ships do, each what it can: attack a hostile ship or
    ---station; guard any other station or a ship of the player's, or unarmed dock there or follow it; follow the
    ---player's ship; jump at a gate. None for anything else, or where an attack would break a truce: there the menu
    ---opens.
    ---@param entry table|nil
    ---@return { kind: string, target: Entity|integer, ships: Entity[] }[] orders
    ---@return integer picked How many ships are picked
    function MapView:quickOrders(entry)
        local ships = entry and not entry.remembered and self:sendable(entry) or {}
        local orders = {}
        if #ships == 0 or not entry then return orders, 0 end
        local AgentCommands = require("Modules.Economy.Managers.AgentCommands")
        local left = ships
        ---Gives the order to those of the ships still without one that can take it.
        local function offer(kind, target)
            local able, rest = {}, {}
            for _, ship in ipairs(left) do
                local list = AgentCommands:canTake(ship, kind, target) and rest or able
                list[#list + 1] = ship
            end
            if #able > 0 then orders[#orders + 1] = { kind = kind, target = target, ships = able } end
            left = rest
        end
        if entry.kind == "gate" then
            if entry.gateToward then offer("jump", entry.gateToward) end
        elseif entry.kind == "player" then
            offer("follow", entry.entity)
        elseif entry.kind == "ship" or entry.kind == "station" then
            if entry.stance == "hostile" then
                offer("attack", entry.entity)
            elseif entry.kind == "station" then
                offer("guard", entry.entity)
                if entry.entity:get(require("Modules.Docking.Components").DockingPorts) then offer("dock", entry.entity) end
            elseif entry.own then
                offer("guard", entry.entity)
                offer("follow", entry.entity)
            end
        end
        return orders, #ships
    end

    ---Gives the picked ships what a right click on a thing has them do.
    ---@param entry table|nil
    ---@return boolean ordered
    function MapView:orderShipsTo(entry)
        local orders = self:quickOrders(entry)
        for _, order in ipairs(orders) do PlayerFleet:command(order.ships, order.kind, order.target) end
        if #orders > 0 then PlayerAssets:rebuild() end
        return #orders > 0
    end

    ---What a right click on a thing does, for the cursor: "ATTACK: 3 OF 4 SHIPS"; nil when it opens the menu.
    ---@param entry table|nil
    ---@return string|nil
    function MapView:quickText(entry)
        local orders, picked = self:quickOrders(entry)
        if #orders == 0 then return nil end
        local parts = {}
        for i, order in ipairs(orders) do
            local n = #order.ships
            parts[i] = string.format("%s: %s", QUICK_NAMES[order.kind],
                #orders == 1 and n < picked and string.format("%d OF %d SHIPS", n, picked) or shipsText(n):upper())
        end
        return table.concat(parts, "    ")
    end

    ---The point of the active plane under the cursor that the picked ships can be sent to: none without picked
    ---ships, outside the player's system, or far past its edge.
    ---@param x number
    ---@param y number
    ---@return Position|nil at, Entity[] ships
    function MapView:moveSpot(x, y)
        if self.away or not self:planeShown() then return nil, {} end
        local ships = PlayerFleet:selected()
        if #ships == 0 then return nil, ships end
        local mx, _, mz, at = self:cursorOnPlane(x, y)
        if not mx then return nil, ships end
        local cx, _, cz = self:systemCenter()
        local reach = MOVE_REACH * (self.sysRadius or 1)
        if (mx - cx) ^ 2 + (mz - cz) ^ 2 > reach * reach then return nil, ships end
        return at, ships
    end

    ---Sends the picked ships to the point of the active plane under the cursor, to hold there.
    ---@param x number
    ---@param y number
    ---@return boolean ordered
    function MapView:moveShipsTo(x, y)
        local at, ships = self:moveSpot(x, y)
        if not at or #PlayerFleet:command(ships, "move", at).ordered == 0 then return false end
        PlayerAssets:rebuild()
        return true
    end

    ---The menu row that sends the picked ships to a point; nil when none is picked.
    ---@param at Position
    ---@return { [1]: string, [2]: fun() }|nil
    function MapView:moveRow(at)
        local ships = PlayerFleet:selected()
        if #ships == 0 then return nil end
        return { string.format("Move here (%s)", shipsText(#ships)), function()
            PlayerFleet:command(ships, "move", at)
            PlayerAssets:rebuild()
        end }
    end

    ---The picked ships a menu on `entry` can send to it: none when it is one of them.
    ---@param entry table|nil
    ---@return Entity[]
    function MapView:sendable(entry)
        if self.modeSet ~= "command" or self.away or not entry then return {} end
        if entry.own and entry.kind == "ship" and PlayerFleet:isPicked(entry.entity) then return {} end
        return PlayerFleet:selected()
    end

    -- Dragging -------------------------------------------------------------------------------

    ---What dropping the drag on a row of the list would do, or nil when nothing.
    ---@param drag { ships: Entity[], name: string, wing: integer|nil }
    ---@param row OutlinerRow
    ---@return { text: string, apply: fun() }|nil
    function MapView:dropOn(drag, row)
        local keep = Input:isKeyboardShiftDown()
        local dragged, grouped = {}, false
        for _, ship in ipairs(drag.ships) do
            dragged[ship.id] = true
            grouped = grouped or #PlayerFleet:groupsOf(ship) > 0
        end
        if row.kind == "group" and row.key == "pinned" then
            return { text = "Pin to the top", apply = function()
                if drag.wing then return CommandList:pin(CommandList.wingKey(drag.wing), true) end
                for _, ship in ipairs(drag.ships) do CommandList:pin(CommandList.assetKey(ship), true) end
            end }
        end
        if row.kind == "nowing" and not drag.wing or row.kind == "group" and row.key == "ships" and grouped and not drag.wing then
            return { text = "Leaves its wing, stays yours", apply = function() self:moveToWing(drag.ships, nil) end }
        end
        local n = row.wing or row.kind == "ship" and not dragged[row.entity.id] and row.parent
        if n and drag.wing then
            if n == drag.wing then return nil end
            return { text = "Joins " .. PlayerWings:nameOf(n), apply = function()
                PlayerWings:join(drag.wing, n)
                PlayerFleet:select(PlayerFleet:group(n), n)
            end }
        elseif n then
            local count = #PlayerFleet:group(n)
            local new = 0
            for _, ship in ipairs(drag.ships) do
                local isIn = false
                for _, g in ipairs(PlayerFleet:groupsOf(ship)) do isIn = isIn or g == n end
                if not isIn then new = new + 1 end
            end
            if new == 0 then return nil end
            return { text = string.format("%s: then %s%s", PlayerWings:nameOf(n), shipsText(count + new),
                keep and ", stays in its old wing too" or ""),
                apply = function() self:moveToWing(drag.ships, n, keep) end }
        end
        if row.kind == "ship" and not dragged[row.entity.id] then
            if drag.wing then
                return { text = row.name .. " joins " .. PlayerWings:nameOf(drag.wing),
                    apply = function() self:moveToWing({ row.entity }, drag.wing, keep) end }
            end
            return { text = "New wing with " .. row.name, apply = function()
                local ships = { row.entity }
                for _, ship in ipairs(drag.ships) do ships[#ships + 1] = ship end
                self:createWing(ships, keep)
            end }
        end
        local entry = row.kind ~= "ship" and row.entity and self:entryOf(row.entity)
        return entry and self:dropOnEntry(drag, entry) or nil
    end

    ---What dropping the drag on a thing of the map would do: its orders open.
    ---@param drag { ships: Entity[] }
    ---@param entry table
    ---@return { text: string, apply: fun() }|nil
    function MapView:dropOnEntry(drag, entry)
        for _, ship in ipairs(drag.ships) do
            if MapView.same(ship, entry.entity) then return nil end
        end
        local rows = self:sendRows(drag.ships, entry)
        if #rows == 0 then return nil end
        local label = entry.label or "it"
        return { text = "Orders for " .. label .. (rows[1].hint and ": " .. rows[1].hint or ""), apply = function()
            PlayerFleet:select(drag.ships, drag.wing)
            local mp = Input:mouse():position()
            self:openItems(label, function() return self:sendRows(drag.ships, entry) end, mp.x, mp.y)
        end }
    end

    ---What dropping the drag where the pointer is on the map would do.
    ---@param drag { ships: Entity[] }
    ---@return { text: string, apply: fun() }|nil
    function MapView:dropOnMap(drag)
        local entry = self.hovered and self.hovered.entry
        if not entry then return nil end
        return self:dropOnEntry(drag, entry)
    end

    ---What dropping the drag at a point of the screen would do: on a row, or past the panels on the map; nothing
    ---outside the window.
    ---@param drag { ships: Entity[], name: string, wing: integer|nil }
    ---@param x number
    ---@param y number
    ---@return { text: string, apply: fun() }|nil
    function MapView:dropAt(drag, x, y)
        if x < 0 or y < 0 or x > self.camera.w or y > self.camera.h then return nil end
        local button = self:overControls(x, y)
        if not button then return self:dropOnMap(drag) end
        return button.row and self:dropOn(drag, button.row) or nil
    end

    ---Holds the mouse button down on a row of the list, or on a ship's mark on the map: moved, it drags; let go
    ---before that, it is the click `click`.
    ---@param x number
    ---@param y number
    ---@param ships Entity[]|nil
    ---@param name string
    ---@param wing integer|nil
    ---@param click fun()|nil
    function MapView:pressOn(x, y, ships, name, wing, click)
        self.press = { x = x, y = y, ships = ships, name = name, wing = wing, click = click }
    end

    ---Holds the mouse button down on a row.
    ---@param row OutlinerRow
    ---@param add boolean Whether Ctrl is held
    ---@param range boolean Whether Shift is held
    function MapView:pressRow(row, add, range, x, y)
        local ships, name, wing = row.ships, row.name, row.wing
        if row.kind == "ship" and PlayerFleet:isPicked(row.entity) then
            ships = PlayerFleet:selected()
            if #ships > 1 then name = shipsText(#ships) end
        end
        self:pressOn(x, y, ships, name, wing, function() self:clickRow(row, add, range) end)
    end

    ---Follows a button held down on a ship or a wing: the drag begins, moves on, or drops.
    ---@param x number
    ---@param y number
    function MapView:updateDrag(x, y)
        local press = self.press
        if not press then return end
        if self.drag then
            -- Ships lost or sold meanwhile are no longer dragged; with the last of them the drag ends.
            local left = {}
            for _, ship in ipairs(self.drag.ships) do if PlayerFleet:commands(ship) then left[#left + 1] = ship end end
            if #left == 0 and #self.drag.ships > 0 then return self:letGoKeys() end
            self.drag.ships = left
        end
        if MapActions.Select:isDown() then
            local moved = math.abs(x - press.x) + math.abs(y - press.y)
            if not self.drag and press.ships and moved > DRAG_MIN_PX * MapStyle.scale then
                self.drag = { ships = press.ships, name = press.name, wing = press.wing }
            end
            return
        end
        self.press = nil
        local drag = self.drag
        if not drag then
            if press.click then press.click() end
            return
        end
        self.drag = nil
        CommandList.changed = true
        local drop = self:dropAt(drag, x, y)
        if drop then drop.apply() end
    end

    -- Menus ----------------------------------------------------------------------------------

    ---Opens a menu of its own rows.
    ---@param title string
    ---@param items fun(): table[] Rows as `menuItems` gives them
    ---@param x number
    ---@param y number
    function MapView:openItems(title, items, x, y)
        self.menu = { x = x, y = y, title = title, items = items }
    end

    ---A row that opens another menu in this one's place.
    ---@param label string
    ---@param title string
    ---@param items fun(): table[]
    local function more(self, label, title, items)
        local menu = self.menu
        local x, y = menu and menu.x or 0, menu and menu.y or 0
        return { label, function() self:openItems(title, items, x, y) end, hint = "\u{203a}" }
    end

    ---The rows a fleet ship's menu has beside its orders: the wings, all ships of its kind, the pin.
    ---@param items table[] Added to
    ---@param ships Entity[] The ships the menu is for
    function MapView:wingRows(items, ships)
        local count = #ships > 1 and string.format(" (%s)", shipsText(#ships)) or ""
        items[#items + 1] = { "Create wing" .. count, function() self:createWing(ships) end }
        local wings = PlayerWings:list()
        local grouped = false
        for _, ship in ipairs(ships) do grouped = grouped or #PlayerFleet:groupsOf(ship) > 0 end
        if #wings > 0 then
            items[#items + 1] = more(self, "Move to wing" .. count, "Move to wing", function()
                local rows = {}
                for _, wing in ipairs(wings) do
                    rows[#rows + 1] = { string.format("%d  %s", wing.n, wing.name),
                        function() self:moveToWing(ships, wing.n) end, hint = shipsText(#wing.ships) }
                end
                return rows
            end)
        end
        if grouped then
            items[#items + 1] = { "Take out of its wing" .. count, function() self:moveToWing(ships, nil) end }
        end
        if #ships ~= 1 then return end
        local asset = PlayerAssets:rowOf(ships[1])
        if not asset then return end
        local kin = {}
        for _, other in ipairs(PlayerAssets:list()) do
            if other.kind == "ship" and other.class == asset.class then kin[#kin + 1] = other.entity end
        end
        if #kin > 1 then
            items[#items + 1] = { string.format("Pick every %s", asset.class), function() PlayerFleet:select(kin) end,
                hint = shipsText(#kin) }
        end
    end

    ---The row that pins a thing to the top of the list or lets it go.
    ---@param items table[] Added to
    ---@param key string
    function MapView:pinRow(items, key)
        local on = CommandList:isPinned(key)
        items[#items + 1] = { on and "Unpin" or "Pin to the top", function() CommandList:pin(key, not on) end }
    end

    ---What the menu of wing `n` offers.
    ---@param n integer
    ---@return table[]
    function MapView:wingItems(n)
        local ships = PlayerFleet:group(n)
        local name = PlayerWings:nameOf(n)
        local items = {}
        if #ships > 0 then
            items[#items + 1] = more(self, "Orders", name, function()
                local rows = {}
                self:orderRows(rows, PlayerFleet:group(n))
                return rows
            end)
            items[#items + 1] = { "Fly the view there", function() self:flyTo(self.selected) end, MapActions.Focus }
        end
        items[#items + 1] = { "Rename", function() self:nameWing(n) end }
        items[#items + 1] = { "Add ships", function() self:beginAdding(n) end }
        items[#items + 1] = more(self, "Change number", name, function()
            local rows = {}
            for _, to in ipairs(PlayerWings.ORDER) do
                if to ~= n then
                    rows[#rows + 1] = { tostring(to), function()
                        PlayerWings:renumber(n, to)
                        PlayerFleet:select(PlayerFleet:group(to), to)
                        self:setPick({ kind = "wing", key = CommandList.wingKey(to), wing = to })
                    end, hint = PlayerWings:exists(to) and "swaps with " .. PlayerWings:nameOf(to) or nil }
                end
            end
            return rows
        end)
        local others = {}
        for _, wing in ipairs(PlayerWings:list()) do if wing.n ~= n then others[#others + 1] = wing end end
        if #others > 0 then
            items[#items + 1] = more(self, "Join with wing", name .. " joins", function()
                local rows = {}
                for _, wing in ipairs(others) do
                    rows[#rows + 1] = { string.format("%d  %s", wing.n, wing.name), function()
                        PlayerWings:join(n, wing.n)
                        PlayerFleet:select(PlayerFleet:group(wing.n), wing.n)
                        self:setPick({ kind = "wing", key = CommandList.wingKey(wing.n), wing = wing.n })
                    end, hint = shipsText(#wing.ships) }
                end
                return rows
            end)
        end
        self:pinRow(items, CommandList.wingKey(n))
        items[#items + 1] = { "End wing", function() self:endWing(n) end, hint = "ships stay yours" }
        return items
    end

    ---@param n integer
    function MapView:endWing(n)
        PlayerWings:finish(n)
        self.listPicked, self.adding = nil, nil
        PlayerFleet:select(PlayerFleet:selected())
    end

    ---The menu a right click on the list opens: a row's, or over none the one that makes an empty wing.
    ---@param row OutlinerRow|nil
    ---@param x number
    ---@param y number
    function MapView:openListMenu(row, x, y)
        self:endTyping()
        self.menu = nil
        if not row or row.kind == "group" or row.kind == "nowing" or row.kind == "journey" then
            return self:openItems("Command", function()
                return { { "Create wing", function() self:createWing({}) end, hint = "empty" } }
            end, x, y)
        end
        if row.kind == "ship" and PlayerFleet:isPicked(row.entity) then
            selectOnMap(self, row.entity)
        elseif row.kind ~= "wing" or (self:listPick() or {}).key ~= row.key then
            self:pickRow(row)
        end
        if row.kind == "wing" then
            self:openItems(row.name, function() return self:wingItems(row.wing) end, x, y)
        elseif row.kind == "mission" then
            local MissionSystem = require("Modules.Missions.Systems.MissionSystem")
            self:openItems(row.name, function()
                return { { "Track", function() MissionSystem:track(row.mission) end } }
            end, x, y)
        elseif row.far then
            self:openItems(row.name, function()
                local items = { { "Fly the view there", function() self:flyToRow(row) end } }
                if row.far.ships > 0 and row.far.ordered == 0 then
                    items[2] = { "Call the ships back", function()
                        FarAssets:recall(row.far.system)
                        CommandList.changed = true
                    end, hint = shipsText(row.far.ships) }
                end
                return items
            end, x, y)
        elseif self.selected and row.entity then
            self.menu = { x = x, y = y, target = self.selected }
        end
    end
end
