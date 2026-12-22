local ComponentFactory = require("UI.HmGui.UICore.ComponentFactory")

---@class UIPageFactory
---@overload fun(args: UIPageConstructor): UIPage
local Page = setmetatable({}, ComponentFactory.meta)
Page.__index = Page

---@alias UIPageContent UIComponent|UILayout|(fun(): UIComponent|UILayout|nil)

---@class UIPage
---@field name string
---@field views table<string, UIView>
---@field contents table<integer, UIPageContent> components, or functions that return one (built each frame)
---@field currentView UIView|nil
---@field lastView UIView|nil
---@field addViewToPage fun(self: UIPage, view: UIView)
---@field setView fun(self: UIPage, viewName: string)
---@field getLastView fun(self: UIPage): UIView|nil
---@field getCurrentView fun(self: UIPage): UIView|nil
---@field getAvailableViews fun(self: UIPage): string[]
---@field addContent fun(self: UIPage, component: UIPageContent)
---@field input fun(self: UIPage)
---@field update fun(self: UIPage, dt: integer)
---@field open fun(self: UIPage)
---@field close fun(self: UIPage)
---@field onInput fun(self: UIPage)
---@field onUpdate fun(self: UIPage, dt: integer)
---@field onPageOpen fun(self: UIPage)
---@field onPageClose fun(self: UIPage)

---@class UIPageConstructor
---@field name string
---@field views? table<string, UIView>
---@field contents? table<integer, UIPageContent>

---returns a page object
---@param args UIPageConstructor
---@return UIPage
function Page.new(_, args)
    assert(args, "Page needs its arguments")

    ---@class UIPage
    local newPage = {}
    newPage.name = args.name
    newPage.views = args.views or {}
    newPage.lastView = nil
    newPage.currentView = nil
    newPage.contents = args.contents or {}

    ---@param self UIPage
    ---@param component UIPageContent
    newPage.addContent = function(self, component)
        if not component then
            Log.Error("content nil")
        end

        table.insert(self.contents, component)
    end

    ---@param self UIPage
    ---@param view UIView
    newPage.addViewToPage = function(self, view)
        if not view then
            Log.Error("view nil")
        end

        self.views[view.name] = view
    end

    ---@param self UIPage
    ---@param viewName string
    newPage.setView = function(self, viewName)
        if not viewName then
            Log.Error("viewName nil")
        elseif not self.views[viewName] then
            Log.Error("view doesnt exist")
        end

        if self.lastView ~= self.currentView then
            self.lastView = self.currentView
            self.lastView:close() -- calls onCloseView()
        end
        self.currentView = self.views[viewName]
        self.currentView:open() -- calls onOpenView()
    end

    newPage.getLastView = function(self)
        return self.lastView
    end

    newPage.getCurrentView = function(self)
        return self.currentView
    end

    newPage.getAvailableViews = function(self)
        local viewNames = {}
        for name, _ in pairs(self.views) do
            table.insert(viewNames, name)
        end
        return viewNames
    end

    newPage.close = function(self)
        if self.onPageClose then
            self:onPageClose()
        end

        if self:getCurrentView() then
            self:getCurrentView():close(true)
        end
    end

    newPage.open = function(self)
        if self.onPageOpen then
            self:onPageOpen()
        end

        if self:getCurrentView() then
            self:getCurrentView():open(true)
        end
    end

    newPage.input = function(self)
        if self.onInput then
            -- call onInput function before rendering the components
            self:onInput()
        end

        if self.currentView then
            self.currentView:input()
        end
    end

    ---@param self UIPage
    ---@param dt integer
    newPage.update = function(self, dt)
        if self.onUpdate then
            -- call onUpdate function before rendering the components
            self:onUpdate(dt)
        end

        UICore.View.renderContents(self.contents)

        if self.currentView then
            self.currentView:update(dt)
        end
    end

    return newPage
end

-- Add to global UICore table
UICore.Page = Page

return Page
