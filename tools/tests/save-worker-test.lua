#!/usr/bin/env luajit
-- Standalone regression tests and optional before/after benchmark for SaveCodec,
-- SaveFile, SaveWorker, and SaveGame async worker offloading.
-- Run from repo root:
--   luajit tools/tests/save-worker-test.lua          (functional tests)
--   luajit tools/tests/save-worker-test.lua --bench  (functional tests + benchmark)

package.path = "./script/?.lua;" .. package.path

local ffi = require("ffi")
local SaveCodec = require("Shared.Save.SaveCodec")
local SaveFile = require("Shared.Save.SaveFile")

local runBench = false
for i = 1, #(arg or {}) do
    if arg[i] == "--bench" then
        runBench = true
        break
    end
end

local isWindows = ffi.os == "Windows"
if isWindows then
    ffi.cdef[[
        int CreateDirectoryA(const char *path, void *security);
        int RemoveDirectoryA(const char *path);
        uint32_t GetCurrentProcessId(void);
    ]]
else
    ffi.cdef[[
        int mkdir(const char *pathname, unsigned int mode);
        int rmdir(const char *pathname);
        int getpid(void);
    ]]
end

---@param dirPath string
---@return boolean
local function mkdirOne(dirPath)
    if isWindows then
        return ffi.C.CreateDirectoryA(dirPath, nil) ~= 0
    end
    return ffi.C.mkdir(dirPath, 448) == 0 -- 0700
end

---@param dirPath string
---@return boolean
local function rmdirOne(dirPath)
    if isWindows then
        return ffi.C.RemoveDirectoryA(dirPath) ~= 0
    end
    return ffi.C.rmdir(dirPath) == 0
end

local function createTempDir()
    local base = (isWindows
        and (os.getenv("TEMP") or os.getenv("TMP") or ".")
        or (os.getenv("TMPDIR") or "/tmp")):gsub("[/\\]+$", "")
    ---@type integer
    local pid = isWindows and ffi.C.GetCurrentProcessId() or ffi.C.getpid()
    local stamp = os.time()
    for attempt = 1, 100 do
        local dir = string.format("%s/ltr_save_worker_test_%d_%d_%d", base, pid, stamp, attempt)
        if mkdirOne(dir) then
            local savesDir = dir .. "/saves"
            if mkdirOne(savesDir) then
                return dir
            end
            rmdirOne(dir)
        end
    end
    error("Failed to create temporary directory under " .. base)
end

------------------------------------------------------------------------------
-- Reference (pre-optimization) SaveCodec.encode for byte-identity verification
------------------------------------------------------------------------------
---@class (exact) SaveTable : SaveDataTable
---@alias SaveValue nil|boolean|number|string|SaveTable|function

---@type fun(value: SaveValue): string
local refEncode
do
    local TAG_NIL, TAG_FALSE, TAG_TRUE = 0, 1, 2
    local TAG_UINT, TAG_NINT, TAG_F64 = 3, 4, 5
    local TAG_STR, TAG_STRREF, TAG_TABLE = 6, 7, 8
    local MAX_EXACT = 2 ^ 53
    local doubleBoxRaw = ffi.new("double[1]")
    local doubleBox = doubleBoxRaw --[[@as table<integer, number>]]
    local byteView = ffi.cast("uint8_t*", doubleBoxRaw)

    ---@param out string[]
    ---@param n integer
    local function writeVarint(out, n)
        repeat
            local byte = n % 128
            n = math.floor((n - byte) / 128)
            if n > 0 then byte = byte + 128 end
            out[#out + 1] = string.char(byte)
        until n == 0
    end

    ---@param a SaveKey
    ---@param b SaveKey
    ---@return boolean
    local function keyLess(a, b)
        local ta, tb = type(a), type(b)
        if ta ~= tb then return ta < tb end
        if ta == "boolean" then return (not a) and (b --[[@as boolean]]) end
        return (a --[[@as number|string]]) < (b --[[@as number|string]])
    end

    ---@param out string[]
    ---@param value SaveValue
    ---@param strings { index: table<string, integer>, count: integer }
    ---@param seen table<SaveTable, boolean>
    ---@param path string
    local function writeValue(out, value, strings, seen, path)
        local kind = type(value)
        if value == nil then
            out[#out + 1] = string.char(TAG_NIL)
        elseif kind == "boolean" then
            out[#out + 1] = string.char(value and TAG_TRUE or TAG_FALSE)
        elseif kind == "number" then
            local num = value --[[@as number]]
            if num == math.floor(num) and num > -MAX_EXACT and num < MAX_EXACT
                and not (num == 0 and 1 / num < 0) then
                if num >= 0 then
                    out[#out + 1] = string.char(TAG_UINT)
                    writeVarint(out, math.floor(num))
                else
                    out[#out + 1] = string.char(TAG_NINT)
                    writeVarint(out, math.floor(-num))
                end
            else
                doubleBox[0] = num
                out[#out + 1] = string.char(TAG_F64) .. ffi.string(byteView, 8)
            end
        elseif kind == "string" then
            local str = value --[[@as string]]
            local index = strings.index[str]
            if index then
                out[#out + 1] = string.char(TAG_STRREF)
                writeVarint(out, index)
            else
                strings.count = strings.count + 1
                strings.index[str] = strings.count
                out[#out + 1] = string.char(TAG_STR)
                writeVarint(out, #str)
                out[#out + 1] = str
            end
        elseif kind == "table" then
            local tbl = value --[[@as table<SaveKey, SaveValue>]]
            local tblKey = value --[[@as SaveTable]]
            local mt = getmetatable(tbl)
            local cls = type(mt) == "table" and rawget(mt, "__type") or nil
            if cls then
                error(string.format("SaveCodec: %s is a %s object, which cannot be saved", path, tostring(cls)), 0)
            end
            if seen[tblKey] then
                error(string.format("SaveCodec: %s contains itself", path), 0)
            end
            seen[tblKey] = true
            local n = 0
            while tbl[n + 1] ~= nil do n = n + 1 end
            out[#out + 1] = string.char(TAG_TABLE)
            writeVarint(out, n)
            for i = 1, n do
                writeValue(out, tbl[i], strings, seen, path .. "[" .. i .. "]")
            end
            ---@type SaveKey[]
            local keys = {}
            for key in pairs(tbl) do
                local isArray = type(key) == "number" and key >= 1 and key <= n and key == math.floor(key)
                if not isArray then
                    local keyKind = type(key)
                    if keyKind ~= "string" and keyKind ~= "number" and keyKind ~= "boolean" then
                        error(string.format("SaveCodec: %s has a key of type %s", path, keyKind), 0)
                    end
                    keys[#keys + 1] = key
                end
            end
            table.sort(keys, keyLess)
            writeVarint(out, #keys)
            for _, key in ipairs(keys) do
                writeValue(out, key, strings, seen, path)
                writeValue(out, tbl[key], strings, seen, path .. "." .. tostring(key))
            end
            seen[tblKey] = nil
        else
            error(string.format("SaveCodec: %s is a %s, which cannot be saved", path, kind), 0)
        end
    end

    ---@param value SaveValue
    ---@return string
    refEncode = function(value)
        ---@type string[]
        local out = {}
        writeValue(out, value, { index = {}, count = 0 }, {}, "save")
        return table.concat(out)
    end
end

------------------------------------------------------------------------------
-- Populate a realistic 16-system campaign save
------------------------------------------------------------------------------
---@param iter? integer
---@return SaveTable, SaveTable
local function buildCampaignSave(iter)
    local n = iter or 1
    ---@type table<string, { seenAt: integer, prices: table<integer, { buy: integer, sell: integer, stock: integer }>, name: string }>
    local intel = {}
    ---@type table<string, table<integer, integer[]>>
    local priceHistory = {}
    local galaxyEconomy = {
        systems = {} --[[@as table<integer, { prosperity: number, demand: table<integer, integer>, supply: table<integer, integer> }>]],
        routes = {},
        tick = 48200 + n,
    }
    ---@type table<string, { remaining: integer, depletedAt: integer, ore: string }>
    local asteroids = {}
    ---@type table<string, { cleared: boolean, lootLeft: integer, x: number, y: number, z: number }>
    local salvageSites = {}
    local systemSurvey = {
        visited = {} --[[@as table<integer, { firstSeen: integer, scans: integer }>]],
        bodies = {},
    }
    ---@type table<string, { hangar: { units: table<integer, integer>, capacity: integer }, leases: { recipe: string, progress: number, active: boolean }[], lastTick: integer }>
    local factories = {}
    ---@type table<string, { item: integer, qty: integer, price: integer, side: string, escrow: integer }[]>
    local orders = {}

    for s = 1, 16 do
        local sysName = "System-" .. s
        systemSurvey.visited[s] = { firstSeen = s * 1000, scans = 12 }
        galaxyEconomy.systems[s] = { prosperity = 0.65 + (s % 5) * 0.05, demand = {}, supply = {} }
        for item = 1, 40 do
            galaxyEconomy.systems[s].demand[item] = (s * 17 + item * 31) % 500
            galaxyEconomy.systems[s].supply[item] = (s * 23 + item * 19) % 500
        end
        for st = 1, 4 do
            local key = string.format("sys%d_st%d", s, st)
            ---@type table<integer, { buy: integer, sell: integer, stock: integer }>
            local prices = {}
            ---@type table<integer, integer[]>
            local hist = {}
            for item = 1, 35 do
                prices[item] = { buy = 100 + item * 12 + st * 5, sell = 95 + item * 12 + st * 5, stock = 200 + item * 7 }
                hist[item] = { 100 + item, 102 + item, 99 + item, 105 + item, 101 + item, 104 + item, 103 + item, 106 + item }
            end
            intel[key] = { seenAt = 48000 - s * 100, prices = prices, name = sysName .. " Station " .. st }
            priceHistory[key] = hist
            if st == 1 then
                factories[key] = {
                    hangar = { units = { [1] = 120, [2] = 85, [5] = 40 }, capacity = 1000 },
                    leases = { { recipe = "steel_plate", progress = 0.42, active = true } },
                    lastTick = 48200,
                }
                orders[key] = {
                    { item = 3, qty = 50, price = 145, side = "buy", escrow = 7250 },
                    { item = 7, qty = 25, price = 210, side = "sell", escrow = 0 },
                }
            end
        end
        for r = 1, 25 do
            asteroids[string.format("s%d_rock%d", s, r)] = { remaining = 450 - r * 5, depletedAt = 0, ore = "iron" }
        end
        for sv = 1, 3 do
            salvageSites[string.format("s%d_salv%d", s, sv)] = { cleared = (sv == 1), lootLeft = 4 - sv, x = sv * 120.5, y = -30.25, z = s * 40.0 }
        end
    end

    local meta = {
        slot = "slot1",
        name = "Cmdr Vance #" .. n,
        savedAt = 1766230000 + n,
        playTime = 54321 + n * 5,
        system = "System-7",
        docked = "System-7 Station 1",
        credits = 1245800 + n * 1000,
        ship = "Valiant Frigate",
        gameVersion = "0.7.1",
        schema = 39,
    }
    local state = {
        schema = 39,
        game = {
            scenario = "standard",
            seed = { hi = 123456, lo = 789012 },
            system = 7,
            time = 54321.5 + n,
            pilotName = "Cmdr Vance #" .. n,
            hostilityAccepted = {},
            revealedHideouts = {},
            binaryTag = "bin\0zero\0\0iter" .. n,
        },
        player = { docked = "sys7_st1", position = { x = 12.5, y = -3.25, z = 88.125 }, forward = { x = 0, y = 0, z = 1 } },
        wallet = { balance = 1245800 + n * 1000 },
        cargo = { units = { [1] = 40, [4] = 12, [9] = 5 }, capacity = 120 },
        fleet = { ships = { [1] = { id = 1, hull = "frigate", name = "Valiant Frigate", hullHp = 100, shieldHp = 100 } }, nextId = 2, activeId = 1 },
        reputation = { federation = 0.65, guild = 0.42, syndicate = -0.3 },
        polities = { owners = { 1, 1, 2, 2, 1, 3, 2, 1, 3, 2, 1, 1, 2, 3, 3, 1 } },
        factories = factories,
        orders = orders,
        intel = intel,
        galaxyEconomy = galaxyEconomy,
        stations = {},
        structures = {},
        forces = {},
        bounties = {},
        factionRanks = { federation = 3, guild = 2 },
        contracts = {},
        marketEvents = {},
        gateRaids = { dark = {} },
        navigators = { paidUntil = 0 },
        tornRifts = { seq = 0, list = {} },
        wanted = {},
        priceHistory = priceHistory,
        blueprints = { unlocked = { "steel_plate", "hull_alloy", "pulse_laser" } },
        salvageSites = salvageSites,
        salvageBattles = { seq = 1, list = {} },
        resourceZones = {},
        asteroids = asteroids,
        unstableAnomalies = {},
        professions = { trading = 420, mining = 180, combat = 310 },
        systemSurvey = systemSurvey,
    }
    return meta, state
end

------------------------------------------------------------------------------
-- Hook real system zlib via FFI to match engine Bytes:compress/decompress
------------------------------------------------------------------------------
local okZ, zlib = pcall(ffi.load, "z")
if okZ then
    ffi.cdef[[
        unsigned long compressBound(unsigned long sourceLen);
        int compress2(uint8_t *dest, unsigned long *destLen, const uint8_t *source, unsigned long sourceLen, int level);
        int uncompress(uint8_t *dest, unsigned long *destLen, const uint8_t *source, unsigned long sourceLen);
    ]]
    ---@param data string
    ---@return string
    SaveFile.compress = function(data)
        local srcLen = #data
        local bound = math.floor(assert(tonumber(zlib.compressBound(srcLen))))
        ---@type ffi.cdata*
        local dest = ffi.new("uint8_t[?]", bound)
        ---@type ffi.cdata*
        local destLen = ffi.new("unsigned long[1]", bound)
        ---@type integer
        local rc = zlib.compress2(dest, destLen, ffi.cast("const uint8_t*", data), srcLen, 6)
        assert(rc == 0, "zlib compress2 failed: " .. tostring(rc))
        return ffi.string(dest, math.floor(assert(tonumber(destLen[0]))))
    end
    ---@param data string
    ---@return string
    SaveFile.decompress = function(data)
        local cap = math.max(#data * 8, 65536)
        while true do
            ---@type ffi.cdata*
            local dest = ffi.new("uint8_t[?]", cap)
            ---@type ffi.cdata*
            local destLen = ffi.new("unsigned long[1]", cap)
            ---@type integer
            local rc = zlib.uncompress(dest, destLen, ffi.cast("const uint8_t*", data), #data)
            if rc == 0 then
                return ffi.string(dest, math.floor(assert(tonumber(destLen[0]))))
            elseif rc == -5 then -- Z_BUF_ERROR
                cap = cap * 2
            else
                error("zlib uncompress failed: " .. tostring(rc))
            end
        end
    end
end

------------------------------------------------------------------------------
-- Test 1: Byte-identical SaveCodec.encode output
------------------------------------------------------------------------------
do
    local meta, state = buildCampaignSave(1)
    ---@type SaveValue[]
    local cases = {
        nil,
        true,
        false,
        0,
        -0.0,
        1,
        -1,
        127,
        128,
        16384,
        (2 ^ 53) - 1,
        -((2 ^ 53) - 1),
        2 ^ 53,
        3.141592653589793,
        math.huge,
        -math.huge,
        "",
        "\0",
        "hello\0world\0\0!",
        {},
        { 1, 2, 3, 4, 5 },
        { single = 42 },
        { [true] = "yes" },
        { 10, 20, singleHash = "only" },
        { [true] = 1, [false] = 2, [10] = "ten", [2.5] = "half", z = 1, a = 2, m = { 1, { inner = "a\0b" } } },
        meta,
        state,
    }
    for idx, val in ipairs(cases) do
        local expected = refEncode(val)
        local actual = SaveCodec.encode(val)
        assert(actual == expected, string.format("Test 1 failed: byte mismatch on case %d (len %d vs %d)",
            idx, #actual, #expected))
    end
    print("PASS Test 1: SaveCodec.encode is byte-identical across all cases including 16-system campaign save")
end

------------------------------------------------------------------------------
-- Test 2: Exact unchanged error messages for cycles, objects, and invalid types
------------------------------------------------------------------------------
do
    ---@param label string
    ---@param value table<string, unknown>
    local function assertSameError(label, value)
        local okRef, errRef = pcall(refEncode, value)
        local okNew, errNew = pcall(SaveCodec.encode, value)
        assert(not okRef and not okNew, label .. ": expected both to error")
        assert(errNew == errRef, string.format("%s: error mismatch\n  expected: %s\n  actual:   %s",
            label, tostring(errRef), tostring(errNew)))
    end

    local directCycle = {}
    directCycle.self = directCycle
    assertSameError("direct cycle", directCycle)

    local nestedCycle = { items = { { name = "x" } --[[@as table<string, SaveValue>]] } }
    nestedCycle.items[1].back = nestedCycle
    assertSameError("nested array+hash cycle", nestedCycle)

    local classObj = setmetatable({ x = 1 }, { __type = "Entity" })
    assertSameError("class object", { player = { ship = classObj } })

    assertSameError("function value in array", { list = { 1, function() end } })
    assertSameError("function value in single-key table", { only = function() end })
    assertSameError("invalid key type", { bad = { [{}] = 1 } })
    assertSameError("invalid key type in nested array", { arr = { { [function() end] = "v" } } })

    print("PASS Test 2: SaveCodec error messages are identical for cycles, objects, and invalid types/keys")
end

------------------------------------------------------------------------------
-- Test 3 & 4: Binary zero-byte survival through SaveWorker + concurrent autosaves
------------------------------------------------------------------------------
do
    local tempDir = createTempDir()
    local slot = "slot1"
    local benchPath = tempDir .. "/bench.ltrsave"

    local function cleanupTempDir()
        local savePath = tempDir .. "/saves/" .. slot .. ".ltrsave"
        os.remove(savePath)
        os.remove(savePath .. ".bak")
        os.remove(savePath .. ".tmp")
        os.remove(benchPath)
        os.remove(benchPath .. ".bak")
        os.remove(benchPath .. ".tmp")
        rmdirOne(tempDir .. "/saves")
        rmdirOne(tempDir)
    end

    local okRun, runErr = xpcall(function()
    -- Set up minimal globals required to load SaveWorker.lua and SaveGame.lua standalone
    rawset(_G, "ffi", ffi)
    rawset(_G, "Log", {
        Info = function() end,
        Warn = function() end,
        Error = function(fmt, ...)
            io.stderr:write("LOG ERROR: " .. string.format(fmt, ...) .. "\n")
        end,
    })
    rawset(_G, "Config", { paths = { files = tempDir .. "/" }, gameVersion = "0.7.1" })

    ---@class (exact) TestMockPayload
    ---@field kind string
    ---@field value? string|table<string, TestMockPayload>
    ---@field raw? string

    -- Capture SaveWorker's processSave function via stubbed Init & WorkerFunction
    ---@type (fun(payload: SaveValue): string)|nil
    local capturedProcessSave = nil
    package.loaded["Init"] = true
    package.loaded["Core.Util.WorkerFunction"] = {
        ---@param fn fun(payload: SaveValue): string
        ---@return fun(payload: SaveValue): string
        Create = function(fn)
            capturedProcessSave = fn
            return fn
        end,
    }
    dofile("script/Shared/Save/SaveWorker.lua")
    assert(type(capturedProcessSave) == "function", "SaveWorker.lua did not register Run via WorkerFunction.Create")

    -- Faithful mock of Payload / PayloadTable / TaskQueue:
    -- Payload.FromString truncates at first NUL byte (like C cstr), whereas
    -- Payload.FromU8Array copies exact bytes and decodes to 1-based byte array
    -- just like PayloadConverter:payloadToValue!
    rawset(_G, "Payload", {
        ---@param s string
        ---@return TestMockPayload
        FromString = function(s)
            local nul = s:find("\0", 1, true)
            local truncated = nul and s:sub(1, nul - 1) or s
            return { kind = "string", value = truncated }
        end,
        ---@param ptr ffi.cdata*
        ---@param len integer
        ---@return TestMockPayload
        FromU8Array = function(ptr, len)
            -- Real engine Payload.FromU8Array copies raw bytes in Rust (memcpy into Vec<u8>)
            local copied = len > 0 and ffi.string(ptr, len) or ""
            return { kind = "u8array", raw = copied }
        end,
        ---@param tbl { fields: table<string, TestMockPayload> }
        ---@return TestMockPayload
        FromTable = function(tbl)
            return { kind = "table", value = tbl.fields }
        end,
    })
    rawset(_G, "PayloadTable", {
        Create = function()
            local t = { fields = {} --[[@as table<string, TestMockPayload>]] }
            ---@param name string
            ---@param payload TestMockPayload
            function t:add(name, payload)
                self.fields[name] = payload
            end
            return t
        end,
    })

    ---@type { id: integer, payload: TestMockPayload }[]
    local mockQueue = {}
    ---@type { id: integer, result: string|nil, err: string|nil }[]
    local mockResults = {}
    local nextTaskId = 1
    local workerStarted = false
    local workerStopped = false

    ---@param p TestMockPayload
    ---@return SaveValue
    local function decodeMockPayload(p)
        if p.kind == "string" then return p.value --[[@as string]] end
        if p.kind == "u8array" then
            -- Mirrors PayloadConverter:payloadToValue on the worker thread
            local s = p.raw or ""
            ---@type integer[]
            local bytes = {}
            for i = 1, #s do bytes[i] = s:byte(i) end
            return bytes --[[@as SaveTable]]
        end
        if p.kind == "table" then
            ---@type table<string, SaveValue>
            local out = {}
            for k, v in pairs(p.value --[[@as table<string, TestMockPayload>]]) do
                out[k] = decodeMockPayload(v)
            end
            return out --[[@as SaveTable]]
        end
        return p.value --[[@as SaveValue]]
    end

    local function runOneMockTask()
        local item = table.remove(mockQueue, 1)
        if not item then return false end
        local decoded = decodeMockPayload(item.payload)
        local ok, res = pcall(assert(capturedProcessSave), decoded)
        if ok then
            mockResults[#mockResults + 1] = { id = item.id, result = res --[[@as string|nil]], err = nil }
        else
            mockResults[#mockResults + 1] = { id = item.id, result = tostring(res), err = tostring(res) }
        end
        return true
    end

    rawset(_G, "TaskQueue", {
        startWorker = function(_self, name, scriptPath, instances)
            assert(name == "SaveWorker")
            assert(scriptPath == "script/Shared/Save/SaveWorker.lua")
            assert(instances == 1, "SaveWorker must be single-threaded (instances == 1)")
            workerStarted = true
            workerStopped = false
            return 77
        end,
        stopWorker = function(_self, id)
            assert(id == 77)
            workerStopped = true
            return true
        end,
        sendTask = function(_self, id, payload)
            assert(id == 77)
            local taskId = nextTaskId
            nextTaskId = nextTaskId + 1
            mockQueue[#mockQueue + 1] = { id = taskId, payload = payload }
            return taskId
        end,
        nextTaskResult = function(_self, id)
            assert(id == 77)
            local r = table.remove(mockResults, 1)
            if not r then return nil end
            return r.id, r.result, r.err
        end,
        waitTaskResult = function(_self, id, _timeoutMs)
            assert(id == 77)
            if #mockResults == 0 then
                runOneMockTask()
            end
            local r = table.remove(mockResults, 1)
            if not r then return nil end
            return r.id, r.result, r.err
        end,
    })

    -- Stub game manager modules required at top of SaveGame.lua
    for _, mod in ipairs({
        "Modules.NPC.Reputation",
        "Modules.Economy.Managers.PlayerWallet",
        "Modules.Economy.Managers.PlayerCargo",
        "Modules.Economy.Managers.PlayerFactories",
        "Modules.Economy.Managers.MarketIntel",
        "Modules.Economy.Managers.GalaxyEconomy",
        "Modules.Economy.Systems.MarketSystem",
        "Modules.Constructs.Managers.PlayerFleet",
        "Modules.Economy.Components.StockComponent",
        "Modules.Economy.Managers.PlayerStations",
        "Modules.Economy.Managers.PlayerForces",
    }) do
        rawset(package.loaded, mod, {})
    end

    local SaveGame = require("Shared.Save.SaveGame")
    local currentIter = 0
    SaveGame.capture = function()
        local _, st = buildCampaignSave(currentIter)
        return st
    end
    SaveGame.summary = function()
        local m = buildCampaignSave(currentIter)
        return m
    end

    local path = SaveGame.path(slot)
    os.remove(path); os.remove(path .. ".bak"); os.remove(path .. ".tmp")

    local rawMeridian = { labeledEntities = {}, resX = 0, resY = 0 }
    local stubMeridian = rawMeridian --[[@as Meridian]]

    -- Test 3 + 4: Enqueue 12 rapid back-to-back async autosaves (all queued before flushing)
    local total = 12
    for i = 1, total do
        currentIter = i
        local ok, problem = SaveGame.saveAsync(stubMeridian, slot)
        assert(ok, "saveAsync failed: " .. tostring(problem))
    end
    assert(workerStarted, "SaveWorker should have started")
    assert(#mockQueue == total, "Expected all " .. total .. " tasks queued in FIFO order")

    local flushed, flushErr = SaveGame.flushAsync(5000)
    assert(flushed and flushErr == nil, "flushAsync failed: " .. tostring(flushErr))
    assert(#mockQueue == 0 and #mockResults == 0, "Expected queue drained after flushAsync")

    local meta, state, fromBackup = SaveGame.read(slot)
    assert(meta ~= nil and type(state) == "table", "SaveGame.read failed after flushAsync: " .. tostring(state))
    assert(not fromBackup, "Expected primary save, not backup")
    assert(meta.name == "Cmdr Vance #" .. total, "Expected latest meta name, got " .. tostring(meta.name))
    assert(state.wallet.balance == 1245800 + total * 1000, "Expected latest wallet balance")
    assert(rawget(state.game, "binaryTag") == "bin\0zero\0\0iter" .. total,
        "Embedded NUL bytes did not survive SaveWorker U8Array transfer")

    -- Backup should hold save #(total - 1)
    local bakMeta, bakState = SaveFile.read(path .. ".bak")
    assert(bakMeta and bakMeta.name == "Cmdr Vance #" .. (total - 1), "Expected .bak to hold previous save")
    assert(type(bakState) == "table" and bakState.game.binaryTag == "bin\0zero\0\0iter" .. (total - 1),
        "Embedded NUL bytes corrupted in .bak")

    print("PASS Test 3: Binary zero bytes survive SaveWorker Payload.FromU8Array round-trip")
    print("PASS Test 4: 12 rapid back-to-back async autosaves flush in FIFO order and load latest cleanly")

    -- Test 5: Fallback when TaskQueue is unavailable
    SaveGame.stopWorker()
    assert(workerStopped, "SaveGame.stopWorker should stop the worker")
    local savedTQ = rawget(_G, "TaskQueue")
    rawset(_G, "TaskQueue", nil)
    currentIter = 99
    local okSync, errSync = SaveGame.saveAsync(stubMeridian, slot)
    assert(okSync, "Sync fallback failed: " .. tostring(errSync))
    local syncMeta, syncState = SaveGame.read(slot)
    assert(syncMeta and syncMeta.name == "Cmdr Vance #99" and syncState and syncState.wallet.balance == 1245800 + 99000,
        "Sync fallback did not write latest save")
    rawset(_G, "TaskQueue", savedTQ)
    print("PASS Test 5: Synchronous SaveFile.writeEncoded fallback works when TaskQueue is unavailable")

    -- Test 6: MarketEvents snapshot/restore with new cooldown fields and legacy snapshots
    do
        package.loaded["Shared.Registries.Items"] = package.loaded["Shared.Registries.Items"] or { byName = {} }
        package.loaded["Shared.Audio.Sfx"] = package.loaded["Shared.Audio.Sfx"] or { cue = function() end }
        package.loaded["Shared.Audio.FeedbackCue"] = package.loaded["Shared.Audio.FeedbackCue"] or { emit = function() return false, 0 end }
        local MarketEvents = require("Modules.Economy.Managers.MarketEvents")

        -- 6a. New snapshot with lastSystemAt and lastKindAt round-trips through SaveCodec
        MarketEvents:reset()
        MarketEvents.nextId = 7
        MarketEvents.timer = 180.5
        MarketEvents.now = 4200.0
        MarketEvents.liveSystem = 2
        MarketEvents.lastSystemAt = { [1] = 3600.0, [2] = 4050.25 }
        MarketEvents.lastKindAt = { boom = 3900.0, raids = 4100.5 }
        MarketEvents.events = {
            {
                id = 6,
                kind = "fire",
                systemId = 3,
                items = { [10] = true, [14] = true },
                factor = 1.85,
                startsAt = 4000.0,
                endsAt = 5200.0,
                title = "Refinery fire in System-3",
                text = "Output halted: Steel and Titanium prices climbing",
            },
        }
        local snap = MarketEvents:snapshot()
        local decoded = SaveCodec.decode(SaveCodec.encode(snap))
        MarketEvents:reset()
        MarketEvents:restore(decoded --[[@as MarketEventsSnapshot|nil]])
        assert(MarketEvents.nextId == 7, "Expected nextId=7 after restore")
        assert(MarketEvents.liveSystem == 2, "Expected liveSystem=2 after restore")
        assert(#MarketEvents.events == 1 and MarketEvents.events[1].kind == "fire", "Expected active event restored")
        assert(MarketEvents.events[1].items[10] and MarketEvents.events[1].items[14], "Expected event items restored")
        assert(MarketEvents.lastSystemAt[1] == 3600.0 and MarketEvents.lastSystemAt[2] == 4050.25,
            "Expected lastSystemAt cooldown timestamps restored")
        assert(MarketEvents.lastKindAt.boom == 3900.0 and MarketEvents.lastKindAt.raids == 4100.5,
            "Expected lastKindAt recency timestamps restored")

        -- 6b. Legacy snapshot lacking lastSystemAt and lastKindAt loads cleanly
        local legacySnap = {
            events = {
                {
                    id = 3,
                    kind = "famine",
                    systemId = 1,
                    items = { 21 },
                    factor = 2.1,
                    startsAt = 1000.0,
                    endsAt = 1900.0,
                    title = "Supply crisis in System-1",
                    text = "Stores running low: Water wanted at any price",
                },
            },
            nextId = 4,
            timer = 95.0,
            now = 1500.0,
            liveSystem = 1,
        }
        local decodedLegacy = SaveCodec.decode(SaveCodec.encode(legacySnap))
        MarketEvents:restore(decodedLegacy --[[@as MarketEventsSnapshot|nil]])
        assert(MarketEvents.nextId == 4 and #MarketEvents.events == 1 and MarketEvents.events[1].kind == "famine",
            "Expected legacy MarketEvents snapshot to restore events")
        assert(type(MarketEvents.lastSystemAt) == "table" and next(MarketEvents.lastSystemAt) == nil,
            "Expected legacy restore to default lastSystemAt to empty table")
        assert(type(MarketEvents.lastKindAt) == "table" and next(MarketEvents.lastKindAt) == nil,
            "Expected legacy restore to default lastKindAt to empty table")

        MarketEvents:reset()
        print("PASS Test 6: MarketEvents snapshot/restore preserves cooldown history and handles legacy saves")
    end

    --------------------------------------------------------------------------
    -- Optional Benchmark (--bench): Main-thread autosave latency (BEFORE vs AFTER)
    --------------------------------------------------------------------------
    if runBench then
        local benchMeta, benchState = buildCampaignSave(1)
        os.remove(benchPath); os.remove(benchPath .. ".bak"); os.remove(benchPath .. ".tmp")

        ---@param p string
        ---@return string|nil
        local function readAll(p)
            local f = io.open(p, "rb")
            if not f then return nil end
            local b = f:read("*a")
            f:close()
            return b
        end

        -- Baseline (old synchronous path: refEncode + compress + crc32 + write + readAll + rename)
        ---@param p string
        ---@param m SaveValue
        ---@param s SaveValue
        local function baselineSyncWrite(p, m, s)
            local mb = refEncode(m)
            local raw = refEncode(s)
            local bytes = SaveFile.packEncoded(mb, raw)
            local temp = p .. ".tmp"
            local f = assert(io.open(temp, "wb"))
            assert(f:write(bytes))
            f:close()
            assert(readAll(temp) == bytes)
            local bak = p .. ".bak"
            if SaveFile.exists(p) then
                os.remove(bak)
                assert(os.rename(p, bak))
            end
            assert(os.rename(temp, p))
        end

        -- New main-thread async dispatch path (optimized SaveCodec.encode + Payload.FromU8Array + sendTask)
        ---@param p string
        ---@param m SaveValue
        ---@param s SaveValue
        local function afterAsyncDispatch(p, m, s)
            local mb = SaveCodec.encode(m)
            local raw = SaveCodec.encode(s)
            local tbl = PayloadTable.Create()
            tbl:add("path", Payload.FromString(p) --[[@as Payload]])
            tbl:add("metaBytes", Payload.FromU8Array(ffi.cast("const uint8_t*", mb), #mb) --[[@as Payload]])
            tbl:add("raw", Payload.FromU8Array(ffi.cast("const uint8_t*", raw), #raw) --[[@as Payload]])
            return Payload.FromTable(tbl)
        end

        -- Warm up JIT
        for _ = 1, 5 do
            baselineSyncWrite(benchPath, benchMeta, benchState)
            afterAsyncDispatch(benchPath, benchMeta, benchState)
        end

        local N = 30
        ---@type number[]
        local beforeSamples = {}
        ---@type number[]
        local afterSamples = {}
        for i = 1, N do
            local t0 = os.clock()
            baselineSyncWrite(benchPath, benchMeta, benchState)
            beforeSamples[i] = (os.clock() - t0) * 1000
        end
        for i = 1, N do
            local t0 = os.clock()
            afterAsyncDispatch(benchPath, benchMeta, benchState)
            afterSamples[i] = (os.clock() - t0) * 1000
        end
        table.sort(beforeSamples)
        table.sort(afterSamples)

        local beforeP50 = beforeSamples[math.ceil(N * 0.50)]
        local beforeP95 = beforeSamples[math.ceil(N * 0.95)]
        local afterP50 = afterSamples[math.ceil(N * 0.50)]
        local afterP95 = afterSamples[math.ceil(N * 0.95)]
        print(string.format("BENCHMARK (16-system campaign save, N=%d, zlib=%s):", N, tostring(okZ)))
        print(string.format("  BEFORE (sync main thread):  p50 = %.3f ms, p95 = %.3f ms", beforeP50, beforeP95))
        print(string.format("  AFTER  (async main thread): p50 = %.3f ms, p95 = %.3f ms (%.2fx faster p50)",
            afterP50, afterP95, beforeP50 / math.max(afterP50, 0.001)))
        assert(afterP50 < beforeP50, "Expected async main-thread p50 latency to be lower than sync baseline")
    end
    end, debug.traceback)

    cleanupTempDir()
    if not okRun then
        error(runErr, 0)
    end
end
