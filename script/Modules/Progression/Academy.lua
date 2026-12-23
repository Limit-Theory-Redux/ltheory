local PlayerWallet = require("Modules.Economy.Managers.PlayerWallet")
local Fittings = require("Shared.Registries.Fittings")
local Hulls = require("Shared.Registries.Hulls")
local Items = require("Shared.Registries.Items")
local Copy = require("Shared.Copy")

--- the Academy: a new pilot's roadmap through every trade
--- (Config.game.academy). Chapters of tasks; each task counts an event the
--- game reports with `note`, and pays out when the pilot claims it. Chapter 1
--- opens the rest, which can be done in any order. With every chapter
--- claimed the pilot picks a new hull.
---@class (exact) AcademyTask
---@field id string
---@field text string
---@field event string
---@field goal integer
---@field credits integer|nil
---@field items { name: string, count: integer }[]|nil
---@field hint string|nil

---@class (exact) AcademyChapter
---@field id string
---@field title string
---@field blurb string
---@field reward { credits: integer|nil, items: { name: string, count: integer }[]|nil, blueprintRuns: integer|nil }
---@field tasks AcademyTask[]

---@alias AcademySave { progress: table<string, integer>, claimed: table<string, boolean>, graduated: string|nil, bought: { [1]: integer, [2]: integer }[], trackerHidden: boolean }

---@class (exact) Academy
---@field progress table<string, integer> task id -> count
---@field claimed table<string, boolean> task or chapter id -> claimed
---@field graduated string|nil the hull picked at the end
---@field bought table<integer, integer> item id -> system it was last bought in
---@field trackerHidden boolean
---@field chapters fun(): AcademyChapter[]
---@field rewardText fun(credits: integer|nil, items: { name: string, count: integer }[]|nil, blueprintRuns: integer|nil): string
---@field graduationHulls fun(): { hull: string, role: string, note: string, items: { name: string, count: integer }[] }[]
local Academy = {
    progress = {},
    claimed = {},
    graduated = nil,
    bought = {},
    trackerHidden = false,
}

local function cfg() return Config.game.academy end

--- A new game: nothing done.
function Academy:reset()
    self.progress, self.claimed, self.graduated, self.bought = {}, {}, nil, {}
    self.trackerHidden = false
end

---@return AcademyChapter[]
function Academy.chapters() return cfg().chapters end

---@param id string
---@return AcademyChapter|nil, AcademyTask|nil
local function find(id)
    for _, ch in ipairs(cfg().chapters) do
        if ch.id == id then return ch, nil end
        for _, t in ipairs(ch.tasks) do
            if t.id == id then return ch, t end
        end
    end
    return nil, nil
end

--- Whether a chapter can be worked on: the first always, the rest once the
--- first is claimed.
---@param chapter AcademyChapter
---@return boolean
function Academy:isOpen(chapter)
    local first = cfg().chapters[1]
    return chapter == first or self.claimed[first.id] == true
end

---@param task AcademyTask
---@return integer count, boolean done, boolean claimed
function Academy:taskState(task)
    local n = math.min(task.goal, self.progress[task.id] or 0)
    return n, n >= task.goal, self.claimed[task.id] == true
end

--- Every task of the chapter claimed.
---@param chapter AcademyChapter
---@return boolean
function Academy:chapterDone(chapter)
    for _, t in ipairs(chapter.tasks) do
        if not self.claimed[t.id] then return false end
    end
    return true
end

--- Every chapter's reward claimed: the hull is there to pick.
---@return boolean
function Academy:canGraduate()
    if self.graduated then return false end
    for _, ch in ipairs(cfg().chapters) do
        if not self.claimed[ch.id] then return false end
    end
    return true
end

--- How many rewards wait to be claimed (the hull counting as one).
---@return integer
function Academy:claimable()
    local n = 0
    for _, ch in ipairs(cfg().chapters) do
        if self:isOpen(ch) then
            for _, t in ipairs(ch.tasks) do
                local _, done, claimed = self:taskState(t)
                if done and not claimed then n = n + 1 end
            end
            if self:chapterDone(ch) and not self.claimed[ch.id] then n = n + 1 end
        end
    end
    if self:canGraduate() then n = n + 1 end
    return n
end

--- The tasks still to do in open chapters, in order, up to `max`.
---@param max integer
---@return { chapter: AcademyChapter, task: AcademyTask }[]
function Academy:nextTasks(max)
    ---@type { chapter: AcademyChapter, task: AcademyTask }[]
    local out = {}
    for _, ch in ipairs(cfg().chapters) do
        if self:isOpen(ch) then
            for _, t in ipairs(ch.tasks) do
                local _, done = self:taskState(t)
                if not done and #out < max then out[#out + 1] = { chapter = ch, task = t } end
            end
        end
    end
    return out
end

--- Whether the whole plan is over (the hull picked).
---@return boolean
function Academy:finished() return self.graduated ~= nil end

--- The game reports something the pilot did: every open task counting that
--- event moves on by `amount`. A task that is now done is announced, since
--- its reward waits on the player.
---@param event string
---@param amount number|nil default 1
function Academy:note(event, amount)
    if self.graduated then return end
    amount = math.floor(amount or 1)
    if amount <= 0 then return end
    for _, ch in ipairs(cfg().chapters) do
        if self:isOpen(ch) then
            for _, t in ipairs(ch.tasks) do
                if t.event == event then
                    local before = self.progress[t.id] or 0
                    if before < t.goal then
                        self.progress[t.id] = math.min(t.goal, before + amount)
                        if self.progress[t.id] >= t.goal then
                            local game = Meridian
                            if game and game.notify then
                                game:alert("ACADEMY", string.format("Academy: %s", t.text), { 0.45, 0.92, 0.85 })
                            end
                        end
                    end
                end
            end
        end
    end
end

--- Goods bought: remember the system, for the trade task.
---@param itemId integer
---@param systemId integer|nil
function Academy:noteBought(itemId, systemId)
    if systemId then self.bought[itemId] = systemId end
end

--- Goods sold: a trade when they were last bought in another system; ore
--- counts for the first sale.
---@param itemId integer
---@param systemId integer|nil
function Academy:sold(itemId, systemId)
    local def = Items:getDefinition(itemId)
    if def and (def.group == "Ore" or def.group == "Raw Materials") then self:note("sellOre") end
    local from = self.bought[itemId]
    if from and systemId and from ~= systemId then
        self.bought[itemId] = nil
        self:note("trade")
    end
end

--- What the game shows by polling rather than by event: a blueprint at
--- Skilled. Cheap enough to call every second.
function Academy:poll()
    if self.graduated or (self.progress.skilled or 0) >= 1 then return end
    local PlayerBlueprints = require("Modules.Economy.Managers.PlayerBlueprints")
    PlayerBlueprints:ensureInit()
    for id in pairs(PlayerBlueprints.owned) do
        if PlayerBlueprints:mastery(id).tier ~= "Core" then self:note("skilled") break end
    end
end

------------------------------------------------------------------------------
-- Rewards

--- The item definition for a reward entry's name (a fitting's item, or an
--- item by name).
---@param name string
---@return ItemDefinition|nil
local function rewardItem(name)
    local fit = Fittings:getByName(name)
    if fit and fit.itemId then return Items:getDefinition(fit.itemId) end
    return Items:getByName(name)
end

--- A reward's line for the UI: "800 cr · Tractor Beam Mk I".
---@param credits integer|nil
---@param items { name: string, count: integer }[]|nil
---@param blueprintRuns integer|nil
---@return string
function Academy.rewardText(credits, items, blueprintRuns)
    ---@type string[]
    local parts = {}
    if credits and credits > 0 then parts[#parts + 1] = PlayerWallet.format(credits) end
    for _, it in ipairs(items or {}) do
        parts[#parts + 1] = it.count > 1 and string.format("%d %s", it.count, it.name) or it.name
    end
    if blueprintRuns and blueprintRuns > 0 then
        parts[#parts + 1] = Copy.plural(blueprintRuns, "run") .. " of a recipe"
    end
    return table.concat(parts, " · ")
end

--- Pay out credits and items. Items need a station: they go to its storage.
---@param game Meridian
---@param label string
---@param credits integer|nil
---@param items { name: string, count: integer }[]|nil
---@return boolean ok, string|nil why
local function payOut(game, label, credits, items)
    ---@type StockComponent|nil
    local hangar
    if items and #items > 0 then
        local dock = game and game.docked
        if not dock or not dock.key then return false, "Dock at a station to collect the items" end
        hangar = require("Modules.Economy.Managers.PlayerFactories"):hangar(dock.key)
        local mass = 0
        for _, it in ipairs(items) do
            local def = rewardItem(it.name)
            if not def then return false, "Unknown reward: " .. it.name end
            if not hangar:isBerthed(def.id) then mass = mass + (def.mass or 1) * it.count end
        end
        if hangar:getFreeMass() < mass then return false, "Not enough room in this station's storage" end
    end
    if hangar then
        for _, it in ipairs(items or {}) do
            local def = rewardItem(it.name)
            if def then hangar:add(def.id, it.count) end
        end
    end
    if credits and credits > 0 then PlayerWallet:add(credits, "Academy: " .. label) end
    return true, nil
end

--- Claim a finished task's reward.
---@param game Meridian
---@param taskId string
---@return boolean ok, string|nil why
function Academy:claimTask(game, taskId)
    local ch, t = find(taskId)
    if not ch or not t then return false, "No such task" end
    local _, done, claimed = self:taskState(t)
    if claimed then return false, "Already claimed" end
    if not done or not self:isOpen(ch) then return false, "Not done yet" end
    local ok, why = payOut(game, t.text, t.credits, t.items)
    if not ok then return false, why end
    self.claimed[t.id] = true
    return true, nil
end

--- Claim a chapter's reward, once all its tasks are claimed.
---@param game Meridian
---@param chapterId string
---@return boolean ok, string|nil why
function Academy:claimChapter(game, chapterId)
    local ch = find(chapterId)
    if not ch or ch.id ~= chapterId then return false, "No such chapter" end
    if self.claimed[ch.id] then return false, "Already claimed" end
    if not self:chapterDone(ch) then return false, "Claim every task first" end
    local ok, why = payOut(game, ch.title, ch.reward.credits, ch.reward.items)
    if not ok then return false, why end
    local runs = ch.reward.blueprintRuns or 0
    if runs > 0 then
        local PlayerBlueprints = require("Modules.Economy.Managers.PlayerBlueprints")
        local recipe = PlayerBlueprints:randomDrop()
        if recipe then
            PlayerBlueprints:grantCopy(recipe.id, runs)
            if game and game.logMessage then
                game:logMessage(string.format("%s of %s added to your recipes.", Copy.plural(runs, "run"), recipe.displayName),
                    { 0.45, 0.92, 0.85 })
            end
        end
    end
    self.claimed[ch.id] = true
    return true, nil
end

--- The hulls on offer at the end.
---@return { hull: string, role: string, note: string, items: { name: string, count: integer }[] }[]
function Academy.graduationHulls() return cfg().graduation.hulls end

--- Take the hull picked at the end: it and its kit go into this station's
--- storage, to be fitted out from the Hangar tab.
---@param game Meridian
---@param hullName string
---@return boolean ok, string|nil why
function Academy:graduate(game, hullName)
    if not self:canGraduate() then return false, "Not yet" end
    ---@type { hull: string, role: string, note: string, items: { name: string, count: integer }[] }|nil
    local pick
    for _, h in ipairs(cfg().graduation.hulls) do
        if h.hull == hullName then pick = h end
    end
    local hull = pick and Hulls:getByName(pick.hull)
    if not pick or not hull or not hull.itemId then return false, "No such hull" end
    local def = Items:getDefinition(hull.itemId)
    local items = { { name = def and def.name or pick.hull, count = 1 } }
    for _, it in ipairs(pick.items or {}) do items[#items + 1] = it end
    local ok, why = payOut(game, "graduation", nil, items)
    if not ok then return false, why end
    self.graduated = pick.hull
    return true, nil
end

------------------------------------------------------------------------------
-- Saving

---@return AcademySave
function Academy:snapshot()
    ---@type integer[][]
    local bought = {}
    for itemId, sys in pairs(self.bought) do bought[#bought + 1] = { itemId, sys } end
    return { progress = self.progress, claimed = self.claimed, graduated = self.graduated, bought = bought,
        trackerHidden = self.trackerHidden }
end

---@param state AcademySave|nil
function Academy:restore(state)
    self:reset()
    if not state then return end
    for k, v in pairs(state.progress or {}) do self.progress[tostring(k)] = math.floor(tonumber(v) or 0) end
    for k, v in pairs(state.claimed or {}) do self.claimed[tostring(k)] = v == true end
    self.graduated = type(state.graduated) == "string" and state.graduated or nil
    for _, pair in ipairs(state.bought or {}) do
        local itemId, sys = tonumber(pair[1]), tonumber(pair[2])
        if itemId and sys then self.bought[math.floor(itemId)] = math.floor(sys) end
    end
    self.trackerHidden = state.trackerHidden == true
end

return Academy
