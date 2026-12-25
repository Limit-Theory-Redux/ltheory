local MusicPlayer = require('Shared.Audio.MusicPlayer')

---The view while the intro plays (`UI/Intro/IntroSequence`, which draws it): empty, with the menu's music.
---@type UIView
local IntroView = UICore.View {
    name = "Intro",
    noDarken = true
}

function IntroView:onInput() end

function IntroView:onUpdate(dt) end

function IntroView:onViewOpen(isPageOpen)
    if isPageOpen then
        MusicPlayer:setGlobalVolume()
        MusicPlayer:queueTrack(GameState.audio.menuTheme, true)
    end
end

function IntroView:onViewClose(isPageClose)
    if isPageClose then
        MusicPlayer:clearQueue()
    end
end

return IntroView
