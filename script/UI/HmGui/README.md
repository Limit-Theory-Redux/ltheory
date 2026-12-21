# UI Router
The UI Router is inspired by web development (specifically Vue.js) and divides the UI (HmGui) into:
- Pages
- Views
- Components

## Pages
Pages are the highest level of the UI. They can contain multiple Views.

## Views
Views are the second level of the UI. They contain UI components & UI logic. Views are updated by their parent page and only are so if the page is active.

## Components
Components parse HmGui code into an object to make them easily reusable and have their own state. They can also have their own functions if needed. Components are updated by their parent view and only are so if the view is active.

# Guide
Default components can be found in `script/UI/HmGui/Components/Default`. Live router pages (such as `script/UI/HmGui/Pages/MainMenu.lua` and `script/UI/HmGui/Pages/Gameplay.lua`) and their views under `script/UI/HmGui/Views/` demonstrate how pages and views are wired into `UIRouter`.

## Importing the UI Router
The UI Router can be imported and used like this:

```lua
local UIRouter = require('UI.HmGui.UICore.UIRouter')
```

## Functions
#### `UIRouter:addPage(page)` - Adds a page to the router so it can be used.

#### `UIRouter:clearCurrentPage()` - Resets the currently displayed page back to nil.

#### `UIRouter:setCurrentPage(name)` - Sets the currently displayed page. Default is nil.

#### `UIRouter:getCurrentPage()` - Returns the page object of the current page.

#### `UIRouter:getCurrentPageName()` - Returns the name of the current page.

#### `UIRouter:getLastPageName()` - Returns the name of the last page.

#### `UIRouter:getPage(name)` - Gets a page by name.

#### `UIRouter:getAvailablePages()` - Gets all pages that were added to the router and returns them in table.

## Usage
After you import the UI Router you need to import all pages that you want to use. Then you can set the view you want to display directly on the page, in this case "Main". After this is sorted you can add the page to the router and tell it to render the added page.
```lua
local UIRouter = require('UI.HmGui.UICore.UIRouter')
local UIPageMainMenu = require('UI.HmGui.Pages.MainMenu')

function AppState:onInit()
    -- set initial view
    UIPageMainMenu:setView("Main")

    -- add page
    UIRouter:addPage(UIPageMainMenu)
    UIRouter:setCurrentPage("Main_Menu")
end
```

`UIRouter:registerEvents()` is called automatically when `UIRouter` is initialized: it subscribes to `Event.Input` and `Event.Render` via `EventBus` and calls `Gui:beginGui` and `Gui:endGui` internally. Application states do not need to route input/render loops or call `Gui:beginGui` and `Gui:endGui` manually.

### Pages
Pages are defined via the `UICore.Page` object which requires a name, and the views you want to add to the page.

- `addViewToPage(view)` is used to add a view to a page

```lua
---@type UIPage
local MainMenu = UICore.Page {
    name = "Main_Menu"
}

local TitleView = require("UI.HmGui.Views.MainMenu.Title")
MainMenu:addViewToPage(TitleView)
local MainView = require("UI.HmGui.Views.MainMenu.Main")
MainMenu:addViewToPage(MainView)

return MainMenu
```

### Views
Views are defined via the `UICore.View` object which requires a name.

```lua
---@type UIView
local Main = UICore.View {
    name = "Main"
}
```

In this file you can now start defining UI components which will be only updated and rendered if the view is active. The router's input and update hooks are also accessible here so you can make runtime changes in the UI.

```lua
function Main:onInput() end
function Main:onUpdate(dt) end
```

This code shows how you can create a new container and add it to the view and also how you can modify a components state. To have a dynamic state displayed in the UI you need to define a getter function as seen in `getSomeState` you can then modify the state inside the view file with the provided update loop or just use a `GameState`. This getter function needs to be set instead of the variable value into the component ` UIComponent.Text { text = getSomeState }`. The component will use that function to get the last state of that variable and update the component state accordingly. In `switchToTitleScreen` you can see how to switch to another view. Here it is called from a button where a callback function can be defined. `UIComponent.Button { title = "Switch to other view", callback = switchToTitleScreen }`. Raw HmGui code is also allowed and can be used with the `UIComponent.RawInput` component if you need some flexibility and don´t want to create a new component for it.

- `addContent(component)` is used to add a component to a view. Components will be rendered in the order they are added to the view, you might have to take that into consideration.

```lua
local someState = 0

function Main:onUpdate(dt)
    someState = someState + dt
end

local function getSomeState()
    return someState
end

local function switchToTitleScreen()
    UIRouter:getCurrentPage():setView("Other_View")
end

---@type UIComponentContainer
local testContainerInner = UIComponent.Container {
    align = { AlignHorizontal.Center, AlignVertical.Center },
    layoutType = GuiLayoutType.Vertical,
    contents = {
        UIComponent.Button { title = "Switch to other view", callback = switchToTitleScreen },
        UIComponent.Checkbox {
            title = "Checkbox1",
            checked = false,
            callback = function(checked)
                Log.Info("Checkbox1: " .. tostring(checked))
            end
        },
        UIComponent.Checkbox {
            title = "Checkbox2",
            checked = true,
            callback = function(checked)
                Log.Info("Checkbox2: " .. tostring(checked))
            end
        },
        UIComponent.RawInput { fn = function()
            Gui:beginVerticalContainer()
            Gui:setVerticalAlignment(AlignVertical.Stretch)
            Gui:rect()
            Gui:setFixedSize(100, 2)
            Gui:endContainer()
        end },
        UIComponent.Text { text = getSomeState }
    }
}

Main:addContent(testContainerInner)
```

## Default components
The default components are `Button`, `Checkbox`, `Container`, `Divider`, `Dropdown`, `ListSelector`, `ProgressBar`, `RawInput`, `ScrollArea`, `Shape`, `Slider`, `Spacer`, `Switch`, `Text`, `TextView`, and `ToolTip`. Check their code under `script/UI/HmGui/Components/Default/` on how to use them. They are also documented with LuaLS annotations.

## Defining a new component
I will use a simplified text component as an example:

### Component class
Create a new component with `ComponentFactory.meta` so calling `UIComponent.Text { ... }` forwards to `Text:new(...)` instead of requiring `UIComponent.Text:new { ... }`:
```lua
local Cache = require("Render.Cache")
local ComponentFactory = require("UI.HmGui.UICore.ComponentFactory")

---@class UIComponentTextFactory
---@overload fun(args: UIComponentTextConstructor): UIComponentText
local Text = setmetatable({}, ComponentFactory.meta)
Text.__index = Text
```

Now define the language server documentation for the object and the constructor:

```lua
---@class UIComponentText: UIComponent
---@field visible boolean
---@field font string
---@field size number
---@field color Color
---@field text string
---@field render fun(self: UIComponentText) renders the text

---@class UIComponentTextConstructor
---@field visible? boolean|(fun(): boolean)
---@field font? string|(fun(): string)
---@field size? number|(fun(): number)
---@field color? Color|(fun(): Color)
---@field text? string|(fun(): string)
```

After this we can define the `Text.new` function. This will take `args` matching the constructor fields above:

```lua
---returns a text object
---@param args UIComponentTextConstructor
---@return UIComponentText
function Text.new(_, args)
    assert(args, "Text needs its arguments")
```

We then create our new text component object and wrap its properties in `UICore.ComponentState`, providing default values where appropriate:
```lua
    ---@class UIComponentText
    local newText = {}
    newText.state = UICore.ComponentState {
        visible = args.visible,
        font = args.font or "RobotoMedium",
        size = args.size or 14,
        color = args.color or Color(1, 1, 1, 1),
        text = args.text or "undefined text",
    }
```

Now we define the most important part of a component: the `render` function. This runs the HmGui calls for the component each frame. Pass `self` so it can access `self.state`. Each state entry is accessed as a function call (for example `self.state.font()`), which returns either the static value or the result of a getter function such as `getSomeState`. Pass the text string, font, and color directly to `Gui:text(text, font, color)`:

```lua
    newText.render = function(self)
        if not self.state.visible() then
            return
        end

        local text = tostring(self.state.text())
        local font = Cache.Font(self.state.font(), self.state.size())
        Gui:text(text, font, self.state.color())
    end
```
At the end we return the newly created component object:

```lua
    return newText
end
```

Finally, register the component on the global `UIComponent` table and return it:

```lua
-- Add to global UIComponent table
UIComponent.Text = Text

return Text
```
