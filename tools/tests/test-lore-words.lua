--[[----------------------------------------------------------------------------
  test-lore-words: the words of the lore (lore.toml) that text picks out.

  Usage:
      luajit tools/tests/test-lore-words.lua
----------------------------------------------------------------------------]]

---@type string
local repoRoot = (function()
    local thisFile = debug.getinfo(1, "S").source:gsub("^@", "")
    return thisFile:match("^(.*)[/\\]tools[/\\]tests[/\\]test%-lore%-words%.lua$") or "."
end)()

package.path = table.concat({
    repoRoot .. "/tools/?.lua",
    repoRoot .. "/script/?.lua",
    repoRoot .. "/script/?/__init__.lua",
    package.path,
}, ";")

local HeadlessCombat = require("lib.headless-combat")
HeadlessCombat.setup({ repoRoot = repoRoot, quietWarn = true })

require("Shared.Registries.Items")
local LoreData = require("Shared.Data.LoreData")
local RichText = require("UI.HmGui.Components.Hud.RichText")
local EntityTooltip = require("UI.HmGui.Components.Hud.EntityTooltip")

local passed, failed = 0, 0
---@param cond boolean
---@param msg string
local function check(cond, msg)
    if cond then
        passed = passed + 1
        print("  PASS  " .. msg)
    else
        failed = failed + 1
        io.stderr:write("  FAIL  " .. msg .. "\n")
    end
end

--- The names a text picks out, as "kind:id", in order.
---@param text string
---@return string
local function links(text)
    ---@type string[]
    local out = {}
    for _, t in ipairs(RichText.parse(text)) do
        if t.ref then out[#out + 1] = t.ref.kind .. ":" .. (t.ref.kind == "item" and t.text or tostring(t.ref.id)) end
    end
    return table.concat(out, ", ")
end

---@param text string
---@param want string
local function picks(text, want)
    local got = links(text)
    check(got == want, string.format("%q picks out [%s]%s", text, want, got == want and "" or " (got [" .. got .. "])"))
end

print("Test 1: words found in text")
picks("the rift is shut", "lore:Rift")
picks("Proctors are looking for them", "lore:Proctor")
picks("The Vesperate pays for strays taken alive.", "lore:The Vesperate, lore:Stray")
picks("Drifting past a riftless astray moon", "")
picks("A rift, two rifts, and a Rift again", "lore:Rift")

print("Test 2: other names win over lore words")
picks("Refined Remnant, blessed by the Rite", "item:Refined Remnant, lore:The Rite")
picks("A coal of gatefire sealed in remnant", "lore:Gatefire, lore:Remnant")

print("Test 3: everyday spellings stay plain")
picks("Prevents runaway harmonics", "")
picks("Two Void Embers", "")

print("Test 4: every word has a card, and says something")
for _, word in ipairs(LoreData.words()) do
    local card = EntityTooltip.describe({ kind = "lore", id = word.name, name = word.name })
    check(card ~= nil and card.title == word.name and #(card.note or "") > 20 and #(card.note or "") <= 260,
        word.name .. " has a card of a readable length")
end
local guild = assert(EntityTooltip.describe({ kind = "lore", id = "The Vesperate", name = "The Vesperate" }))
check(#guild.rows == 1 and guild.rows[1][1] == "Standing", "the Vesperate's card shows your standing")

print(string.format("\ntest-lore-words: %d passed, %d failed", passed, failed))
os.exit(failed == 0 and 0 or 1)
