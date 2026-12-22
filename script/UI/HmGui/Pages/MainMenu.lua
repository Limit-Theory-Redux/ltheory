---@type UIPage
local MainMenu = UICore.Page {
    name = "Main_Menu"
}

---@type UIRouter

local ApplicationBindings = require("States.ApplicationBindings")
local Cache = require("Render.Cache")
local TextEntry = require("UI.HmGui.Components.TextEntry")
local MenuDropdown = require("UI.HmGui.Components.MainMenu.MenuWidgets.Dropdown")

local TitleView = require("UI.HmGui.Views.MainMenu.Title")
MainMenu:addViewToPage(TitleView)
local MainView = require("UI.HmGui.Views.MainMenu.Main")
MainMenu:addViewToPage(MainView)
local NewgameView = require("UI.HmGui.Views.MainMenu.Newgame")
MainMenu:addViewToPage(NewgameView)
local LoadgameView = require("UI.HmGui.Views.MainMenu.Loadgame")
MainMenu:addViewToPage(LoadgameView)
local SettingsView = require("UI.HmGui.Views.MainMenu.Settings")
MainMenu:addViewToPage(SettingsView)
local BackgroundView = require("UI.HmGui.Views.MainMenu.Background")
MainMenu:addViewToPage(BackgroundView)
local CreditsView = require("UI.HmGui.Views.MainMenu.Credits")
MainMenu:addViewToPage(CreditsView)

function MainMenu:onInput()
    local isEscape = Input:isPressed(ApplicationBindings.Escape)
    local isRightClick = Input:isPressed(Button.MouseRight)
    if not (isEscape or isRightClick) then return end

    if TextEntry.typing() then
        TextEntry.blur()
        return
    end

    if MenuDropdown.hasOpen() then
        MenuDropdown.closeAll()
        return
    end

    local currentView = MainMenu:getCurrentView()
    if currentView and currentView.onBack then
        currentView:onBack()
    elseif isRightClick and currentView and currentView.name == "Main" then
        MainMenu:setView("Background")
    end
end

function MainMenu:onPageOpen() end

function MainMenu:onPageClose()
    Cache.ReleaseTexture("ui/meridian_wordmark")
    Cache.ReleaseTexture("ui/meridian_wordmark_shadow")
end

function MainMenu:onUpdate(_dt) end

return MainMenu
