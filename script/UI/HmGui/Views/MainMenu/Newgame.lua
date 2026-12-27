---@type UIView
local NewgameView = UICore.View {
    name = "Newgame",
    noDarken = true -- the page darkens the scene itself
}

---@type UIRouter
local UIRouter = require("UI.HmGui.UICore.UIRouter")
local MenuStyle = require("UI.HmGui.Styles.MenuStyle")
local Style = require("UI.HmGui.Views.Gameplay.Docked.Style")
local PageKit = require("UI.HmGui.Components.MainMenu.Pages.PageKit")
local MenuRows = require("UI.HmGui.Components.MainMenu.Pages.MenuRows")
local PicturePreview = require("Render.PicturePreview")
local RenderCoreSystem = require("Modules.Rendering.Systems.RenderCoreSystem")
local Scenarios = require("Config.Scenarios")
local DiscoveryDefs = require("Shared.Definitions.DiscoveryDefs")
---@type RandomNumberGenerator
local rng = RNG.FromTime()

-- Known seeds for testing, picked in the Test Seed dropdown (which then
-- overrides the Universe Seed field). TODO: replace with a proper list.
local testSeeds = {
    { "Test Seed 1",                                      11487961515238620437ULL },
    { "Test Seed 2",                                      6934033808124312024ULL },
    { "Test Seed 3",                                      8616071071418665380ULL },
    { "Test Seed 4",                                      17682038400513250095ULL },
    { "KEEP black",                                       5022463494542550306ULL },  -- good for testing dynamic lighting
    { "KEEP red",                                         5012768293123392491ULL },
    { "KEEP blue and milky white",                        4933876146649964811ULL },
    { "MAYBE orange-ish",                                 2008422628673393673ULL },
    { "KEEP gold-yellow",                                 5712598467986491931ULL },
    { "KEEP milky-white and light blue",                  8272263000674654607ULL },  -- really pretty
    { "KEEP bluish-green with a bright gold star",        14169804077813660835ULL },
    { "KEEP violet",                                      9806676695553338612ULL },
    { "KEEP blue",                                        14600758714913275339ULL },
    { "KEEP bright green",                                11589761683708427350ULL },
    { "KEEP blue-red-orange",                             3432712644463072838ULL },
    { "MAYBE 'Hubble palette'",                           10630444862697458122ULL },
    { "KEEP even bluish-white with a bright yellow star", 5199604093543988311ULL },
    { "KEEP completely dark with one small blue star",    9471911754066691691ULL },
    { "looks pretty cool",                                15887563511063255006ULL },
    { "looks pretty cool too",                            976665863517979971ULL },
}

local scenarioNames = {}
for i, scenario in ipairs(Scenarios) do scenarioNames[i] = scenario.name end

local testSeedNames = { "None" }
for _, entry in ipairs(testSeeds) do testSeedNames[#testSeedNames + 1] = entry[1] end

-- 2^64 - 1, the largest seed
local MAX_SEED = 18446744073709551615ULL

---The seed as the player sees it: digits, without LuaJIT's `ULL` suffix.
---@param seed integer
---@return string
local function seedToText(seed)
    return (tostring(seed):gsub("U?LL$", ""))
end

---The seed a text stands for. A whole number from 0 to 2^64 - 1 is used as it is;
---any other text (a word, a longer number) is hashed, so it works as a seed too.
---Empty text gives nil: a random seed.
---@param text string
---@return integer|nil
local function textToSeed(text)
    text = text:match("^%s*(.-)%s*$")
    if text == "" then
        return nil
    end
    if text:match("^%d+$") then
        local seed = 0ULL
        for i = 1, #text do
            local digit = text:byte(i) - 48
            if seed > (MAX_SEED - digit) / 10ULL then
                return Hash.FNVStr64(text) -- larger than 2^64 - 1
            end
            seed = seed * 10ULL + digit
        end
        return seed
    end
    return Hash.FNVStr64(text)
end

-- THE SEED FIELD
-- 1 = None: the player's own seed in the field. Otherwise a test seed, which
-- the field shows (dimmed, read-only) instead of the player's text.
local testSeedIndex = 1
local scenarioIndex = Scenarios.indexOf(Scenarios.newGame) or 1 -- in Scenarios (Config/Scenarios)
local ownSeedText = ""

-- The sign of the button that rolls a new seed (arrows in a circle).
local ROLL_ICON = "\u{f2f1}"
local seedView -- rebuilt when the field's state changes
local seedViewKey

local function usingTestSeed()
    return testSeedIndex > 1
end

---The text in a TextView. `TextData:text()` gives a C string (`const char *`),
---not a Lua string, so it is copied into one.
---@return string
local function textOf(textView)
    return ffi.string(textView.state.textData():text())
end

local function fieldText()
    if usingTestSeed() then
        return seedToText(testSeeds[testSeedIndex - 1][2])
    end
    return ownSeedText
end

---The TextView for the field, made again when needed.
local function getSeedView()
    -- a new TextView (new text data) for every choice: the engine copies new
    -- text data into the field, also into an editable one
    local key = usingTestSeed() and (":test" .. testSeedIndex) or ":own"
    if seedViewKey ~= key then
        if seedView and not usingTestSeed() and seedViewKey and seedViewKey:find(":own") then
            ownSeedText = textOf(seedView) -- keep what the player typed
        end
        seedView = UIComponent.TextView {
            text = fieldText(),
            editable = not usingTestSeed(),
            multiline = false,
            style = {
                -- (the face, size and ink of a choice's name)
                font = { size = 14, family = "Unageo", weight = 500 },
                brush = usingTestSeed() and Style.Color.Ink3 or Style.Color.Ink,
                selectionBrush = MenuStyle.color.selection,
                cursorBrush = Style.Color.Ink,
            },
            alignment = TextAlignment.Middle,
            width = MenuRows.FIELD_MIDDLE_W,
            align = { AlignHorizontal.Center, AlignVertical.Center },
            -- with a callback, the TextView copies what is typed into its text data
            callback = function() end,
        }
        seedViewKey = key
    end
    return seedView
end

---The TextView for the player's name, made when first drawn; it stays as typed for the next new game.
local nameView
local function getNameView()
    nameView = nameView or UIComponent.TextView {
        text = "",
        editable = true,
        multiline = false,
        style = {
            font = { size = 14, family = "Unageo", weight = 500 },
            brush = Style.Color.Ink,
            selectionBrush = MenuStyle.color.selection,
            cursorBrush = Style.Color.Ink,
        },
        alignment = TextAlignment.Middle,
        width = MenuRows.FIELD_MIDDLE_W,
        align = { AlignHorizontal.Center, AlignVertical.Center },
        callback = function() end,
    }
    return nameView
end

---The name typed for the player, or nil while the field is empty.
---@return string|nil
local function typedName()
    local name = nameView and textOf(nameView):gsub("%s+", " "):gsub("^ ", ""):gsub(" $", "") or ""
    return name ~= "" and name or nil
end

---The player's own seed text (also while a test seed hides it).
local function getOwnSeedText()
    if seedView and not usingTestSeed() then
        return textOf(seedView)
    end
    return ownSeedText
end

local function setOwnSeedText(text)
    ownSeedText = text
    if seedView and not usingTestSeed() then
        seedView.state.textData():setText(text)
    end
end

local function rollSeed()
    setOwnSeedText(seedToText(rng:get64()))
end

local function setTestSeed(index)
    if not usingTestSeed() then
        ownSeedText = getOwnSeedText()
    end
    testSeedIndex = index
end

-- A new random seed each time the view opens, so the player can see (and note
-- down or share) the seed of the game they start.
function NewgameView:onInput() end
function NewgameView:onUpdate(dt) end
local list -- the page's rows

function NewgameView:onViewOpen(isPageOpen)
    -- Back from the galaxy step keeps the seed the galaxy was previewed with.
    if not NewgameView.keepSeed then rollSeed() end
    NewgameView.keepSeed = false
    PageKit.opened()
end
function NewgameView:onViewClose(isPageClose) list:close() end

local function switchToMainScreen()
    UIRouter:getCurrentPage():setView("Main")
end

---The seed the game starts with: the test seed, or the Universe Seed (a new random one if empty).
local function currentSeed()
    local seed
    if usingTestSeed() then
        seed = testSeeds[testSeedIndex - 1][2]
    else
        seed = textToSeed(getOwnSeedText())
    end
    if not seed then
        seed = rng:get64()
        setOwnSeedText(seedToText(seed))
    end
    return seed
end

local function startNewGame()
    local seed = currentSeed()

    -- Route through the app state's scene builder (UniverseManager +
    -- Rulesets + SolarSystemVisualizer) via the seam the state exposes
    -- in onInit (GameState.startGame).
    GameState.player.newName = typedName()
    if GameState.startGame then
        GameState.startGame(seed, Scenarios[scenarioIndex])
    end
end

---Whether the scenario picked plays in a generated galaxy.
local function galaxyScenario()
    return Scenarios[scenarioIndex].galaxy ~= nil
end

------------------------------------------------------------------------------
-- The page

-- Whether the seed and the name are typed into, as of the last frame.
local seedLit, nameLit = false, false

---The seed's field, framed as the page's choices are: the seed between their ends, and a button for a new one
---where their next arrow stands.
local function drawSeed()
    local test = usingTestSeed()
    MenuRows.beginField(not test and seedLit)
    Style.gap(MenuRows.FIELD_BUTTON_W)
    Gui:beginStackContainer()
    Gui:setFixedSize(MenuRows.FIELD_MIDDLE_W, MenuRows.FIELD_H)
    Gui:setClipping(true)
    getSeedView():render()
    seedLit = Gui:hasFocus()
    Gui:endContainer()
    if MenuRows.fieldButton(ROLL_ICON, not test) then
        MenuStyle.playClick()
        rollSeed()
    end
    Gui:endContainer()
end

---The sky at the brightness picked: the one behind the menu, as the screen would show it.
---@param width number design pixels
local function drawSky(width)
    local high = math.floor(width * 9 / 16)
    local scale = Gui:containerScale()
    Gui:image(PicturePreview.sky(math.floor(width * scale), math.floor(high * scale), RenderCoreSystem:skyGain()))
    Gui:setFixedSize(width, high)
end

---The player's name, framed as the seed is.
local function drawName()
    MenuRows.beginField(nameLit)
    Style.gap(MenuRows.FIELD_BUTTON_W)
    Gui:beginStackContainer()
    Gui:setFixedSize(MenuRows.FIELD_MIDDLE_W, MenuRows.FIELD_H)
    Gui:setClipping(true)
    getNameView():render()
    nameLit = Gui:hasFocus()
    Gui:endContainer()
    Style.gap(MenuRows.FIELD_BUTTON_W)
    Gui:endContainer()
end

---The index of the entry of `list` whose `key` is `value`; the first without one.
---@return integer
local function indexOf(list, key, value)
    for i, entry in ipairs(list) do
        if entry[key] == value then return i end
    end
    return 1
end

---@param list table[]
---@return string[]
local function namesOf(list)
    local names = {}
    for i, entry in ipairs(list) do names[i] = entry.name end
    return names
end

---What the player may know at the start (`DiscoveryDefs.StartKnowledge`), a line each.
---@return string
local function knowledgeHelp()
    local text = { "What you know when the game starts. The rest is found by flying, scanning (H) and surveying, "
        .. "or bought from a cartographic agency." }
    for _, k in ipairs(DiscoveryDefs.StartKnowledge) do text[#text + 1] = k.name .. ": " .. k.text end
    return table.concat(text, "\n")
end

local people = Config.game.people

---@type MenuRow[]
local rows = {
    { kind = "section", label = "Game" },
    {
        kind = "choice", label = "Scenario",
        help = function() return Scenarios[scenarioIndex].description or "How the game starts." end,
        options = scenarioNames,
        get = function() return scenarioIndex end,
        set = function(index) scenarioIndex = index end,
    },
    {
        kind = "custom", label = "Your name", draw = drawName,
        help = "Who you are when the game starts. Leave it empty and your home realm names you.",
    },
    {
        kind = "custom", label = "Universe seed", draw = drawSeed,
        help = "What the universe is made from: the same seed makes the same one. Type a number or any text, "
            .. "or take a new random one.",
    },
    {
        kind = "choice", label = "Test seed",
        help = "Known seeds for testing. One of them takes the place of the universe seed; pick None to use "
            .. "your own.",
        options = testSeedNames,
        get = function() return testSeedIndex end,
        set = setTestSeed,
    },
    { kind = "section", label = "World" },
    {
        kind = "choice", label = "Economy",
        help = "How much of the star system's economy there is: its factions' stations, traders, miners, "
            .. "security and pirates. Off has none.",
        options = namesOf(Config.gen.economyDensities),
        get = function() return indexOf(Config.gen.economyDensities, "value", GameState.gen.economyDensity) end,
        set = function(index) GameState.gen.economyDensity = Config.gen.economyDensities[index].value end,
    },
    {
        kind = "choice", label = "Known space",
        help = knowledgeHelp(),
        options = namesOf(DiscoveryDefs.StartKnowledge),
        get = function() return indexOf(DiscoveryDefs.StartKnowledge, "id", GameState.gen.startKnowledge) end,
        set = function(index) GameState.gen.startKnowledge = DiscoveryDefs.StartKnowledge[index].id end,
    },
    {
        -- The deep simulation of crews (Config.game.people), each part on its own.
        kind = "checks", label = "Crew needs",
        help = "The deep simulation of crews, each part on its own; all of it is off by default.",
        checks = {
            {
                label = "Provisions",
                help = "Crews eat rations, and stations keep a larder of them for visiting crews.",
                get = function() return people.provisions end,
                set = function(on) people.provisions = on end,
            },
            {
                label = "Morale",
                help = "What happens to people moves their morale and opinions of others, and they remember it.",
                get = function() return people.morale end,
                set = function(on) people.morale = on end,
            },
            {
                label = "Wages",
                help = "Crews are paid a share of what their ship earns, and spend it at settlements.",
                get = function() return people.wages end,
                set = function(on) people.wages = on end,
            },
        },
    },
    {
        kind = "slider", label = "Nebula",
        help = "How bright the background nebula is in this game: 1 low, 10 high. Settings > Graphics has a slider "
            .. "that changes it while you play. The picture's sky is the menu's: the colour differs from system "
            .. "to system.",
        picture = drawSky,
        min = 1, max = 10, step = 1,
        format = function(v) return string.format("%d", math.floor(v + 0.5)) end,
        get = function() return GameState.gen.nebulaBrightnessScale end,
        set = function(v) GameState.gen.nebulaBrightnessScale = v end,
    },
}
list = MenuRows("menu-newgame")

---The page's two steps, the one shown lit; nothing for a scenario without a galaxy, which has the first
---only.
---@param step integer
function NewgameView.steps(step)
    if not galaxyScenario() then return end
    for i, name in ipairs({ "Game", "Galaxy" }) do
        if i > 1 then Style.rect(40, 1, Style.Color.Line2) end
        local color = i == step and Style.Color.Cyan or Style.Color.Ink3
        Style.text(tostring(i), 18, color, Style.Font.Number)
        Style.text(name, 16, color, Style.Font.Medium)
    end
end

NewgameView:addContent(PageKit.page {
    title = "NEW GAME",
    back = switchToMainScreen,
    header = function() NewgameView.steps(1) end,
    body = function(_, _, keys) list:draw(rows, keys) end,
    side = function(width) list:help(width) end,
    hints = function()
        return { { "Esc", "back" }, { { "↑", "↓" }, "pick" }, { { "←", "→" }, "change" },
            { "Enter", galaxyScenario() and "next" or "start" } }
    end,
    footer = function(keys)
        Style.fill()
        local galaxy = galaxyScenario()
        if PageKit.action(galaxy and "Next: galaxy" or "Start", Style.Button.Primary, "Enter") or keys.enter then
            if galaxy then UIRouter:getCurrentPage():setView("NewgameGalaxy") else startNewGame() end
        end
    end,
})

-- For the galaxy step (`NewgameGalaxy`): the seed and scenario picked here, and starting the game.
NewgameView.currentSeed = currentSeed
NewgameView.currentScenario = function() return Scenarios[scenarioIndex] end
-- Picks the scenario (an index in `Config/Scenarios`), as its list does.
NewgameView.setScenarioIndex = function(index) scenarioIndex = index end
NewgameView.start = startNewGame

return NewgameView
