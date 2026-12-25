local MusicPlayer = require('Shared.Audio.MusicPlayer')

---The view while the intro plays (`UI/Intro/IntroSequence`, which draws it and starts the menu's music): empty.
---@type UIView
local IntroView = UICore.View {
    name = "Intro",
    noDarken = true
}

function IntroView:onInput() end

function IntroView:onUpdate(dt) end

function IntroView:onViewOpen(isPageOpen)
    if isPageOpen then MusicPlayer:setGlobalVolume() end
end

function IntroView:onViewClose(isPageClose)
    if isPageClose then
        MusicPlayer:clearQueue()
    end
end

return IntroView
