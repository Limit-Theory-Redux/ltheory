local ComponentFactory = require("UI.HmGui.UICore.ComponentFactory")

---@class (exact) UIPageFactory: metatable
---@field new fun(self: UIPageFactory, args: UIPageConstructor): UIPage
---@overload fun(args: UIPageConstructor): UIPage
local Page = setmetatable({}, ComponentFactory.meta)
Page.__index = Page

---@alias UIPageContent UIComponent|(fun(): UIComponent|nil)

---@class (exact) UIPage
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
---@field onInput? fun(self: UIPage)
---@field onUpdate? fun(self: UIPage, dt: integer)
---@field onPageOpen? fun(self: UIPage)
---@field onPageClose? fun(self: UIPage)

---@class (exact) UIPageConstructor
---@field name string
---@field views? table<string, UIView>
---@field contents? table<integer, UIPageContent>

---returns a page object
---@param args UIPageConstructor
---@return UIPage
function Page.new(_, args)
    assert(args, "Page needs its arguments")

    ---@type UIPage
    local newPage = {
        name = args.name,
        views = args.views or {},
        lastView = nil,
        currentView = nil,
        contents = args.contents or {},

        ---@param self UIPage
        ---@param component UIPageContent
        addContent = function(self, component)
            if not component then
                Log.Error("content nil")
            end

            table.insert(self.contents, component)
        end,

        ---@param self UIPage
        ---@param view UIView
        addViewToPage = function(self, view)
            if not view then
                Log.Error("view nil")
            end

            self.views[view.name] = view
        end,

        ---@param self UIPage
        ---@param viewName string
        setView = function(self, viewName)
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
        end,

        getLastView = function(self)
            return self.lastView
        end,

        getCurrentView = function(self)
            return self.currentView
        end,

        getAvailableViews = function(self)
            local viewNames = {}
            for name, _ in pairs(self.views) do
                table.insert(viewNames, name)
            end
            return viewNames
        end,

        close = function(self)
            if self.onPageClose then
                self:onPageClose()
            end

            if self:getCurrentView() then
                self:getCurrentView():close(true)
            end
        end,

        open = function(self)
            if self.onPageOpen then
                self:onPageOpen()
            end

            if self:getCurrentView() then
                self:getCurrentView():open(true)
            end
        end,

        input = function(self)
            if self.onInput then
                -- call onInput function before rendering the components
                self:onInput()
            end

            if self.currentView then
                self.currentView:input()
            end
        end,

        ---@param self UIPage
        ---@param dt integer
        update = function(self, dt)
            if self.onUpdate then
                -- call onUpdate function before rendering the components
                self:onUpdate(dt)
            end

            UICore.View.renderContents(self.contents)

            if self.currentView then
                self.currentView:update(dt)
            end
        end,
    }

    return newPage
end

-- Add to global UICore table
UICore.Page = Page

return Page
