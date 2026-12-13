-- The mods' HUD elements in a view: one component that holds an element of
-- each mod element type that's on (HudMods), made again when one is turned on
-- or off. They follow the HUD profile's mode as the built-in elements do
-- (HudProfile.keep): a mode that doesn't list one hides it.
--
--   local mods = HudModHost.new { scale = HudElement.scale, visible = flightHudVisible }
--   view:addContent(mods)
--   mods:update(HudFeeds, dt, popupTime, feedDt)   -- each frame, as the built-ins update

local HudElement = require("UI.HmGui.Components.Hud.HudElement")
local HudMods = require("UI.HmGui.Components.Hud.HudMods")
local HudProfile = require("UI.HmGui.Components.Hud.HudProfile")

local HudModHost = {}

--- A new host: its elements draw at `scale` (as `HudElement.create` takes it)
--- while `visible`.
---@param args { scale: fun(): number, visible: fun(): boolean }
---@return table component
function HudModHost.new(args)
    local host = { list = {}, made = nil } -- its elements, made at the mods' generation `made`
    host.state = UICore.ComponentState { visible = args.visible }

    --- Its elements: one of each mod element type that's on, by mod and name.
    function host:elements()
        if self.made ~= HudMods.generation() then
            self.list = {}
            for _, entry in ipairs(HudMods.list()) do
                if entry.on then
                    self.list[#self.list + 1] = HudElement.create(entry.id, { scale = args.scale,
                        visible = args.visible })
                end
            end
            self.made = HudMods.generation()
        end
        return self.list
    end

    --- Keeps its elements on the mode in use and moves them on by `dt`
    --- seconds (their popups by `feedDt`, on the feeds' clock).
    ---@param feeds HudFeeds
    ---@param dt number
    ---@param popupTime number
    ---@param feedDt number
    function host:update(feeds, dt, popupTime, feedDt)
        local list = self:elements()
        HudProfile.keep(list)
        for _, element in ipairs(list) do
            element:update(feeds, dt)
            HudElement.presence(element, element.state.show(), feeds, popupTime, feedDt)
        end
    end

    function host:render()
        for _, element in ipairs(self.list or {}) do
            if element.state.visible() then element:render() end
        end
    end
    return host
end

return HudModHost
