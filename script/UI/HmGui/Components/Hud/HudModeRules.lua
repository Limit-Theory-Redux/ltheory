-- The HUD profile's rules at work: each frame they pick the mode from what the
-- HUD feeds hold (see HudRules), and it's put in use. They're on while the
-- profile's `auto` is and it has a rule.
--
-- A mode picked by hand (the quick switcher) holds while the rules are on, as
-- the profile's `pickHolds` says: until the rules would pick another mode
-- than they did when it was picked ("situation"), or until Auto is picked
-- ("auto"). Picking Auto hands the mode back to the rules at once, and
-- deleting the mode picked drops the pick at the next update.
--
--   local rules = HudModeRules.new()
--   if rules:update(HudFeeds) then showName(HudProfile.modeInUse()) end -- each frame
--   rules:pick("scanning")   -- by hand
--   rules:resume()           -- Auto
--
-- The rules' switches don't write hud.toml (they pick again when the game
-- starts). Each time the mode in use changes, by the rules or not, `update`
-- notes the feeds' `mode` event, which rules can read with since(mode).

local HudProfile = require("UI.HmGui.Components.Hud.HudProfile")
local HudRules = require("UI.HmGui.Components.Hud.HudRules")

local HudModeRules = {}

--- Starts `runner` over when `rules` isn't the list its memory is for (edited,
--- a reset, a new preset), and drops its pick by hand when that mode is gone.
local function forgetStale(runner, rules)
    if rules ~= runner.rulesRef then
        if runner.rulesRef then runner:reset() end
        runner.rulesRef = rules
    end
    if runner.manual and not HudProfile.mode(runner.manual.mode) then runner.manual = nil end
end

--- A new runner for HudProfile's rules.
function HudModeRules.new()
    local runner = {
        manual = nil,    -- the pick by hand that holds: { mode, rule = the rules' pick then }
        rulesMode = nil, -- the mode the rules pick, from the last update while they're on
        rule = nil,      -- the place of the rule that picked it (nil: otherwise)
        memory = {},     -- when each rule last held, for its hold
        rulesRef = nil,  -- the rules list the memory is for
        lastMode = nil,  -- the mode in use at the last update
        state = { values = {} },
    }

    --- Whether the rules switch the modes: the profile's switch is on and it
    --- has a rule.
    function runner:on()
        return HudProfile.auto() and #HudProfile.rules() > 0
    end

    --- Whether the rules pick the mode now: they're on and no pick by hand holds.
    function runner:inControl()
        return self:on() and self.manual == nil
    end

    --- The mode picked by hand that holds, or nil.
    function runner:picked()
        return self.manual and self.manual.mode
    end

    --- The mode the rules pick, or nil while they're off or before the first update.
    function runner:rulesPick()
        return self:on() and self.rulesMode or nil
    end

    --- Forgets the rules' memory and any pick by hand.
    function runner:reset()
        self.manual, self.rulesMode, self.rule, self.memory = nil, nil, nil, {}
    end

    --- One frame: runs the rules on `feeds` (see HudFeeds) and puts the mode
    --- they pick in use, unless a pick by hand holds. Returns whether the mode
    --- in use changed here.
    ---@param feeds HudFeeds
    ---@return boolean
    function runner:update(feeds)
        local inUse = HudProfile.modeInUse()
        if self.lastMode and inUse ~= self.lastMode then feeds:note("mode") end
        self.lastMode = inUse

        local rules = HudProfile.rules()
        forgetStale(self, rules)
        if not self:on() then
            self.manual, self.rulesMode, self.rule = nil, nil, nil
            return false
        end
        local state = HudRules.state(feeds, self.state)
        self.rulesMode, self.rule = HudRules.pick(rules, HudProfile.otherwise(), state, HudProfile.conditions(),
            self.memory)
        local manual = self.manual
        if manual and manual.rule == nil then
            manual.rule = self.rulesMode -- picked before the rules had run
        elseif manual and HudProfile.pickHolds() == "situation" and self.rulesMode ~= manual.rule then
            self.manual = nil
        end
        local want = self.manual and self.manual.mode or self.rulesMode
        if want == inUse or not HudProfile.mode(want) then return false end
        HudProfile.useMode(want)
        self.lastMode = want
        feeds:note("mode")
        return true
    end

    --- Puts mode `id` in use by hand; while the rules are on, it holds as the
    --- profile's `pickHolds` says. Returns whether the mode in use changed.
    ---@param id string
    ---@return boolean
    function runner:pick(id)
        if not HudProfile.mode(id) then return false end
        if not self:on() then return HudProfile.setMode(id) end
        self.manual = { mode = id, rule = self.rulesMode }
        return HudProfile.useMode(id)
    end

    --- Goes back to the mode in use before the last switch, as a pick by hand.
    --- Returns whether the mode in use changed.
    ---@return boolean
    function runner:back()
        local id = HudProfile.previousMode()
        return id ~= nil and self:pick(id)
    end

    --- Hands the mode back to the rules (Auto): drops the pick by hand and puts
    --- the rules' mode in use. Returns whether the mode in use changed.
    ---@return boolean
    function runner:resume()
        self.manual = nil
        local id = self:rulesPick()
        return id ~= nil and HudProfile.useMode(id)
    end

    return runner
end

return HudModeRules
