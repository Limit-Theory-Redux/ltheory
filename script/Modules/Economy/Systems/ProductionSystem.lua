local Productions = require("Shared.Registries.Productions")
local ProductionDefinition = require("Shared.Types.ProductionDefinition")
local Economy = require("Modules.Economy.Components")
local StationTradeSystem = require("Modules.Economy.Systems.StationTradeSystem")
local Loaded = require("Shared.Helpers.Loaded")

--- Stations making things: the port of Legacy's Elements/Economy/Factory.lua.
---
--- A station runs the recipes of its `Production` component against its own
--- `Stock`. A line takes its inputs out of the store the moment it starts
--- (so two lines cannot spend the same iron), counts down its duration, and
--- puts the outputs in when it is done. Nothing is produced out of nothing:
--- a refinery that runs out of ore stops until a miner brings some, which is
--- what makes the prices in `StationTradeSystem` mean anything.
---
--- A line also needs hands: `Config.game.production.workersPerLine` of the
--- station's `Workforce`, which is its standing crew plus the workers docked
--- there (`Modules/NPC/Jobs/Work.lua`). The station's own lines claim crew
--- first and the lines the player has rented take what is left
--- (`PlayerFactories`), so a system whose worker shuttles have been shot down
--- has idle factories.
---
--- Legacy's durations are in real seconds, from 4 s for a waste recycler to
--- 4 hours for a station fabricator. `Config.game.production.timeScale`
--- compresses them so a factory does something visible within a session.
---@class (exact) ProductionSystem
---@field archetypeProfile fun(archetype: string|nil): { linesMin?: integer, linesMax?: integer, flexBays?: integer, crew?: integer, rentableLines?: integer, budgetMult?: number, factories?: integer, hullworks?: integer, refineries?: integer }
---@field standingCrew fun(archetype: string|nil): integer
local ProductionSystem = {}

--- The item group whose outputs never block a line (res/data/items.toml).
local WASTE_GROUP = "Waste"

-- Hash-safe table clear: LuaJIT's C `table.clear` clears both array and hash
-- parts in place without reallocating capacity, whereas `TableEx.lua`'s global
-- `table.clear` only clears sequential indices `1..#t`.
---@type fun(t: table<ProductionLine, boolean>)
local clearFinished
---@type fun(t: table<integer, boolean>)
local clearDownstream
do
    local okClear, mod = pcall(require, "table.clear")
    if okClear and type(mod) == "function" then
        clearFinished = mod
        clearDownstream = mod
    else
        ---@param t table<ProductionLine, boolean>
        clearFinished = function(t)
            for k in pairs(t) do t[k] = nil end
        end
        ---@param t table<integer, boolean>
        clearDownstream = function(t)
            for k in pairs(t) do t[k] = nil end
        end
    end
end

--- What a recipe's inputs are worth, at equilibrium prices: how much has to
--- reach the station for one run.
---@param recipe ProductionDefinition
---@return number
local function inputValue(recipe)
    local value = 0
    for _, entry in ipairs(recipe.inputs) do
        local price = entry.item.startEquilibriumPrice or Config.game.trade.defaultPrice
        value = value + price * entry.count
    end
    return value
end

--- Whether a recipe takes something nobody can keep a station supplied with:
--- a moon mineral (Config.game.moons.minerals: only a Bakunawa's lance brings
--- those in), a planet's, or one of Config.game.production.noStationLines.
---@param recipe ProductionDefinition
---@param supplied integer|nil one its system does bring in (`station.lunarMineral`, `station.remnantSupply`)
---@return boolean
local function needsScarceInput(recipe, supplied)
    ---@param item ItemDefinition
    ---@param names string[]
    ---@return boolean
    local function among(item, names)
        for _, name in ipairs(names) do
            if item.displayName == name then return true end
        end
        return false
    end
    for _, entry in ipairs(recipe.inputs) do
        local item = entry.item
        if item.id ~= supplied and (among(item, Config.game.moons.minerals)
            or among(item, Config.game.planets.minerals)
            or among(item, Config.game.production.noStationLines)) then
            return true
        end
    end
    return false
end

--- The recipes of a class a station can keep running. Shipyards get a higher
--- input-value budget so heavy component and hullworks lines actually run.
---@param class string
---@param budgetMult number|nil
---@return ProductionDefinition[]
local function affordableRecipes(class, budgetMult)
    local limit = (Config.game.production.maxLineInputValue or 18000) * (budgetMult or 1.0)
    ---@type ProductionDefinition[]
    local list = {}
    for _, recipe in ipairs(Productions:ofClass(class)) do
        if inputValue(recipe) <= limit and not needsScarceInput(recipe) then list[#list + 1] = recipe end
    end
    return list
end

--- Per-archetype industrial profile (lines, hullworks, flex bays, crew, budget).
---@param archetype string|nil
---@return { linesMin?: integer, linesMax?: integer, flexBays?: integer, crew?: integer, rentableLines?: integer, budgetMult?: number, factories?: integer, hullworks?: integer, refineries?: integer }
function ProductionSystem.archetypeProfile(archetype)
    local cfg = Config.game.production
    local map = cfg and cfg.archetypes
    if archetype and map and map[archetype] then
        return map[archetype]
    end
    return (map and map.outpost) or {
        linesMin = cfg.linesMin or 2,
        linesMax = cfg.linesMax or 3,
        flexBays = 0,
        crew = cfg.stationCrew or 3,
        rentableLines = Config.game.factory and Config.game.factory.rentableLines or 3,
        budgetMult = 1.0,
    }
end

--- Standing crew for a station of a given visual/industrial archetype.
---@param archetype string|nil
---@return integer
function ProductionSystem.standingCrew(archetype)
    local profile = ProductionSystem.archetypeProfile(archetype)
    return profile.crew or Config.game.production.stationCrew or 3
end

--- Pick a random recipe from `list` not already in `seen`. Falls back to a
--- linear scan if random probes collide so larger stations reliably fill all
--- of their industrial bays.
---@param list ProductionDefinition[]
---@param seen table<integer, boolean>
---@param rng RNG
---@return ProductionDefinition|nil
local function pickUnique(list, seen, rng)
    local n = #list
    if n == 0 then return nil end
    for _ = 1, 8 do
        local cand = list[rng:getInt(1, n)]
        if cand and not seen[cand.id] then return cand end
    end
    local start = rng:getInt(1, n)
    for offset = 0, n - 1 do
        local cand = list[((start + offset - 1) % n) + 1]
        if cand and not seen[cand.id] then return cand end
    end
    return nil
end

--- The recipes a station runs, scaled by its visual/industrial archetype:
---   * `tradeHub`: powerplant + 5..6 balanced refinery/factory lines + Flex Assembly Bay (+ optional hullworks)
---   * `shipyard`: powerplant + 3..4 factory lines + 2 hullworks + Flex Assembly Bay
---   * `refinery`: powerplant + 4..5 refinery lines (favoring local ores) + 1 factory line
---   * `hideout`:  powerplant + 2 factory + 1 refinery + 1 hullworks + Flex Assembly Bay
---   * `outpost` / default: powerplant + 2..3 balanced lines
---@param station StationEntity
---@param rng RNG
---@param allowHullworks boolean|nil
---@param oreIds integer[]|nil the ores of this system: a refinery that eats one of them is preferred
---@param archetype string|nil optional station archetype ("tradeHub"|"refinery"|"shipyard"|"outpost"|"hideout")
---@return ProductionComponent
function ProductionSystem:assign(station, rng, allowHullworks, oreIds, archetype)
    local cfg = Config.game.production
    archetype = archetype or station.stationArchetype
    local profile = ProductionSystem.archetypeProfile(archetype)
    local budgetMult = profile.budgetMult or ((archetype == "shipyard") and 2.5 or 1.0)
    local Class = ProductionDefinition.Class

    ---@class (exact) ProductionRecipeOpts
    ---@field flex? boolean

    ---@type { recipe: ProductionDefinition, opts: ProductionRecipeOpts|nil }[]
    local recipes = {}
    ---@type table<integer, boolean>
    local seen = {}
    ---@param recipe ProductionDefinition|nil
    ---@param opts ProductionRecipeOpts|nil
    ---@return boolean
    local function addUnique(recipe, opts)
        if recipe and not seen[recipe.id] then
            seen[recipe.id] = true
            recipes[#recipes + 1] = { recipe = recipe, opts = opts }
            return true
        end
        return false
    end

    ---@type table<string, ProductionDefinition[]>
    local classCache = {}
    ---@param class string
    ---@return ProductionDefinition[]
    local function listOf(class)
        if not classCache[class] then
            classCache[class] = affordableRecipes(class, budgetMult)
        end
        return classCache[class]
    end
    ---@param class string
    ---@return ProductionDefinition|nil
    local function pick(class)
        return pickUnique(listOf(class), seen, rng)
    end

    -- A refinery that runs on what the local belts hold, so the miners'
    -- ore has somewhere to go and the station is not living on imports
    ---@type ProductionDefinition[]
    local localRefineries = {}
    if oreIds and #oreIds > 0 then
        ---@type table<integer, boolean>
        local isLocal = {}
        for _, id in ipairs(oreIds) do isLocal[id] = true end
        for _, recipe in ipairs(listOf(Class.Refinery)) do
            for _, entry in ipairs(recipe.inputs) do
                if isLocal[entry.item.id] then
                    localRefineries[#localRefineries + 1] = recipe
                    break
                end
            end
        end
    end
    local function pickRefinery()
        if #localRefineries > 0 and rng:getUniform() < cfg.localRefineryChance then
            local localPick = pickUnique(localRefineries, seen, rng)
            if localPick then return localPick end
        end
        return pick(Class.Refinery)
    end

    -- Mostly a solar array: it needs nothing but the sun, so a station can
    -- always make energy.
    local power = rng:getUniform() < cfg.solarChance
        and Productions:getByName("Solar Energy Array")
        or pick(Class.Powerplant)
    addUnique(power)

    local minLines = profile.linesMin or cfg.linesMin or 2
    local maxLines = profile.linesMax or cfg.linesMax or 3
    local count = rng:getInt(minLines, math.max(minLines, maxLines))

    if archetype == "refinery" then
        -- Heavy industrial refinery: local ore smelters & gas/bio vats + supporting factory
        for _ = 1, count do
            addUnique(pickRefinery())
        end
        for _ = 1, (profile.factories or 1) do
            addUnique(pick(Class.Factory))
        end
    elseif archetype == "shipyard" then
        -- Orbital shipyard: component/weapon factories + multiple hullworks
        for _ = 1, count do
            addUnique(pick(Class.Factory))
        end
        for _ = 1, (profile.hullworks or 2) do
            addUnique(pick(Class.Hullworks) or pick(Class.Factory))
        end
    elseif archetype == "hideout" then
        -- Pirate dread-fortress: arms/parts factories + scrap/ore smelter + outlaw hullworks
        for _ = 1, count do
            addUnique(pick(Class.Factory))
        end
        for _ = 1, (profile.refineries or 1) do
            addUnique(pickRefinery())
        end
        for _ = 1, (profile.hullworks or 1) do
            addUnique(pick(Class.Hullworks) or pick(Class.Factory))
        end
    else
        local refChance = (archetype == "tradeHub") and 0.45 or cfg.refineryChance
        for _ = 1, count do
            local recipe = rng:getUniform() < refChance
                and (pickRefinery() or pick(Class.Factory))
                or (pick(Class.Factory) or pickRefinery())
            addUnique(recipe)
        end
        if allowHullworks and rng:getUniform() < cfg.hullworksChance then
            addUnique(pick(Class.Hullworks))
        end
    end

    -- The trade hub of a capital with a moon mining operation
    -- (LunarOps.at) runs every line that takes its mineral, and nothing else
    -- as hard to come by; the hub of a system with rifts worth raking
    -- (RemnantOps) refines the remnant the same way
    ---@param supplied integer|nil
    local function addSupplied(supplied)
        if not supplied then return end
        for _, recipe in ipairs(Productions:getAll()) do
            for _, entry in ipairs(recipe.inputs) do
                if entry.item.id == supplied and not needsScarceInput(recipe, supplied) then
                    addUnique(recipe)
                    break
                end
            end
        end
    end
    addSupplied(station.lunarMineral)
    addSupplied(station.remnantSupply)
    -- Every trade hub makes the gates' fuel (Gatefire)
    if station.isTradeHub then addUnique(Productions:getByName("Gatefire")) end

    -- Dynamic Flex Assembly Bay(s) for major structures: re-tool automatically
    -- toward profitable or Attrition-demanded recipes when idle.
    for _ = 1, (profile.flexBays or 0) do
        local seedRecipe = pick(Class.Factory) or pickRefinery()
        if seedRecipe then
            addUnique(seedRecipe, { flex = true })
        end
    end

    local cmp = station:get(Economy.Production)
    if not cmp then
        local created = Economy.Production()
        station:add(created)
        cmp = created
    end
    for _, entry in ipairs(recipes) do
        cmp:addRecipe(entry.recipe.id, entry.opts)
    end
    StationTradeSystem:invalidate(station)
    return cmp
end

--- Whether there is any room left for what a recipe makes. A station is a
--- warehouse, not a bottomless pit: once every output of a line is piled up
--- past `Config.game.production.stockCeiling` times what the station likes
--- to keep, the line stops until the goods move. Without this a line with no
--- inputs (a solar array) runs for ever and buries the system in its output.
---@param station StationEntity
---@param stock StockComponent
---@param recipe ProductionDefinition
---@return boolean
local function hasRoomForOutputs(station, stock, recipe)
    local ceiling = Config.game.production.stockCeiling
    for _, entry in ipairs(recipe.outputs) do
        -- Waste is vented when there is nowhere to put it (see storeOutputs),
        -- so a full waste bin never stops a line
        if entry.item.group ~= WASTE_GROUP then
            local target = StationTradeSystem:targetStock(station, entry.item.id)
            if stock:count(entry.item.id) >= target * ceiling then return false end
        end
    end
    return true
end

--- Put a finished run's outputs in the store. Waste past the ceiling is
--- vented rather than kept: a station is not a rubbish tip, and without this
--- the waste of every recipe would eventually block the whole floor.
---@param station StationEntity
---@param stock StockComponent
---@param recipe ProductionDefinition
local function storeOutputs(station, stock, recipe)
    local ceiling = Config.game.production.stockCeiling
    for _, entry in ipairs(recipe.outputs) do
        local full = entry.item.group == WASTE_GROUP
            and stock:count(entry.item.id) >= StationTradeSystem:targetStock(station, entry.item.id) * ceiling
        if not full then
            stock:add(entry.item.id, entry.count)
        end
    end
end

--- Whether the store holds everything a recipe needs.
---@param stock StockComponent
---@param recipe ProductionDefinition
---@return boolean
local function hasInputs(stock, recipe)
    for _, entry in ipairs(recipe.inputs) do
        if stock:count(entry.item.id) < entry.count then return false end
    end
    return true
end

--- Take a recipe's inputs out of the store, or nothing at all.
---@param stock StockComponent
---@param recipe ProductionDefinition
---@return boolean taken
local function takeInputs(stock, recipe)
    if not hasInputs(stock, recipe) then return false end
    for _, entry in ipairs(recipe.inputs) do
        stock:remove(entry.item.id, entry.count)
    end
    return true
end

--- Speed multiplier from live MarketEvents (refinery fire / boom).
---@param recipe ProductionDefinition
---@return number
local function eventSpeedMult(recipe)
    local MarketEvents = Loaded.get("Modules.Economy.Managers.MarketEvents")
    if not MarketEvents or not MarketEvents.liveSpeedMult then return 1.0 end
    return MarketEvents:liveSpeedMult(recipe)
end

--- Evaluate a recipe at a station's live local prices, Attrition rebuild
--- demand, internal supply-chain urgency, and shelf fill ratio.
---@param station StationEntity
---@param stock StockComponent
---@param recipe ProductionDefinition
---@param downstreamNeeds table<integer, boolean>|nil
---@return boolean shouldRun
---@return number score
---@return number margin
---@return number attritionWanted
---@return number profitRatio
---@return number minFillRatio
local function evaluateRecipe(station, stock, recipe, downstreamNeeds)
    local cfg = Config.game.production
    local Attrition = Loaded.get("Modules.Economy.Managers.Attrition")

    local inCost = 0
    for _, entry in ipairs(recipe.inputs) do
        inCost = inCost + StationTradeSystem:basePrice(station, entry.item.id) * entry.count
    end

    local outVal = 0
    local minFill = 1.5
    local nonWasteCount = 0
    local attritionWanted = 0
    local downstreamUrgent = false
    for _, entry in ipairs(recipe.outputs) do
        if entry.item.group ~= WASTE_GROUP then
            nonWasteCount = nonWasteCount + 1
            local id = entry.item.id
            outVal = outVal + StationTradeSystem:basePrice(station, id) * entry.count
            local target = math.max(1, StationTradeSystem:targetStock(station, id))
            local fill = stock:count(id) / target
            if fill < minFill then minFill = fill end
            if Attrition and Attrition.wanted then
                local w = Attrition:wanted(station, id)
                if w and w > 0 then attritionWanted = attritionWanted + w end
            end
            if downstreamNeeds and downstreamNeeds[id] then
                downstreamUrgent = true
            end
        end
    end
    if nonWasteCount == 0 then minFill = 1.0 end

    local margin = outVal - inCost
    local profitRatio = (inCost > 0) and (outVal / inCost) or math.huge
    local minRatio = cfg.minProfitRatio or 0.95
    local urgentRatio = cfg.urgentStockRatio or 0.70

    local profitable = (inCost <= 0) or (profitRatio >= minRatio)
    local urgent = (attritionWanted > 0) or downstreamUrgent or (minFill < urgentRatio)
    local shouldRun = profitable or urgent

    local dur = math.max(10, recipe.duration or 10)
    local profitRate = math.max(-50, margin / dur)
    local score = profitRate + (1.5 - math.min(1.5, minFill)) * 25
    if downstreamUrgent then score = score + 40 end
    if attritionWanted > 0 then score = score + 150 + math.min(50, attritionWanted * 10) end
    if eventSpeedMult(recipe) > 1.0 then score = score + 20 end

    return shouldRun, score, margin, attritionWanted, profitRatio, minFill
end

---@type string[]
local FLEX_CLASSES_SHIPYARD = { ProductionDefinition.Class.Factory, ProductionDefinition.Class.Hullworks }
---@type string[]
local FLEX_CLASSES_HIDEOUT = {
    ProductionDefinition.Class.Factory,
    ProductionDefinition.Class.Hullworks,
    ProductionDefinition.Class.Refinery,
}
---@type string[]
local FLEX_CLASSES_DEFAULT = { ProductionDefinition.Class.Factory, ProductionDefinition.Class.Refinery }

--- Candidate recipe classes a Flex Assembly Bay may re-tool into.
---@param archetype string|nil
---@return string[]
local function flexClassesFor(archetype)
    if archetype == "shipyard" then
        return FLEX_CLASSES_SHIPYARD
    elseif archetype == "hideout" then
        return FLEX_CLASSES_HIDEOUT
    end
    return FLEX_CLASSES_DEFAULT
end

--- Re-tool an idle Flex Assembly Bay toward the highest-priority profitable
--- or Attrition-demanded recipe the station can build (or needs for rebuilds).
---@param station StationEntity
---@param productionCmp ProductionComponent
---@param stock StockComponent
---@param line ProductionLine
---@param downstreamNeeds table<integer, boolean>
---@param realDt number
local function maybeRetoolFlex(station, productionCmp, stock, line, downstreamNeeds, realDt)
    if not line.flex or line.running then return end
    line.retoolTimer = (line.retoolTimer or 0) - realDt
    if line.retoolTimer > 0 then return end

    local cfg = Config.game.production
    local cooldown = cfg.flexRetoolCooldown or 300.0
    local archetype = station.stationArchetype
    local profile = ProductionSystem.archetypeProfile(archetype)
    local budgetMult = profile.budgetMult or 1.0

    local curRecipe = Productions:getDefinition(line.id)
    ---@type boolean
    local curShouldRun = false
    ---@type number
    local curScore = 0
    ---@type number
    local curAttrition = 0
    if curRecipe then
        local sr, sc, _, aw = evaluateRecipe(station, stock, curRecipe, downstreamNeeds)
        curShouldRun, curScore, curAttrition = sr, sc, aw
    end
    local curRunnable = curRecipe ~= nil
        and hasRoomForOutputs(station, stock, curRecipe)
        and hasInputs(stock, curRecipe)
        and curShouldRun

    ---@type table<integer, boolean>
    local used = {}
    for _, other in ipairs(productionCmp:getLines()) do
        if other ~= line then used[other.id] = true end
    end

    local bestRecipe, bestScore, bestAttrition = nil, -math.huge, 0
    for _, class in ipairs(flexClassesFor(archetype)) do
        for _, cand in ipairs(affordableRecipes(class, budgetMult)) do
            if not used[cand.id] and hasRoomForOutputs(station, stock, cand) then
                local ready = hasInputs(stock, cand)
                local shouldRun, score, _, attritionWanted = evaluateRecipe(station, stock, cand, downstreamNeeds)
                if shouldRun and (ready or attritionWanted > 0) then
                    local s = score + (ready and 80 or 0)
                    if s > bestScore then
                        bestRecipe = cand
                        bestScore = s
                        bestAttrition = attritionWanted
                    end
                end
            end
        end
    end

    if bestRecipe and bestRecipe.id ~= line.id then
        local switch = not curRunnable
        if not switch and curRecipe then
            local curTotal = curScore + 80
            if (bestAttrition > 0 and curAttrition == 0)
                or (bestScore > math.max(10, curTotal) * 1.50) then
                switch = true
            end
        end
        if switch and productionCmp:retoolLine(line, bestRecipe.id) then
            line.retoolTimer = cooldown
            StationTradeSystem:invalidate(station)
            return
        end
    end

    -- Backoff before scanning recipes again so idle bays don't scan every frame
    line.retoolTimer = math.min(30.0, cooldown * 0.15)
end

---@class (exact) ProductionCandidate
---@field line ProductionLine
---@field recipe ProductionDefinition
---@field score number

---@param a ProductionCandidate
---@param b ProductionCandidate
---@return boolean
local function compareCandidates(a, b)
    if a.score ~= b.score then return a.score > b.score end
    return a.recipe.id < b.recipe.id
end

-- Module-level scratch buffers reused across stations and ticks in updateStation.
---@type table<ProductionLine, boolean>
local scratchFinished = {}
---@type table<integer, boolean>
local scratchDownstream = {}
---@type ProductionCandidate[]
local scratchCandidates = {}
---@type ProductionCandidate[]
local candidatePool = {}
local prevCandidateCount = 0

--- One station's lines move on:
---   1. Running lines claim crew first so in-flight runs finish cleanly.
---   2. Idle Flex Assembly Bays check whether a higher-profit or Attrition-
---      demanded recipe is worth re-tooling into.
---   3. Idle runnable lines are scored by live profit + shortage + Attrition
---      + internal supply-chain urgency, gated against negative-margin runs
---      when stock is healthy, and claim Workforce + shared inputs in priority
---      order without wasting crew on full/unprofitable lines.
---@param station StationEntity
---@param scaledDt number seconds, already scaled by timeScale
---@param realDt number unscaled real seconds
local function updateStation(station, scaledDt, realDt)
    local productionCmp = station:get(Economy.Production)
    local stock = station:get(Economy.Stock)
    if not productionCmp or not stock then return end
    local workforce = station:get(Economy.Workforce)
    local needed = Config.game.production.workersPerLine
    local lines = productionCmp:getLines()

    clearFinished(scratchFinished)
    clearDownstream(scratchDownstream)

    -- Phase 1: Advance already-running lines (they keep first claim on crew)
    for _, line in ipairs(lines) do
        if line.running then
            local recipe = Productions:getDefinition(line.id)
            line.crewed = not workforce or workforce:claim(needed)
            line.unprofitable = false
            if recipe and line.crewed then
                line.progress = line.progress + scaledDt * eventSpeedMult(recipe)
                if line.progress >= recipe.duration then
                    storeOutputs(station, stock, recipe)
                    line.running = false
                    line.progress = 0
                    scratchFinished[line] = true
                end
            end
        end
    end

    -- Phase 2: Collect internal supply-chain input needs & update Flex Bays
    for _, line in ipairs(lines) do
        if not line.running then
            local recipe = Productions:getDefinition(line.id)
            if recipe and hasRoomForOutputs(station, stock, recipe) then
                for _, entry in ipairs(recipe.inputs) do
                    if stock:count(entry.item.id) < entry.count then
                        scratchDownstream[entry.item.id] = true
                    end
                end
            end
        end
    end
    for _, line in ipairs(lines) do
        if line.flex and not line.running and not scratchFinished[line] then
            maybeRetoolFlex(station, productionCmp, stock, line, scratchDownstream, realDt)
        end
    end

    -- Phase 3: Score & prioritize idle lines for remaining Workforce & inputs
    local candidateCount = 0
    for _, line in ipairs(lines) do
        if not line.running and not scratchFinished[line] then
            local recipe = Productions:getDefinition(line.id)
            line.unprofitable = false
            line.crewed = true
            if recipe and hasRoomForOutputs(station, stock, recipe) and hasInputs(stock, recipe) then
                local shouldRun, score, margin = evaluateRecipe(station, stock, recipe, scratchDownstream)
                line.lastMargin = margin
                if shouldRun then
                    candidateCount = candidateCount + 1
                    local entry = candidatePool[candidateCount]
                    if not entry then
                        entry = { line = line, recipe = recipe, score = score }
                        candidatePool[candidateCount] = entry
                    else
                        entry.line = line
                        entry.recipe = recipe
                        entry.score = score
                    end
                    scratchCandidates[candidateCount] = entry
                else
                    line.unprofitable = true
                end
            end
        end
    end

    for i = candidateCount + 1, prevCandidateCount do
        scratchCandidates[i] = nil
    end
    prevCandidateCount = candidateCount

    if candidateCount > 1 then
        table.sort(scratchCandidates, compareCandidates)
    end

    for i = 1, candidateCount do
        local cand = scratchCandidates[i]
        local line, recipe = cand.line, cand.recipe
        if hasInputs(stock, recipe) then
            line.crewed = not workforce or workforce:claim(needed)
            if line.crewed and takeInputs(stock, recipe) then
                line.running = true
                line.progress = 0
            end
        end
    end

    clearFinished(scratchFinished)
    clearDownstream(scratchDownstream)
end

--- Move every station's production on.
---@param stations Entity[]
---@param dt number real seconds
function ProductionSystem:update(stations, dt)
    local scaled = dt * Config.game.production.timeScale
    if scaled <= 0 then return end
    for _, station in ipairs(stations) do
        if station:isValid() then
            -- A fresh tick: nobody is claimed yet, the station's own lines
            -- claim here, and PlayerFactories claims what is left after
            local workforce = station:get(Economy.Workforce)
            if workforce then workforce:beginTick() end
            updateStation(station, scaled, dt)
        end
    end
end

--- What a station is doing, for the docked screen: one row per line,
--- `{ recipe, running, progress (0..1), crewed, full, unprofitable, flex, margin }`.
---@param station StationEntity
---@return { recipe: ProductionDefinition, running: boolean, progress: number, crewed: boolean, full: boolean, unprofitable: boolean, flex: boolean, margin: number|nil }[]
function ProductionSystem:status(station)
    local productionCmp = station:get(Economy.Production)
    if not productionCmp then return {} end
    ---@type { recipe: ProductionDefinition, running: boolean, progress: number, crewed: boolean, full: boolean, unprofitable: boolean, flex: boolean, margin: number|nil }[]
    local rows = {}
    for _, line in ipairs(productionCmp:getLines()) do
        local recipe = Productions:getDefinition(line.id)
        if recipe then
            local stock = station:get(Economy.Stock)
            rows[#rows + 1] = {
                recipe = recipe,
                running = line.running,
                progress = recipe.duration > 0 and math.min(1, line.progress / recipe.duration) or 0,
                -- Why an idle line is idle, for the docked screen
                crewed = line.crewed ~= false,
                full = not line.running and stock ~= nil
                    and not hasRoomForOutputs(station, stock, recipe),
                unprofitable = not line.running and line.unprofitable == true,
                flex = line.flex == true,
                margin = line.lastMargin,
            }
        end
    end
    return rows
end

return ProductionSystem
