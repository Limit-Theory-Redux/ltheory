local Tempers = require("Config.Gen.Rulesets.Names.Tempers")

-- Design: doc/script/names.md

---Makes the sounds of a tongue nobody on Earth speaks, by a temper (`Tempers`): consonants from a few places and
---manners of speaking, all the pairs of them there are, as real tongues have theirs; vowels that go together; one or
---two rare sounds that mark every word; and onsets, middles and endings built of these.
local Invent = {}

---Takes an entry of `weights`, removing it.
---@param r NameRandom
---@param weights table<string, number>
---@return string|nil
local function take(r, weights)
    local keys, total = {}, 0
    for key, weight in pairs(weights) do
        keys[#keys + 1] = key
        total = total + weight
    end
    table.sort(keys)
    local left = r:getUniform() * total
    for _, key in ipairs(keys) do
        left = left - weights[key]
        if left <= 0 then
            weights[key] = nil
            return key
        end
    end
    return nil
end

local function copy(t)
    local out = {}
    for key, value in pairs(t) do out[key] = value end
    return out
end

---@param r NameRandom
---@param list any[]
local function shuffle(r, list)
    for i = #list, 2, -1 do
        local j = r:getInt(1, i)
        list[i], list[j] = list[j], list[i]
    end
    return list
end

---@class Consonant
---@field sound string
---@field manner string
---@field place integer

---@param r NameRandom
---@param temper TongueTemper
---@return Consonant[]
local function consonants(r, temper)
    local places, manners = shuffle(r, { 1, 2, 3, 4 }), copy(temper.manners)
    local out = {}
    for _ = 1, Tempers.counts.manners do
        local manner = take(r, manners)
        if not manner then break end
        local any = false
        for p = 1, Tempers.counts.places do
            local sound = Tempers.manners[manner][places[p]]
            if sound ~= "-" then any, out[#out + 1] = true, { sound = sound, manner = manner, place = places[p] } end
        end
        -- A manner none of the places has keeps the one it is said at.
        for place, sound in ipairs(Tempers.manners[manner]) do
            if not any and sound ~= "-" then any, out[#out + 1] = true, { sound = sound, manner = manner,
                place = place } end
        end
    end
    return shuffle(r, out)
end

---Pairs of consonants: rising to the vowel in an onset ("br"), falling from one in a middle ("rk"). A nasal goes
---only before a sound said at its own place ("mb", "nd").
---@param r NameRandom
---@param all Consonant[]
---@param isOnset boolean
---@param count integer
---@return string[]
local function pairsOf(r, all, isOnset, count)
    local out = {}
    for _, a in ipairs(all) do
        for _, b in ipairs(all) do
            local rise = Tempers.sonority[b.manner] - Tempers.sonority[a.manner]
            local fits
            if a.sound == "ng" or b.sound == "ng" or a.sound == "j" or a.manner == "glide" then
                fits = false
            elseif isOnset then
                -- Of the sounds written with two letters, only these are easily said before another.
                fits = rise >= 3 and Tempers.sonority[b.manner] >= 6 and #b.sound == 1
                    and (#a.sound == 1 or b.manner ~= "glide" and a.sound:find("^[skt]h$") ~= nil)
                    and not (a.place == b.place and b.manner == "liquid")
            else
                fits = rise <= -2 and #a.sound == 1 and a.sound ~= "h" and b.sound ~= "h"
                    and (a.manner ~= "nasal" or a.place == b.place)
            end
            if fits then out[#out + 1] = a.sound .. b.sound end
        end
    end
    shuffle(r, out)
    while #out > count do out[#out] = nil end
    return out
end

---Lays `rarer` among `common` so that about `share` of the first ten are of it.
local function mix(common, rarer, share)
    local out, c, m = {}, 1, 1
    for i = 1, #common + #rarer do
        local wantsRare = m <= #rarer and (c > #common or (m - 1) < i * share / 10 - 0.5)
        if wantsRare then
            out[i], m = rarer[m], m + 1
        else
            out[i], c = common[c], c + 1
        end
    end
    return out
end

---@param r NameRandom
---@param template string "VSV"
---@param t table
---@param finals string[]
---@param betweens string[]
---@return string
local function tail(r, template, t, finals, betweens)
    return (template:gsub("%u", function(part)
        return r:common(part == "V" and t.nuclei or part == "C" and finals or betweens)
    end))
end

---The sounds of a new tongue.
---@param r NameRandom
---@param name string|nil Its temper; drawn if nil
---@return table sounds Onsets, nuclei, mids, codas, the endings of each role; `closed`, `isHarmonic`, `temper`
function Invent.sounds(r, name)
    if not name then
        local weights = {}
        for key, temper in pairs(Tempers.tempers) do weights[key] = temper.weight end
        name = take(r, weights) --[[@as string]]
    end
    local temper = Tempers.tempers[name]
    local t = { temper = name, closed = temper.closed, isHarmonic = r:getUniform() < Tempers.harmony }
    local all = consonants(r, temper)
    t.nuclei = copy(Tempers.vowels[take(r, copy(temper.vowels))])

    local singles, betweens, finals = {}, {}, {}
    for _, c in ipairs(all) do
        if c.sound ~= "ng" then singles[#singles + 1] = c.sound end
        if c.manner ~= "glide" then betweens[#betweens + 1] = c.sound end
        local isStop = c.manner == "stop" or c.manner == "voiced" or c.manner == "burst"
        if c.manner ~= "glide" and c.sound ~= "h" and c.sound ~= "j" and (temper.hard or not isStop) then
            finals[#finals + 1] = c.sound
        end
    end
    -- Every tongue can close a word softly.
    if #finals < 3 then
        for _, sound in ipairs(shuffle(r, { "n", "r", "l", "s" })) do
            if #finals < 3 then finals[#finals + 1] = sound end
        end
    end
    t.onsets = mix(singles, pairsOf(r, all, true, 4), temper.clusters)
    t.mids = mix({ table.unpack(betweens) }, pairsOf(r, all, false, 6), temper.middles)
    t.codas = finals

    -- The rare sounds come first where they fit, so that they are heard again and again.
    local rare = shuffle(r, { table.unpack(temper.rare) })
    for i = 1, r:getInt(1, 2) do
        local sound = rare[i]
        if sound:find("^[aeiouy]") then
            if #sound == 2 and sound:find("^[aeiouy][aeiou]$") then
                table.insert(t.nuclei, 2, sound)
            else
                table.insert(t.onsets, 1, sound)
            end
        elseif sound:find("^ng$") or sound:find("^(%a)%1$") or sound == "mb" or sound == "nz" or sound == "kt" then
            table.insert(t.mids, 1, sound)
        else
            table.insert(t.onsets, 1, sound)
            if #sound < 3 and sound ~= "qu" then table.insert(t.mids, 2, sound) end
        end
    end
    -- Some words begin with a vowel.
    table.insert(t.onsets, math.min(3, #t.onsets + 1), "")

    for _, role in ipairs({ "place", "given", "family" }) do
        local ends, known = {}, {}
        for try = 1, 12 do
            local made = tail(r, temper.tails[(try - 1) % #temper.tails + 1], t, finals, betweens)
            if not known[made] and #made <= 4 and #ends < 4 then known[made], ends[#ends + 1] = true, made end
        end
        t[role] = ends
    end
    return t
end

return Invent
