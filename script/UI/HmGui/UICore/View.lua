local ComponentFactory = require("UI.HmGui.UICore.ComponentFactory")

---@class (exact) UIViewFactory: metatable
---@field renderContents fun(contents: table<integer, UIComponent|(fun(): UIComponent)>)
---@field new fun(self: UIViewFactory, args: UIViewConstructor): UIView
---@overload fun(args: UIViewConstructor): UIView
local View = setmetatable({}, ComponentFactory.meta)
View.__index = View

---@class (exact) UIView
---@field name string
---@field contents table<integer, UIComponent|(fun(): UIComponent)> components, or functions that return one (built each frame)
---@field noDarken boolean Opt out of the UIRouter scene-darken overlay
---@field addContent fun(self: UIView, component: UIComponent|(fun(): UIComponent))
---@field input fun(self: UIView)
---@field update fun(self: UIView, dt: integer)
---@field open fun(self: UIView, isPageOpen?: boolean)
---@field close fun(self: UIView, isPageClose?: boolean)
---@field onInput? fun(self: UIView)
---@field onUpdate? fun(self: UIView, dt: integer)
---@field onViewClose? fun(self: UIView, isPageClose?: boolean)
---@field onViewOpen? fun(self: UIView, isPageOpen?: boolean)
---@field onBack (fun(self: UIView))|nil

---@class (exact) UIViewConstructor
---@field name string
---@field contents? table<integer, UIComponent|(fun(): UIComponent)>
---@field noDarken? boolean

--- Renders a view's or page's contents in order: a function entry is called
--- for the component to draw this frame, and a component whose `visible`
--- getter returns false is skipped.
---@param contents table<integer, UIComponent|(fun(): UIComponent)>
function View.renderContents(contents)
    for _, entry in ipairs(contents) do
        local component = entry
        if type(entry) == "function" then
            ---@cast entry fun(): UIComponent
            component = entry() -- dynamic components
        end
        ---@cast component UIComponent
        local state = component.state
        if not (state and state.visible and not state.visible()) then
            component:render()
        end
    end
end

---returns a view object
---@param args UIViewConstructor
---@return UIView
function View.new(_, args)
    assert(args, "View needs its arguments")

    ---@type UIView
    local newView = {
        name = args.name,
        contents = args.contents or {},
        noDarken = args.noDarken == true,

        ---@param self UIView
        ---@param component UIComponent|(fun(): UIComponent)
        addContent = function(self, component)
            if not component then
                Log.Error("content nil")
            end

            table.insert(self.contents, component)
        end,

        ---@param self UIView
        ---@param isPageClose? boolean
        close = function(self, isPageClose)
            if self.onViewClose then
                self:onViewClose(isPageClose)
            end
        end,

        ---@param self UIView
        ---@param isPageOpen? boolean
        open = function(self, isPageOpen)
            if self.onViewOpen then
                self:onViewOpen(isPageOpen)
            end
        end,

        input = function(self)
            if self.onInput then
                self:onInput()
            end
        end,

        ---@param self UIView
        ---@param dt integer
        update = function(self, dt)
            if self.onUpdate then
                -- call onUpdate function before rendering the components
                self:onUpdate(dt)
            end

            View.renderContents(self.contents)
        end,
    }

    return newView
end

-- Add to global UICore table
UICore.View = View

return View
