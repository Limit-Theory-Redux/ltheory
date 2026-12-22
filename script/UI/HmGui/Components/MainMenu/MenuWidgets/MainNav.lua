local SaveGame = require("Shared.Save.SaveGame")
local Nav = require("UI.HmGui.Components.MainMenu.MenuWidgets.Nav")

---The main menu's nav (Continue, New Game … Exit Game), shared by the Main,
---New Game and Load Game screens. Continue loads the most recent save in any
---slot, and is dimmed when there is none.
---@alias MenuMainNavArgs { y: number|nil, selected: integer|nil }

---@param args MenuMainNavArgs
---@return MenuWidget
local function MainNav(args)
    ---@param view string
    ---@return fun()
    local function goTo(view)
        return function()
            require("UI.HmGui.UICore.UIRouter"):getCurrentPage():setView(view)
        end
    end
    return Nav {
        y = args.y or 225,
        selected = args.selected,
        items = {
            {
                title = "Continue",
                enabled = function() return SaveGame.latest() ~= nil end,
                callback = function()
                    local slot = SaveGame.latest()
                    if slot then Meridian:loadGame(slot) end
                end,
            },
            { title = "New Game",  callback = goTo("Newgame") },
            { title = "Load Game", callback = goTo("Loadgame") },
            { title = "Settings",  callback = goTo("Settings") },
            { title = "Credits",   callback = goTo("Credits") },
            { title = "Exit Game", callback = function() Meridian:exit() end }, -- pre-exit operations, then exit
        }
    }
end

-- Add to the global UIComponent table
UIComponent.MenuMainNav = MainNav

return MainNav
