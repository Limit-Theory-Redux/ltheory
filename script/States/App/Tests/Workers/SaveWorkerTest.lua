local SaveCodec = require("Shared.Save.SaveCodec")
local SaveFile = require("Shared.Save.SaveFile")
local SaveGame = require("Shared.Save.SaveGame")

---@class (exact) SaveWorkerTestState : Application
---@field done boolean
local SaveWorkerTest = require('States.Application')

---@param iter integer
---@param zeroText string
---@return SaveDataTable
local function makeMinimalState(iter, zeroText)
    local state = {
        schema = SaveGame.SCHEMA,
        game = {
            scenario = "standard",
            seed = { n = 42 },
            system = 1,
            time = iter * 10,
            pilotName = zeroText,
            hostilityAccepted = {},
            revealedHideouts = {},
        },
        player = { position = { x = iter, y = 0, z = 0 }, forward = { x = 0, y = 0, z = 1 } },
        wallet = { balance = 1000 + iter * 250 },
        cargo = { units = { [1] = iter }, capacity = 100 },
        fleet = { ships = {}, nextId = 1, activeId = nil },
        reputation = { federation = 0.5 },
        polities = {},
        factories = {},
        orders = {},
        intel = {},
        galaxyEconomy = {},
        stations = {},
        structures = {},
        forces = {},
        bounties = {},
        factionRanks = {},
        contracts = {},
        marketEvents = {},
        gateRaids = { dark = {} },
        navigators = { paidUntil = 0 },
        tornRifts = { seq = 0, list = {} },
        wanted = {},
        priceHistory = {},
        blueprints = {},
        salvageSites = {},
        resourceZones = {},
        unstableAnomalies = {},
        professions = {},
        asteroids = {},
        salvageBattles = { seq = 0, list = {} },
    }
    return state
end

---@param value SaveDataValue|nil
---@return MarketEventsSnapshot|nil
local function toMarketEventsSnapshot(value)
    if type(value) ~= "table" then
        return nil
    end
    ---@type table<integer, number>|nil
    local lastSystemAt = nil
    local rawLastSystemAt = value.lastSystemAt
    if type(rawLastSystemAt) == "table" then
        lastSystemAt = {}
        for k, v in pairs(rawLastSystemAt) do
            if type(k) == "number" and type(v) == "number" then
                lastSystemAt[math.floor(k)] = v
            end
        end
    end
    ---@type table<string, number>|nil
    local lastKindAt = nil
    local rawLastKindAt = value.lastKindAt
    if type(rawLastKindAt) == "table" then
        lastKindAt = {}
        for k, v in pairs(rawLastKindAt) do
            if type(k) == "string" and type(v) == "number" then
                lastKindAt[k] = v
            end
        end
    end
    local nextId = value.nextId
    local timer = value.timer
    local now = value.now
    local liveSystem = value.liveSystem
    ---@type MarketEventsSnapshot
    return {
        events = {},
        nextId = type(nextId) == "number" and math.floor(nextId) or nil,
        timer = type(timer) == "number" and timer or nil,
        now = type(now) == "number" and now or nil,
        liveSystem = type(liveSystem) == "number" and math.floor(liveSystem) or nil,
        lastSystemAt = lastSystemAt,
        lastKindAt = lastKindAt,
    }
end

function SaveWorkerTest:onInit()
    Log.Info("SaveWorkerTest:onInit: Start")

    local testSlot = "worker_test_slot"
    local path = SaveGame.path(testSlot)
    os.remove(path)
    os.remove(path .. ".bak")
    os.remove(path .. ".tmp")

    -- 1. Binary zero-byte survival through SaveWorker via Payload.FromU8Array
    local workerId = TaskQueue:startWorker("SaveWorkerDirectTest", "script/Shared/Save/SaveWorker.lua", 1)
    assert(workerId ~= nil, "Failed to start SaveWorker")

    local zeroStr = "prefix\0middle\0\0suffix"
    local meta = { slot = testSlot, name = "ZeroTest", note = zeroStr, schema = SaveGame.SCHEMA }
    local state = makeMinimalState(1, zeroStr)
    local metaBytes = SaveCodec.encode(meta)
    local raw = SaveCodec.encode(state)
    assert(metaBytes:find("\0", 1, true) ~= nil or raw:find("\0", 1, true) ~= nil,
        "Encoded test payload must contain embedded NUL bytes")

    local tbl = PayloadTable.Create()
    tbl:add("path", Payload.FromString(path))
    tbl:add("metaBytes", Payload.FromU8Array(ffi.cast("const uint8_t*", metaBytes), #metaBytes))
    tbl:add("raw", Payload.FromU8Array(ffi.cast("const uint8_t*", raw), #raw))
    local taskId = assert(TaskQueue:sendTask(workerId, Payload.FromTable(tbl)), "sendTask failed")
    local doneId, res, err = TaskQueue:waitTaskResult(workerId, 10000)
    assert(doneId == taskId, "Unexpected taskId")
    assert(err == nil, "Worker error: " .. tostring(err))
    assert(type(res) == "table" and res.ok == true, "SaveWorker write failed: " .. tostring(res and res.problem))

    local readMeta, readState = SaveFile.read(path)
    assert(readMeta and readMeta.note == zeroStr, "Zero bytes corrupted in metadata")
    assert(type(readState) == "table" and readState.game.pilotName == zeroStr, "Zero bytes corrupted in state")

    TaskQueue:stopWorker(workerId)

    -- 2. Rapid back-to-back async autosaves + flushAsync + SaveGame.read
    local origCapture = SaveGame.capture
    local origSummary = SaveGame.summary
    local currentIter = 0
    SaveGame.capture = function(_game)
        return makeMinimalState(currentIter, "save\0iter" .. tostring(currentIter))
    end
    ---@param slot string
    SaveGame.summary = function(_game, slot)
        return {
            slot = slot,
            name = "RapidPilot-" .. tostring(currentIter),
            savedAt = 1700000000 + currentIter,
            playTime = currentIter * 10,
            system = "Sol",
            credits = 1000 + currentIter * 250,
            schema = SaveGame.SCHEMA,
        }
    end

    ---@class (exact) Meridian
    local stubGame = {}
    local totalSaves = 10
    for i = 1, totalSaves do
        currentIter = i
        local ok, problem = SaveGame.saveAsync(stubGame, testSlot)
        assert(ok, "saveAsync failed on iter " .. i .. ": " .. tostring(problem))
    end

    local flushed, flushProblem = SaveGame.flushAsync(15000)
    assert(flushed, "flushAsync failed: " .. tostring(flushProblem))

    local finalMeta, finalState = SaveGame.read(testSlot)
    assert(finalMeta and finalMeta.name == "RapidPilot-" .. tostring(totalSaves),
        "Expected latest meta, got: " .. tostring(finalMeta and finalMeta.name))
    assert(type(finalState) == "table" and finalState.wallet.balance == 1000 + totalSaves * 250,
        "Expected latest wallet balance")
    assert(finalState.game.pilotName == "save\0iter" .. tostring(totalSaves),
        "Zero bytes corrupted in latest async save")

    SaveGame.capture = origCapture
    SaveGame.summary = origSummary
    SaveGame.stopWorker()
    SaveGame.remove(testSlot)
    os.remove(path .. ".tmp")

    -- 3. MarketEvents snapshot/restore with new cooldown fields and legacy snapshots
    local MarketEvents = require("Modules.Economy.Managers.MarketEvents")
    MarketEvents:reset()
    MarketEvents.nextId = 5
    MarketEvents.now = 2400.0
    MarketEvents.liveSystem = 1
    MarketEvents.lastSystemAt = { [1] = 2100.0 }
    MarketEvents.lastKindAt = { boom = 2200.0 }
    local meSnap = SaveCodec.decode(SaveCodec.encode(MarketEvents:snapshot()))
    MarketEvents:reset()
    MarketEvents:restore(toMarketEventsSnapshot(meSnap))
    assert(MarketEvents.lastSystemAt[1] == 2100.0 and MarketEvents.lastKindAt.boom == 2200.0,
        "MarketEvents cooldown timestamps did not survive SaveCodec round-trip")
    local legacyMe = SaveCodec.decode(SaveCodec.encode({
        events = {},
        nextId = 2,
        timer = 120.0,
        now = 500.0,
        liveSystem = 1,
    }))
    MarketEvents:restore(toMarketEventsSnapshot(legacyMe))
    assert(MarketEvents.nextId == 2 and next(MarketEvents.lastSystemAt) == nil and next(MarketEvents.lastKindAt) == nil,
        "Legacy MarketEvents snapshot without cooldown fields failed to restore cleanly")
    MarketEvents:reset()

    Log.Info("SaveWorkerTest:onInit: End (all checks passed)")
    self.done = true
end

function SaveWorkerTest:onPreRender() end

function SaveWorkerTest:onRender() end

function SaveWorkerTest:onPostRender()
    if self.done then self:quit() end
end

return SaveWorkerTest
