#!/usr/bin/env luajit
-- Regression tests for SaveFile size bounds and bounded decompression.
-- Run: luajit tools/ci/test_save_file.lua

local ffi = require("ffi")

---@type string
local repoRoot = (function()
    local here = debug.getinfo(1, "S").source:match("^@(.*)[/\\]tools[/\\]ci[/\\][^/\\]+$")
    return here or "."
end)()

package.path = repoRoot .. "/script/?.lua;" .. package.path

local SaveFile = require("Shared.Save.SaveFile")
local SaveCodec = require("Shared.Save.SaveCodec")

---@param n integer
---@return string
local function u16(n)
    return string.char(n % 256, math.floor(n / 256) % 256)
end

---@param n integer
---@return string
local function u32(n)
    return string.char(
        n % 256,
        math.floor(n / 256) % 256,
        math.floor(n / 65536) % 256,
        math.floor(n / 16777216) % 256
    )
end

---@param flags integer
---@param metaBytes string
---@param payload string
---@param rawLengthOverride? integer
---@return string
local function buildSave(flags, metaBytes, payload, rawLengthOverride)
    return table.concat({
        SaveFile.MAGIC,
        u16(SaveFile.FORMAT_VERSION),
        u16(flags),
        u32(#metaBytes),
        u32(#payload),
        u32(rawLengthOverride or #payload),
        u32(SaveFile.crc32(metaBytes)),
        u32(SaveFile.crc32(payload)),
        metaBytes,
        payload,
    })
end

-- Simple deterministic RLE mock for Bytes (compresses runs of repeated bytes)
-- so this test can run standalone under luajit without loading libphx.
---@param s string
---@return string
local function mockCompress(s)
    ---@type string[]
    local out = {}
    local i = 1
    while i <= #s do
        local ch = s:byte(i)
        local run = 1
        while i + run <= #s and s:byte(i + run) == ch and run < 255 do
            run = run + 1
        end
        out[#out + 1] = string.char(run, ch)
        i = i + run
    end
    return table.concat(out)
end

---@param s string
---@param maxBytes integer
---@return string|nil
local function mockDecompressBounded(s, maxBytes)
    ---@type string[]
    local out = {}
    local total = 0
    if #s % 2 ~= 0 then return nil end
    for i = 1, #s, 2 do
        local run, ch = s:byte(i, i + 1)
        total = total + run
        if total > maxBytes then return nil end
        out[#out + 1] = string.rep(string.char(ch), run)
    end
    return table.concat(out)
end

local decompressCalls = 0
local lastMaxBytes = nil

---@param str string
local function makeMockBytes(str)
    local obj = { _data = str, _pos = 0 }
    function obj:getSize()
        return #self._data
    end
    function obj:rewind()
        self._pos = 0
    end
    ---@param buf ffi.cdata*
    ---@param size integer
    function obj:read(buf, size)
        ffi.copy(buf, self._data:sub(self._pos + 1, self._pos + size), size)
        self._pos = self._pos + size
    end
    function obj:compress()
        return makeMockBytes(mockCompress(self._data))
    end
    function obj:decompress()
        decompressCalls = decompressCalls + 1
        lastMaxBytes = nil
        local inflated = mockDecompressBounded(self._data, SaveFile.MAX_RAW_LENGTH)
        return makeMockBytes(inflated or "")
    end
    ---@param maxBytes integer
    function obj:decompressBounded(maxBytes)
        decompressCalls = decompressCalls + 1
        lastMaxBytes = maxBytes
        local inflated = mockDecompressBounded(self._data, maxBytes)
        if inflated == nil then return nil end
        return makeMockBytes(inflated)
    end
    return obj
end

rawset(_G, "Bytes", {
    FromData = function(ptr, len)
        return makeMockBytes(ffi.string(ptr, len))
    end,
})

local passed = 0
---@param name string
---@param fn fun()
local function test(name, fn)
    decompressCalls = 0
    lastMaxBytes = nil
    fn()
    passed = passed + 1
    print("PASS: " .. name)
end

test("normal compressed pack/unpack round-trip passes h.rawLength to decompressBounded", function()
    local meta = { pilot = "Aria", credits = 4200 }
    local state = { ship = "Dart", cargo = string.rep("X", 1024) }
    local raw = SaveCodec.encode(state)
    local packed = SaveFile.pack(meta, state)

    local gotMeta, gotState = SaveFile.unpack(packed)
    assert(gotMeta and gotMeta.pilot == "Aria", "expected meta to match")
    assert(gotState and gotState.ship == "Dart" and gotState.cargo == state.cargo, "expected state to match")
    assert(decompressCalls == 1, "expected exactly one decompressBounded call")
    assert(lastMaxBytes == #raw, string.format("expected maxBytes=%d, got %s", #raw, tostring(lastMaxBytes)))
end)

test("rejects header with rawLength > MAX_RAW_LENGTH before decompression", function()
    local metaBytes = SaveCodec.encode({ pilot = "Bomb" })
    local payload = mockCompress(string.rep("A", 512))
    local bytes = buildSave(1, metaBytes, payload, SaveFile.MAX_RAW_LENGTH + 1)

    local meta, err = SaveFile.unpack(bytes)
    assert(meta == nil, "expected unpack to fail")
    assert(tostring(err):find("uncompressed length", 1, true), "unexpected error: " .. tostring(err))
    assert(decompressCalls == 0, "decompression must not run when rawLength exceeds MAX_RAW_LENGTH")
end)

test("rejects header with metaLength > MAX_META_LENGTH before decoding", function()
    local metaBytes = SaveCodec.encode({ pilot = "Meta" })
    local payload = SaveCodec.encode({ ok = true })
    -- Build header claiming metaLength > MAX_META_LENGTH
    local bytes = table.concat({
        SaveFile.MAGIC,
        u16(SaveFile.FORMAT_VERSION),
        u16(0),
        u32(SaveFile.MAX_META_LENGTH + 1),
        u32(#payload),
        u32(#payload),
        u32(SaveFile.crc32(metaBytes)),
        u32(SaveFile.crc32(payload)),
        metaBytes,
        payload,
    })

    local meta, err = SaveFile.unpackMeta(bytes)
    assert(meta == nil, "expected unpackMeta to fail")
    assert(tostring(err):find("metadata length", 1, true), "unexpected error: " .. tostring(err))
end)

test("rejects compressed payload expanding past declared h.rawLength", function()
    local metaBytes = SaveCodec.encode({ pilot = "Bomb" })
    -- Compresses 2048 bytes into 18 bytes, but header lies and claims rawLength = 32.
    local payload = mockCompress(string.rep("Z", 2048))
    local bytes = buildSave(1, metaBytes, payload, 32)

    local meta, err = SaveFile.unpack(bytes)
    assert(meta == nil, "expected unpack to fail")
    assert(err == "could not be decompressed", "unexpected error: " .. tostring(err))
    assert(decompressCalls == 1, "expected bounded decompression to be invoked")
    assert(lastMaxBytes == 32, "expected h.rawLength (32) to be passed as maxBytes")
end)

test("rejects non-empty compressed payload when declared h.rawLength is 0", function()
    local metaBytes = SaveCodec.encode({ pilot = "ZeroBomb" })
    local payload = mockCompress("non-empty")
    local bytes = buildSave(1, metaBytes, payload, 0)

    local meta, err = SaveFile.unpack(bytes)
    assert(meta == nil, "expected unpack to fail")
    assert(err == "could not be decompressed", "unexpected error: " .. tostring(err))
    assert(decompressCalls == 1, "expected bounded decompression to be invoked")
    assert(lastMaxBytes == 0, "expected h.rawLength (0) to be passed as maxBytes")
end)

print(string.format("All %d SaveFile tests passed.", passed))
