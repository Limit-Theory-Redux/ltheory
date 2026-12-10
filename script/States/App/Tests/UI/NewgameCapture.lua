-- Opens New Game from the main menu and saves screenshots of its steps: the first (scenario, seed and
-- settings) and, with the Galaxy scenario picked, the galaxy step with its preview. For checking the
-- layout; quits once the shots are saved.
--
--   LTHEORY_NEWGAME_SHOTS   the folder the shots go to (newgame.png, newgame-galaxy.png)
local Game = require('States.App.LTheoryRedux')
local UIPageMainMenu = require('UI.HmGui.Pages.MainMenu')
local Scenarios = require('Config.Scenarios')

---@class NewgameCapture: LimitTheoryRedux
local NewgameCapture = Subclass("NewgameCapture", Game)

local SHOTS = os.getenv('LTHEORY_NEWGAME_SHOTS') or '.'
-- Frames each step is shown before its shot (the preview and the menu settle).
local SETTLE = 60

function NewgameCapture:onInit()
    Game.onInit(self)
    self.captureMode = true
end

function NewgameCapture:captureTick()
    if not self.shot then return end
    local path = self.shot
    self.shot = nil
    self:captureSave(path)
    Log.Info("NewgameCapture: saved %s", path)
end

function NewgameCapture:onInput(data)
    Game.onInput(self, data)
    self.frames = (self.frames or 0) + 1
    local f = self.frames
    if f == 30 then
        UIPageMainMenu:setView('Newgame')
    elseif f == 30 + SETTLE then
        self.shot = SHOTS .. '/newgame.png'
    elseif f == 30 + SETTLE + 5 then
        for i, s in ipairs(Scenarios) do
            if s.id == 'Galaxy' then require('UI.HmGui.Views.MainMenu.Newgame').setScenarioIndex(i) end
        end
        UIPageMainMenu:setView('NewgameGalaxy')
    elseif f == 30 + 2 * SETTLE + 5 then
        self.shot = SHOTS .. '/newgame-galaxy.png'
    elseif f == 30 + 2 * SETTLE + 10 then
        self:quit(Core.ExitCode.Success)
    end
end

return NewgameCapture
