local EmblemFacts = require("Shared.Generation.Emblems.EmblemFacts")
local SIZES = require("Shared.Generation.Emblems.EmblemSizes")

-- Design: doc/script/emblems.md

---The factions' emblems on the screen: `draw` shows a history faction's, sending it to be made on a worker
---(`EmblemWorker`) when it is first asked for. Nothing waits for it: until it has come `draw` draws nothing and says
---so, for the caller to show the faction's colour alone. Nothing is saved: the same history gives the same emblems.
---@class Emblems
local Emblems = {}

local WORKER_NAME   = "EmblemWorker"
local WORKER_SCRIPT = "script/Shared/Generation/Emblems/EmblemWorker.lua"

-- The pictures share pages of this many texels a side. An emblem's cell holds its largest at the left and the others in
-- squares of half and a quarter its size, so that a page's first smaller levels (`genMipmap`) never mix two pictures.
local PAGE = 1024
local CELL_W, CELL_H = SIZES[1] * 1.5, SIZES[1]
local COLUMNS, ROWS = math.floor(PAGE / CELL_W), math.floor(PAGE / CELL_H)
local PLACES = { { 0, 0 }, { SIZES[1], 0 }, { SIZES[1], SIZES[1] / 2 } }
-- Past so many pages all are given up, and those on the screen made again.
local MAX_PAGES = 8
-- A picture may be shown this much larger than it is before the next larger one is taken.
local STRETCH = 1.15
-- Seconds between two uploads of a page while more pictures are coming.
local UPLOAD_S = 0.2

local workerId, folder, tag
local nextFile = 0
---Tasks sent and not yet taken, by task id: { cell, path }, or { } for facts.
---@type table<integer, table>
local pending = {}
local waiting = 0

---The history shown, the number of its factions sent, and its emblems.
---@type { model: CivModel|nil, sent: integer, cells: table<integer, table>, pages: table[], count: integer,
---  coming: boolean }
local shown = { model = nil, sent = 0, cells = {}, pages = {}, count = 0, coming = false }

local function send(task, job)
    if not workerId then
        -- One worker: it keeps the recipes, each drawn after those before it.
        workerId = TaskQueue:startWorker(WORKER_NAME, WORKER_SCRIPT, 1)
        assert(workerId, "Emblems: the emblem worker did not start")
    end
    local taskId = TaskQueue:sendTask(workerId, task)
    assert(taskId, "Emblems: the emblem task was not sent")
    pending[taskId] = job
    waiting = waiting + 1
end

---Where pictures cross, made once.
local function scratch()
    if not folder then
        folder = (Config.paths and Config.paths.files or './') .. 'emblems/'
        Directory.Create(folder)
        -- Tells this process's files from another's in the shared folder.
        tag = string.format("%x-%x", os.time(), RNG.FromTime():getInt(0, 0xFFFFFF))
    end
    nextFile = nextFile + 1
    return folder .. string.format("emblem-%s-%d.bin", tag, nextFile)
end

---What stands in the sky of a system of the galaxy.
---@param graph GalaxyGraph|nil
---@return fun(system: integer): string
local function skyOf(graph)
    return function(id)
        local s = graph and graph.systems[id]
        if not s then return "G" end
        local ruleset = s.ruleset or ""
        local stars = ruleset:find("Trinary") and 3 or ruleset:find("Binary") and 2 or 1
        local star = require("Shared.Galaxy.GalaxyGenerator").primaryStar(graph, s)
        local nebula = require("Shared.Galaxy.GalaxyNebulae").at(graph, s.x, s.y, s.z) ~= nil
        return EmblemFacts.star(stars, star and star.type or "G", s.resources, nebula)
    end
end

---Gives up every picture; those asked for again are made again. Pictures still coming are thrown away.
local function clear()
    shown.cells, shown.pages, shown.count, shown.coming = {}, {}, 0, false
end

---Sends the factions the worker doesn't know yet: all of a history not shown before, later those founded since.
local function keepUp(model, graph)
    local fresh = shown.model ~= model
    if fresh then
        clear()
        shown.model, shown.sent = model, 0
    end
    if shown.sent >= model.nextFactionId - 1 then return end
    local color = require("UI.HistoryTimelapse").factionColor
    local facts = EmblemFacts.since(model, shown.sent + 1, skyOf(graph), color)
    shown.sent = model.nextFactionId - 1
    if fresh or #facts > 0 then send({ facts = facts, fresh = fresh }, {}) end
end

---Copies a cell's pictures from the file they came in to its place on its page.
---@return boolean
local function place(cell, path)
    local file = io.open(path, "rb")
    local data = file and file:read("*a")
    if file then file:close() end
    local total = 0
    for _, size in ipairs(SIZES) do total = total + size * size * 4 end
    if not data or #data ~= total then return false end
    local from, page = ffi.cast("const uint8_t*", data), cell.page
    for i, size in ipairs(SIZES) do
        for y = 0, size - 1 do
            ffi.copy(page.data + ((cell.y + PLACES[i][2] + y) * PAGE + cell.x + PLACES[i][1]) * 4, from, size * 4)
            from = from + size * 4
        end
    end
    return true
end

---Takes the pictures that have come, and shows them on their pages. Nothing to do once all have.
local function collect()
    if waiting == 0 and not shown.coming then return end
    while waiting > 0 do
        local taskId, value, err = TaskQueue:nextTaskResult(workerId)
        if not taskId then break end
        local job = pending[taskId]
        pending[taskId] = nil
        if job then
            waiting = waiting - 1
            local cell = job.cell
            if err then
                Log.Warn("Emblems: an emblem was not made: %s", tostring(err))
            elseif value and value.lost then
                -- The worker started over: tell it the history again.
                shown.model = nil
            elseif cell and shown.cells[cell.key] == cell and place(cell, job.path) then
                cell.page.coming[#cell.page.coming + 1] = cell
                shown.coming = true
            end
            if job.path then os.remove(job.path) end
        end
    end
    local now = TimeStamp.Now()
    shown.coming = false
    for _, page in ipairs(shown.pages) do
        if #page.coming > 0 and (waiting == 0 or not page.at or page.at:getDifference(now) > UPLOAD_S) then
            page.texture:setDataBytes(Bytes.FromData(page.data, PAGE * PAGE * 4), PixelFormat.RGBA, DataFormat.U8)
            page.texture:genMipmap()
            page.at = now
            for _, cell in ipairs(page.coming) do cell.ready = true end
            page.coming = {}
        end
        shown.coming = shown.coming or #page.coming > 0
    end
end

---A new place on a page.
local function newCell(key)
    local perPage = COLUMNS * ROWS
    if shown.count >= perPage * MAX_PAGES then clear() end
    local index = shown.count % perPage
    if index == 0 then
        shown.pages[#shown.pages + 1] = {
            data = ffi.new("uint8_t[?]", PAGE * PAGE * 4), coming = {},
            texture = Tex2D.Create(PAGE, PAGE, TexFormat.RGBA8, { mips = true }),
        }
    end
    shown.count = shown.count + 1
    local cell = { key = key, page = shown.pages[#shown.pages], x = index % COLUMNS * CELL_W,
        y = math.floor(index / COLUMNS) * CELL_H }
    shown.cells[key] = cell
    return cell
end

---Draws a faction's emblem as a square of `size` pixels, its top left at (x, y).
---@param model CivModel the history the faction is of
---@param graph GalaxyGraph|nil its galaxy
---@param id integer the faction
---@param x number
---@param y number
---@param size number
---@param alpha number|nil
---@param plain boolean|nil without the band of the realm it is sworn to
---@return boolean drawn false while it is being made, and for one that isn't a faction of the history
function Emblems.draw(model, graph, id, x, y, size, alpha, plain)
    local faction = model and model.factions[id]
    if not faction or type(model.nextFactionId) ~= "number" then return false end
    keepUp(model, graph)
    collect()
    if shown.model ~= model then return false end
    local lord = not plain and faction.liege and model.factions[faction.liege]
    lord = lord and lord.alive and lord.id or nil
    local key = id * 65536 + (lord or 0)
    local cell = shown.cells[key]
    if not cell then
        cell = newCell(key)
        local path = scratch()
        send({ draw = id, lord = lord, path = path }, { cell = cell, path = path })
    end
    if not cell.ready then return false end
    local form = 1
    while SIZES[form + 1] and size <= SIZES[form + 1] * STRETCH do form = form + 1 end
    local u, v, side = (cell.x + PLACES[form][1]) / PAGE, (cell.y + PLACES[form][2]) / PAGE, SIZES[form] / PAGE
    Imm.Image(cell.page.texture, Samplers.LinearMipClamp, x, y, size, size, u, v, u + side, v + side,
        Color(1, 1, 1, alpha or 1))
    return true
end

---Emblems sent and not yet come.
---@return integer
function Emblems.pending() return waiting end

return Emblems
