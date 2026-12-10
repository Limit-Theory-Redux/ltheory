--[[
ComponentStateTest: checks component state and its overrides without drawing.

- Reading: constants and getters read as they always have, `visible` is true
  unless given, a field never given is nil, a callback gets its arguments.
- Overrides: one comes first until it is cleared; live data (a function) and a
  value of the wrong type are refused; a write to the state changes the raw
  value under the override.
- Declarations: names, order, ranges and choices; a declared field that was
  never given can be set; a malformed declaration is an error.
- Fields: the declared ones in order, then every other one with its inferred
  type, without calling getters.
- Views: real components with ids are found, their overrides kept and set
  again on a new copy of the view, and what can't be set is reported.

Run it from the repository root after a build:

    ./bin/ltr.exe UI/ComponentStateTest

Logs "ComponentStateTest: N checks passed, M failed" and quits with a failure
exit code if any failed.
]]

local Application = require('States.Application')
local ComponentState = require('UI.HmGui.UICore.ComponentState')

---@class UIComponentStateTest: Application
local ComponentStateTest = Subclass("UIComponentStateTest", Application)

function ComponentStateTest:check(ok, what)
    if ok then
        self.passed = self.passed + 1
    else
        self.failed = self.failed + 1
        Log.Error("ComponentStateTest: %s failed", what)
    end
end

function ComponentStateTest:reading()
    local calls, got = 0, nil
    local state = UICore.ComponentState {
        size = 14,
        hidden = false,
        text = function() calls = calls + 1; return "live " .. calls end,
        callback = function(a, b) got = a + b end,
    }
    self:check(state.size() == 14, "a constant reads as itself")
    self:check(state.hidden() == false, "a false constant reads as false")
    self:check(state.visible and state.visible() == true, "visible is true unless given")
    self:check(state.spacing == nil, "a field never given is nil")
    self:check(state.text() == "live 1" and state.text() == "live 2", "a getter is called on every read")
    state.callback(2, 3)
    self:check(got == 5, "a callback gets its arguments")
    self:check(ComponentState.isState(state) and not ComponentState.isState({}), "isState tells a state from a table")
    self:check(UICore.ComponentState(nil) == nil, "no state without args")
end

function ComponentStateTest:overrides()
    local raw = function() return "data" end
    local state = UICore.ComponentState {
        size = 14,
        label = "Speed",
        padding = { 4, 2 },
        tint = Color(1, 1, 1, 1),
        live = raw,
        style = { background = Color(0, 0, 0, 1) },
    }

    self:check(ComponentState.set(state, "size", 18) and state.size() == 18, "an override comes first")
    self:check(ComponentState.overrides(state).size == 18, "overrides lists it")
    ComponentState.reset(state, "size")
    self:check(state.size() == 14 and next(ComponentState.overrides(state)) == nil, "reset brings the raw value back")

    local ok, reason = ComponentState.set(state, "live", "fixed")
    self:check(not ok and reason and reason:find("live") and state.live() == "data", "live data can't be overridden")
    ok = ComponentState.set(state, "size", "big")
    self:check(not ok and state.size() == 14, "a number field refuses a string")
    ok = ComponentState.set(state, "padding", { 1, 2, 3 })
    self:check(not ok, "a pair of numbers refuses three")
    local pair = { 8, 6 }
    ok = ComponentState.set(state, "padding", pair)
    pair[1] = 99
    self:check(ok and state.padding()[1] == 8 and state.padding()[2] == 6, "a list override is kept as a copy")
    self:check(not ComponentState.set(state, "tint", 1), "a colour field refuses a number")
    self:check(ComponentState.set(state, "tint", Color(1, 0, 0, 1)) and state.tint().g == 0,
        "a colour field takes a colour")
    self:check(not ComponentState.set(state, "style", { background = Color(1, 1, 1, 1) }),
        "a table field can't be edited")
    self:check(not ComponentState.set(state, "missing", 1), "a field that doesn't exist can't be set")
    self:check(ComponentState.set(state, "visible", false) and state.visible() == false, "visible can be overridden")

    -- a write replaces the raw value; the override stays on top of it
    ComponentState.set(state, "label", "Velocity")
    state.label = "Speed (m/s)"
    self:check(state.label() == "Velocity", "a write goes under the override")
    ComponentState.reset(state)
    self:check(state.label() == "Speed (m/s)" and state.visible() == true, "reset without a key clears every override")
    state.extra = 3
    self:check(state.extra and state.extra() == 3, "a write adds a field")
    state.extra = nil
    self:check(state.extra == nil, "writing nil takes it away")
end

local DECLARATION = {
    name = "Gauge",
    fields = {
        { key = "size", name = "Size", type = "number", min = 0.5, max = 2 },
        {
            key = "show", name = "Show", type = "choice",
            choices = { "always", { value = "popup", name = "As a popup" } },
        },
        { key = "spacing", name = "Spacing", type = "number", min = 0 },
        { key = "label", name = "Label" },
        { key = "value", name = "Value", type = "number" },
    },
}

function ComponentStateTest:declarations()
    local reads = 0
    local state = UICore.ComponentState {
        id = "gauge",
        declaration = DECLARATION,
        size = 1,
        show = "always",
        label = "Hull",
        value = function() reads = reads + 1; return 0.5 end,
        color = Color(1, 1, 1, 1),
    }
    self:check(ComponentState.id(state) == "gauge" and ComponentState.declaration(state) == DECLARATION,
        "a state keeps its id and declaration")
    self:check(state.id == nil and state.declaration == nil, "id and declaration are not fields")

    self:check(not ComponentState.set(state, "size", 3), "a declared range refuses a value above it")
    self:check(not ComponentState.set(state, "size", 0.1), "and below it")
    self:check(ComponentState.set(state, "size", 1.5) and state.size() == 1.5, "and takes one inside it")
    self:check(not ComponentState.set(state, "show", "never"), "a choice refuses a value it doesn't list")
    self:check(ComponentState.set(state, "show", "popup") and state.show() == "popup", "and takes one it lists")
    self:check(ComponentState.set(state, "label", "Shield"), "a declared field without a type takes its value's type")
    self:check(not ComponentState.set(state, "label", 7), "and refuses another type")

    self:check(state.spacing == nil, "a declared field never given is nil")
    self:check(not ComponentState.set(state, "spacing", -1), "it refuses a value outside its range")
    self:check(ComponentState.set(state, "spacing", 6) and state.spacing and state.spacing() == 6,
        "it exists once overridden")
    ComponentState.reset(state, "spacing")
    self:check(state.spacing == nil, "and is nil again once reset")
    self:check(not ComponentState.set(state, "value", 1), "a declared field holding live data can't be overridden")

    local fields = ComponentState.fields(state)
    local keys = {}
    for i, field in ipairs(fields) do keys[i] = field.key end
    self:check(table.concat(keys, ",") == "size,show,spacing,label,value", "fields lists the declared ones in order")
    self:check(fields[1].name == "Size" and fields[1].overridden and fields[1].value == 1.5 and fields[1].default == 1,
        "a field has its name, value, default and whether it is overridden")
    self:check(fields[5].live and not fields[5].editable and fields[5].value == nil and fields[5].type == "number",
        "a live field shows as live, keeps its declared type and has no value")

    local all = ComponentState.fields(state, true)
    keys = {}
    for i, field in ipairs(all) do keys[i] = field.key .. ":" .. field.type end
    self:check(table.concat(keys, ",")
        == "size:number,show:choice,spacing:number,label:string,value:number,color:color,visible:boolean",
        "with all, the other fields follow by key with inferred types: " .. table.concat(keys, ","))
    self:check(reads == 0, "listing fields calls no getter")

    local function fails(declaration)
        return not pcall(UICore.ComponentState, { declaration = declaration, size = 1 })
    end
    self:check(fails({ fields = { { key = "size", type = "big" } } }), "an unknown type is an error")
    self:check(fails({ fields = { { key = "size" }, { key = "size" } } }), "a field declared twice is an error")
    self:check(fails({ fields = { { key = "size", type = "choice" } } }), "a choice without choices is an error")
    self:check(fails({ fields = { { key = "size", min = 2, max = 1 } } }), "a min above its max is an error")
    self:check(fails({ fields = { { name = "Size" } } }), "a field without a key is an error")
    self:check(not pcall(UICore.ComponentState, { id = 5 }), "an id that isn't a string is an error")
    self:listChoices()
end

function ComponentStateTest:listChoices()
    local state = UICore.ComponentState {
        declaration = { fields = { {
            key = "align", type = "choice",
            choices = { { value = { "left", "top" }, name = "Top left" }, { "right", "top" } },
        } } },
        align = { "left", "top" },
    }
    self:check(ComponentState.set(state, "align", { "right", "top" }), "a list choice is matched by its items")
    self:check(ComponentState.check(state, "align", ComponentState.overrides(state).align),
        "the copy an override keeps is still one of the choices")
    self:check(ComponentState.set(state, "align", { "left", "top" }), "and so is a named list choice")
    self:check(not ComponentState.set(state, "align", { "left" }), "a list it doesn't name is refused")
end

-- A small menu built from the default components, as a view.
local function menu()
    local view = UICore.View { name = "ComponentStateTestMenu" }
    view:addContent(UIComponent.Container {
        id = "panel",
        padding = { 10, 10 },
        layoutType = GuiLayoutType.Vertical,
        contents = {
            UIComponent.Text { id = "title", text = "Settings", size = 24 },
            UIComponent.Button { id = "ok", title = "OK", callback = function() end },
            UIComponent.Text { text = "no id" },
        },
    })
    view:addContent(function() return UIComponent.Text { id = "dynamic", text = "made while rendering" } end)
    return view
end

function ComponentStateTest:views()
    local view = menu()
    local title = view:findComponent("title")
    self:check(title and title.state.text() == "Settings", "a view finds a component inside a container by id")
    self:check(view:findComponent("panel") and view:findComponent("ok"), "and the container and button")
    self:check(view:findComponent("dynamic") == nil, "a dynamic component is skipped")
    local none, repeated = view:getOverrides()
    self:check(next(none) == nil and #repeated == 0, "a new view has no overrides and no repeated ids")

    ComponentState.set(title.state, "text", "Options")
    ComponentState.set(title.state, "size", 30)
    ComponentState.set(view:findComponent("panel").state, "padding", { 4, 8 })
    local kept = view:getOverrides()
    self:check(kept.title and kept.title.text == "Options" and kept.title.size == 30 and kept.panel.padding[2] == 8,
        "getOverrides keeps them by id")
    self:check(kept.ok == nil, "a component without overrides is left out")

    local copy = menu()
    local problems = copy:applyOverrides(kept)
    self:check(#problems == 0, "applyOverrides sets them on a new copy: " .. table.concat(problems, "; "))
    self:check(copy:findComponent("title").state.text() == "Options"
        and copy:findComponent("panel").state.padding()[1] == 4,
        "the copy reads the kept values")

    problems = copy:applyOverrides({ title = { size = "huge" }, gone = { size = 1 } })
    self:check(#problems == 2, "applyOverrides reports a bad value and a missing id: " .. table.concat(problems, "; "))
    self:check(copy:findComponent("title").state.text() == "Settings"
        and copy:findComponent("panel").state.padding()[1] == 10,
        "and drops the overrides it had before")

    local twice = UICore.View { name = "ComponentStateTestTwice" }
    twice:addContent(UIComponent.Text { id = "same", text = "a" })
    twice:addContent(UIComponent.Text { id = "same", text = "b" })
    problems = twice:applyOverrides({})
    self:check(#problems == 1 and problems[1]:find("same"), "an id used twice is reported")
    local _, saved = twice:getOverrides()
    self:check(#saved == 1 and saved[1]:find("same"), "and getOverrides reports it before anything is saved")

    local windows = UICore.View { name = "ComponentStateTestWindows" }
    windows:addContent(UIComponent.Text { id = "first", text = "a" })
    windows:addWindowToView(UIComponent.Text { id = "window", text = "b" })
    self:check(windows:findComponent("first") and windows:findComponent("window"),
        "a window added after a component leaves that component in the view")
end

function ComponentStateTest:onInit()
    self.passed, self.failed = 0, 0
    self:reading()
    self:overrides()
    self:declarations()
    self:views()
    Log.Info("ComponentStateTest: %d checks passed, %d failed", self.passed, self.failed)
    self:quit(self.failed == 0 and Core.ExitCode.Success or Core.ExitCode.Failure)
end

return ComponentStateTest
