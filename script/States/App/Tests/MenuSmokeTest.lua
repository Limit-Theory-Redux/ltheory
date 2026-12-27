--[[
Menu smoke test: boots the real game (LTheoryRedux) and opens every menu
screen for a few frames: the main menu screens (Load Game with two unreadable
saves it plants, one delete cancelled and one confirmed, checked on disk) with
each Settings tab (and the
HUD tab's Switching page with its rule and condition dialogs, its mode
dialogs, and the HUD editor with an element picked, dragged and sized; its
Elements page with the example mod (res/mods) and the disclaimer, and
the editor's Add and Replace lists and a mod's element with its options,
kept), then a new game with its HUD, the pause menu (also from the map), each
tab of the game menu (with a drop and a vent from the hold), the Settings
screen's Controls tab, the player's ship at no health, the choice of who to
go on as and the next ship. It catches a screen that throws while it is built or drawn, like a
setting that no longer exists.

Then every scenario in New Game's Scenario list (Config/Scenarios) is started
from the main menu and regenerated once (B), so a scenario that throws while
it is built, run, drawn or rebuilt fails the test too. The first one starts
from the main menu as well. A scenario
with keys of its own opens Settings > Controls, which must end with them.

Run it from the repository root after a build:

    ./bin/ltr.exe MenuSmokeTest      (macOS/Linux: ./bin/ltr MenuSmokeTest)

Exit code 0 and "MenuSmokeTest: passed" = every screen built and drew without
a script error. A screen that throws stops the game with its error and
traceback and exit code 1 (`Core.Call`); the last "MenuSmokeTest: checking"
line names the screen.

The test uses a settings folder of its own (`MenuSmokeTest`, next to the
game's), emptied at start: it runs on the default settings and HUD, and never
reads or writes the player's user.ini or hud.toml (leaving the Settings screen
saves them).

It needs a GPU and a window, so CI does not run it.

With LTHEORY_MENU_SHOTS (a folder) it also saves a screenshot of each Settings tab, game menu
tab and Load Game screen, for checking the layout.

Not covered: the Ship_Creation and System_Map views of the Gameplay page, which
still use Legacy objects and are not wired into the new game yet.
]]

local Game = require('States.App.LTheoryRedux')
local UIPageMainMenu = require('UI.HmGui.Pages.MainMenu')
local SettingsView = require('UI.HmGui.Views.MainMenu.Settings')
local HudModeDialog = require('UI.HmGui.Views.MainMenu.HudModeDialog')
local HudRuleDialog = require('UI.HmGui.Views.MainMenu.HudRuleDialog')
local HudLayoutEditor = require('UI.HmGui.Views.MainMenu.HudLayoutEditor')
local HudMods = require('UI.HmGui.Components.Hud.HudMods')
local SettingsHudElements = require('UI.HmGui.Views.MainMenu.SettingsHudElements')
local HudProfile = require('UI.HmGui.Components.Hud.HudProfile')
local LoadgameView = require('UI.HmGui.Views.MainMenu.Loadgame')
local GameSave = require('States.GameSave')
local Scenarios = require('Config.Scenarios')
local CoreComponents = require('Modules.Core.Components')
local Economy = require('Modules.Economy.Components')
local InventoryManager = require('Modules.Economy.Managers.InventoryManager')
local Succession = require('Modules.Player.Managers.Succession')
local GameMenu = require('Modules.Map.GameMenu')
local Items = require('Shared.Registries.Items')
local PlayerCargo = require('Modules.Player.Managers.PlayerCargo')
local CanisterSystem = require('Modules.Salvage.Systems.CanisterSystem')

local FRAMES_PER_SCREEN = 5
local SHOTS = os.getenv('LTHEORY_MENU_SHOTS')
local GAME_SEED = 1

-- A settings folder of its own, emptied: default settings and HUD, and the
-- player's user.ini and hud.toml stay untouched.
Config.paths.files = Directory.GetPrefPath(Config.org, 'MenuSmokeTest')
os.remove(Config.paths.files .. Config.userInitFilename .. Config.userInitFiletype)
os.remove(Config.paths.files .. Config.userInitFilename .. '_backup' .. Config.userInitFiletype)
os.remove(HudProfile.path())

--- The screens in the order they are opened: { name, open = function }.
local screens = {}

local function screen(name, open, frames)
    screens[#screens + 1] = { name = name, open = open, frames = frames or FRAMES_PER_SCREEN }
end

-- Two saves in the test's own saves folder for Load Game to list, neither readable: an unreadable
-- one can be deleted too. The first listed is deleted below; the second is left.
local PLANTED = { 'menusmoke-a', 'menusmoke-b' }
local function plantSaves()
    lfs.mkdir(GameSave.dir())
    for i, slot in ipairs(PLANTED) do
        local f = assert(io.open(GameSave.path(slot), 'wb'))
        f:write('not a save ' .. i)
        f:close()
    end
end
local function exists(slot)
    return lfs.attributes(GameSave.path(slot), 'mode') == 'file'
end
---The Load Game row of the first planted save (the folder may hold others, which stay).
local function plantedRow()
    for i, save in ipairs(LoadgameView:getSaves()) do
        if save.slot == PLANTED[1] then return i end
    end
    error('Load Game does not list the planted save ' .. PLANTED[1])
end

for _, view in ipairs({ 'Title', 'Main', 'Newgame' }) do
    screen('Main menu > ' .. view, function() UIPageMainMenu:setView(view) end)
end
screen('Main menu > Loadgame', function()
    plantSaves()
    UIPageMainMenu:setView('Loadgame')
    local listed = #LoadgameView:getSaves()
    if listed < #PLANTED then error(string.format('Load Game lists %d saves, not the %d planted', listed, #PLANTED)) end
end)
local deleted
screen('Main menu > Loadgame > Delete save', function()
    LoadgameView:askDelete(plantedRow())
    deleted = LoadgameView:getDeleting()
    if not deleted or deleted.slot ~= PLANTED[1] then error('Delete on a planted save\'s row asks nothing') end
end)
screen('Main menu > Loadgame (delete cancelled)', function()
    LoadgameView:cancelDelete()
    if LoadgameView:getDeleting() or not exists(deleted.slot) then error('a cancelled delete deleted the save') end
end)
screen('Main menu > Loadgame > Delete save (again)', function() LoadgameView:askDelete(plantedRow()) end)
screen('Main menu > Loadgame (deleted)', function()
    local before = #LoadgameView:getSaves()
    LoadgameView:confirmDelete()
    if exists(deleted.slot) then error('the deleted save is still on disk: ' .. deleted.slot) end
    if #LoadgameView:getSaves() ~= before - 1 then error('Load Game still lists the deleted save') end
    for _, slot in ipairs(PLANTED) do
        if slot ~= deleted.slot and not exists(slot) then error('a save that was not deleted is gone: ' .. slot) end
    end
end)

---The index of the Settings tab named `name`.
local function settingsTab(name)
    for tab = 1, SettingsView:getCategoryCount() do
        if SettingsView:getCategoryName(tab) == name then return tab end
    end
    error('Settings has no ' .. name .. ' tab')
end

for tab = 1, SettingsView:getCategoryCount() do
    screen('Main menu > Settings > ' .. SettingsView:getCategoryName(tab), function()
        SettingsView:setCategory(tab)
        if UIPageMainMenu:getCurrentView() ~= SettingsView then
            UIPageMainMenu:setView('Settings')
        end
    end)
end

-- The HUD tab's second page, and its dialogs for a rule and a condition.
screen('Main menu > Settings > HUD > Switching', function()
    SettingsView:setCategory(2)
    SettingsView:setHudPage(2)
end)
screen('Main menu > Settings > HUD > Rule', function() HudRuleDialog.editRule(1) end)
screen('Main menu > Settings > HUD > New condition', function() HudRuleDialog.editCondition(nil) end)
screen('Main menu > Settings > HUD > Condition', function() HudRuleDialog.editCondition(1) end)
screen('Main menu > Settings > HUD (dialog closed)', function()
    HudRuleDialog.close()
    SettingsView:setHudPage(1)
end)
-- The first page's dialogs for a new mode and a mode.
screen('Main menu > Settings > HUD > New mode', function() HudModeDialog.newMode(nil) end)
screen('Main menu > Settings > HUD > Mode', function() HudModeDialog.editMode(HudProfile.modeIds()[1]) end)
screen('Main menu > Settings > HUD (mode dialog closed)', function() HudModeDialog.close() end)
-- The HUD editor on the first mode: an element picked, then dragged with the
-- panels faded, then sized from a corner, the panels hidden, and Cancel.
screen('Main menu > Settings > HUD > Edit HUD', function()
    HudLayoutEditor.open(HudProfile.modeIds()[1])
    HudLayoutEditor.select('target-panel')
end)
screen('Main menu > Settings > HUD > Edit HUD > Move', function()
    local l, t, r, b = HudLayoutEditor.layout():box('target-panel')
    HudLayoutEditor.press((l + r) / 2, (t + b) / 2)
    HudLayoutEditor.moveTo((l + r) / 2 - 300, (t + b) / 2 + 10)
end)
screen('Main menu > Settings > HUD > Edit HUD > Size', function()
    HudLayoutEditor.release()
    local corner = HudLayoutEditor.layout():corners('target-panel').tl
    HudLayoutEditor.press(corner[1], corner[2])
    HudLayoutEditor.moveTo(corner[1] - 40, corner[2] - 40)
end)
screen('Main menu > Settings > HUD > Edit HUD (panels hidden)', function()
    HudLayoutEditor.release()
    HudLayoutEditor.togglePanels()
end)
screen('Main menu > Settings > HUD (editor cancelled)', function() HudLayoutEditor.cancel() end)
-- The Elements page with the example mod and the disclaimer; then Edit HUD's
-- Add list, the mod's element added with its options, and the Replace list.
-- The element stays in the mode (Done), so the new game draws it.
screen('Main menu > Settings > HUD > Elements', function()
    HudMods.load { root = 'res/mods/', switches = Config.paths.files .. 'mods.toml' }
    SettingsView:setHudPage(3)
end)
screen('Main menu > Settings > HUD > Elements > Turn on', function()
    SettingsHudElements.ask('example.bar-speedometer')
end)
screen('Main menu > Settings > HUD > Elements (mod on)', function() SettingsHudElements.answer(true) end)
screen('Main menu > Settings > HUD > Edit HUD > Add', function()
    HudLayoutEditor.open(HudProfile.modeIds()[1])
    HudLayoutEditor.openPicker('add')
end)
screen('Main menu > Settings > HUD > Edit HUD > Options', function()
    HudLayoutEditor.add('example.bar-speedometer')
end)
screen('Main menu > Settings > HUD > Edit HUD > Replace', function()
    HudLayoutEditor.select('speed-tape')
    HudLayoutEditor.openPicker('replace')
end)
screen('Main menu > Settings > HUD (editor done)', function()
    HudLayoutEditor.close()
    SettingsView:setHudPage(1)
end)

-- Leaving Settings for Credits also saves the settings (into the test's folder).
for _, view in ipairs({ 'Credits', 'Background' }) do
    screen('Main menu > ' .. view, function() UIPageMainMenu:setView(view) end)
end

screen('Game > HUD', function() Game:startGame(GAME_SEED, nil, { newGame = true }) end)
screen('Game > Pause menu', function() Game:openPauseMenu() end)
screen('Game > Settings > Controls', function()
    SettingsView:setCategory(settingsTab('Controls'))
    Game:openSettings()
end)
screen('Game > Settings > Back', function() Game:closeSettings() end)
-- Escape from the map opens the pause menu, and closing it goes back to the map.
screen('Game > Map', function()
    Game:closePauseMenu()
    Game:setMapMode(2)
end)
screen('Game > Map > Pause menu', function()
    assert(Game.mapMode == 2, "the map is open")
    Game:openPauseMenu()
    assert(Game.mapMode == 0 and Game.pauseMenuOpen, "the pause menu opens over the map, closing it")
end)
screen('Game > Map > Pause menu > Back', function()
    Game:closePauseMenu()
    assert(Game.mapMode == 2, "closing the pause menu goes back to the map")
end)
-- The game menu's tabs, each opened by its key's action and shown over the map.
for _, tab in ipairs({ "ship", "command", "missions", "codex", "map" }) do
    screen('Game > Menu > ' .. tab, function()
        if Game.mapMode ~= 2 or GameMenu.current ~= tab then Game:toggleMenu(tab) end
        assert(Game.mapMode == 2 and GameMenu.current == tab, "the menu shows the " .. tab .. " tab")
    end)
end
screen('Game > Menu > codex > Your story', function()
    GameMenu.show("codex")
    local UniverseScreen = require('Modules.Map.Screens.UniverseScreen')
    UniverseScreen.show("story")
    assert(UniverseScreen.page == "story", "the Universe tab shows what the player did")
end)
screen('Game > Menu > codex > Finds', function()
    GameMenu.show("codex")
    local UniverseScreen = require('Modules.Map.Screens.UniverseScreen')
    UniverseScreen.show("finds")
    assert(UniverseScreen.page == "finds", "the Universe tab shows what the player found")
end)
screen('Game > Menu > codex > Realms', function()
    GameMenu.show("codex")
    local UniverseScreen = require('Modules.Map.Screens.UniverseScreen')
    UniverseScreen.show("realms")
    assert(UniverseScreen.page == "realms", "the Universe tab shows the realms")
end)
screen('Game > Menu > codex > Realms > talk', function()
    local RealmsPage = require('Modules.Map.Screens.RealmsPage')
    local id = RealmsPage.picked()
    if id then RealmsPage.open(id, true) end
end)
screen('Game > Menu > Ship > drop and vent', function()
    require('Modules.Map.Screens.RealmsPage').closeTalk()
    GameMenu.show("ship")
    local ship = Game.playerShip
    local inventory = ship:get(Economy.Inventory)
    -- A light good the hold has room for.
    local itemId
    for id = 1, Items:getItemCount() do
        local definition = Items:getDefinition(id)
        if definition and (definition.mass or 0) > 0 and InventoryManager:getRoomFor(inventory, id) >= 3 then
            itemId = id
            break
        end
    end
    assert(itemId, "a good fits in the hold")
    InventoryManager:add(inventory, itemId, 3)
    local before = InventoryManager:count(inventory, itemId)
    assert(PlayerCargo:drop(itemId, 1), "dropping a unit makes a canister")
    assert(PlayerCargo:vent(itemId, 1), "venting a unit")
    assert(InventoryManager:count(inventory, itemId) == before - 2, "the hold lost the dropped and the vented unit")
    assert(#CanisterSystem.canisters >= 1, "the dropped unit drifts in a canister")
end)
screen('Game > Menu > close', function()
    GameMenu.show("map")
    Game:toggleMenu("map")
    assert(Game.mapMode == 0, "the map's key on the map tab closes the menu")
end)
screen('Game > Ship lost', function()
    Game:setMapMode(0)
    Game.playerShip:get(CoreComponents.Health):setCurrentHealth(0)
    Succession:update(Game, 0)
    assert(Succession:isBetween(), "the player's ship at no health is noticed")
end)
screen('Game > Who to go on as', function()
    Succession:tell(Game, Succession.life)
    Succession:ask(Game, Succession.life)
end)
screen('Game > Next life', function()
    assert(Succession:choose(Succession.life.choices[1]), "the first choice can be taken")
end, 90)

-- From the main menu, as a player would (a frame or more apart: tearing a
-- big star system down and building the next one in one frame needs GPU
-- memory for both). Regenerate gets more frames: it builds a few frames after
-- tearing down.
for _, scenario in ipairs(Scenarios) do
    screen('Scenario > ' .. scenario.name .. ' > Main menu', function() Game:returnToMainMenu() end)
    screen('Scenario > ' .. scenario.name, function() Game:startGame(GAME_SEED, scenario, { newGame = true }) end)
    screen('Scenario > ' .. scenario.name .. ' > Regenerate', function() Game:regenerateScenario() end, 12)
    if scenario.controls then
        screen('Scenario > ' .. scenario.name .. ' > Settings > Controls', function()
            Game:openPauseMenu()
            SettingsView:setCategory(settingsTab('Controls'))
            Game:openSettings()
            local groups = SettingsView:getKeyGroups()
            local last = groups[#groups]
            assert(last and last.title == scenario.name and #last.rows == #scenario.controls,
                "Settings > Controls ends with the scenario's keys")
        end)
        screen('Scenario > ' .. scenario.name .. ' > Settings > Back', function() Game:closePauseMenu() end)
    end
end

local current = 0
local framesOnScreen = 0

--- Called once per frame: after `FRAMES_PER_SCREEN` frames on a screen, open
--- the next one; after the last one, report the pass and quit.
local function advance()
    framesOnScreen = framesOnScreen + 1
    if current > #screens then
        return -- passed; the engine stops after this frame
    end
    if current > 0 and framesOnScreen < screens[current].frames then
        return
    end

    local shown = screens[current]
    if SHOTS and shown and (shown.name:find('Settings > ', 1, true) or shown.name:find('Menu > ', 1, true)
            or shown.name:find('Loadgame', 1, true)) then
        Game:captureSave(string.format('%s/%s.png', SHOTS, shown.name:gsub('[^%w]+', '-')))
    end

    current = current + 1
    framesOnScreen = 0

    local nextScreen = screens[current]
    if not nextScreen then
        Log.Info('MenuSmokeTest: passed, %d screens', #screens)
        Engine:exit()
        return
    end

    Log.Info('MenuSmokeTest: checking %s (%d/%d)', nextScreen.name, current, #screens)
    nextScreen.open()
end

local gameOnInit = Game.onInit
function Game:onInit()
    gameOnInit(self)

    -- A window instead of the game's borderless fullscreen, and no music.
    GameState.render.fullscreen = false
    Window:setFullscreen(false, false)
    self:soundOff()
end

-- Wrapped before `appInit` subscribes `onPreRender` to the frame event.
local gameOnPreRender = Game.onPreRender
function Game:onPreRender(data)
    gameOnPreRender(self, data)
    advance()
end

return Game
