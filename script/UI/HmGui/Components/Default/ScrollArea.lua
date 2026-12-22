local ComponentFactory = require("UI.HmGui.UICore.ComponentFactory")
local C = require("UI.HmGui.Styles.EdgeStyle").color

---@class UIComponentScrollAreaFactory
---@overload fun(args: UIComponentScrollAreaConstructor): UIComponentScrollArea
local ScrollArea = setmetatable({}, ComponentFactory.meta)
ScrollArea.__index = ScrollArea

---@class UIComponentScrollArea: UIComponent
---@field scrollbarActivationTime TimeStamp|nil when the scrollbars were last woken (scrolled or moused)
---@field visible boolean
---@field scrollDirection ScrollDirection|nil
---@field showHScroolbar boolean|true
---@field showVScroolbar boolean|true
---@field scroolbarFading boolean|true
---@field scrollScale number|20
---@field scrollbarVisibilityStableTimeMs number|400
---@field scrollbarVisibilityFadeTimeMs number|200
---@field scrollbarSize number|4
---@field scrollbarBackgroundColor Color|Color(0.3, 0.3, 0.3, 0.3)
---@field scrollbarKnobColor Color|Color(0.1, 0.1, 0.1, 0.5)
---@field align UIAlign
---@field childrenAlign UIAlign
---@field width number
---@field height number
---@field size ResponsiveSize -- if size is defined it will overwrite width, height
---@field padding { [1]: number, [2]: number }
---@field margin { [1]: number, [2]: number }
---@field borderWidth number
---@field borderColor Color
---@field layoutType GuiLayoutType
---@field color UIComponentButtonColors
---@field render fun(self: UIComponentScrollArea)
---@field contents UIComponent[]
---@field showContainer boolean

---@class UIComponentScrollAreaConstructor
---@field visible? boolean|(fun(): boolean)
---@field scrollDirection? ScrollDirection|(fun(): ScrollDirection)
---@field showHScrollbar? boolean|(fun(): boolean)
---@field showVScrollbar? boolean|(fun(): boolean)
---@field scrollbarFading? boolean|(fun(): boolean) false keeps the scrollbars shown
---@field scrollScale? number|(fun(): number)
---@field scrollbarVisibilityStableTimeMs? number|(fun(): number)
---@field scrollbarVisibilityFadeTimeMs? number|(fun(): number)
---@field scrollbarSize? number|(fun(): number)
---@field scrollbarBackgroundColor? Color|(fun(): Color)
---@field scrollbarKnobColor? Color|(fun(): Color)
---@field align? UIAlign|(fun(): UIAlign)
---@field childrenAlign? UIAlign|(fun(): UIAlign)
---@field width? number|(fun(): number)
---@field height? number|(fun(): number)
---@field size? UISize|(fun(): UISize) -- if size is defined it will overwrite width, height
---@field padding? { [1]: number, [2]: number }|(fun(): { [1]: number, [2]: number })
---@field margin? { [1]: number, [2]: number }|(fun(): { [1]: number, [2]: number })
---@field borderWidth? number|(fun(): number)
---@field borderColor? Color|(fun(): Color)
---@field layoutType? GuiLayoutType|(fun(): GuiLayoutType)
---@field color? UIComponentButtonColors
---@field contents UIComponent[]|(fun(): UIComponent[])
---@field showContainer? boolean|(fun(): boolean)

---@class UIComponentScrollAreaColors
---@field background Color|nil

---@param a number
---@param b number
---@param t number
---@return number
local function lerp(a, b, t) return a * (1 - t) + b * t end

---returns a scroll area object
---@param args UIComponentScrollAreaConstructor
---@return UIComponentScrollArea
function ScrollArea.new(_, args)
    assert(args, "ScrollArea needs its arguments")

    ---@class UIComponentScrollArea
    local newScrollArea = {
        scrollbarActivationTime = nil,
    }

    newScrollArea.state = UICore.ComponentState {
        visible = args.visible,
        scrollDirection = args.scrollDirection or Enums.UI.ScrollDirection.Both,
        showHScrollbar = args.showHScrollbar or true,
        showVScrollbar = args.showVScrollbar or true,
        scrollbarFading = args.scrollbarFading ~= false, -- `false` keeps the scrollbar shown
        scrollScale = args.scrollScale or 20,
        scrollbarVisibilityStableTimeMs = args.scrollbarVisibilityStableTimeMs or 400,
        scrollbarVisibilityFadeTimeMs = args.scrollbarVisibilityFadeTimeMs or 200,
        scrollbarSize = args.scrollbarSize or 4,
        scrollbarBackgroundColor = args.scrollbarBackgroundColor or C.track,
        scrollbarKnobColor = args.scrollbarKnobColor or C.value,
        align = args.align or { AlignHorizontal.Default, AlignVertical.Default },
        childrenAlign = args.childrenAlign or { AlignHorizontal.Default, AlignVertical.Default },
        padding = args.padding,
        margin = args.margin,
        borderWidth = args.borderWidth or 0,
        borderColor = args.borderColor or C.edge,
        width = args.width,
        height = args.height,
        size = args.size,
        layoutType = args.layoutType or GuiLayoutType.Vertical,
        contents = args.contents,
        color = {
            background = args.color and args.color.background
        },
        showContainer = args.showContainer or function() return GameState.debug.metricsEnabled end,
        showContainerColor = Color((math.random() + math.random(50, 99)) / 100, (math.random() + math.random(50, 99)) / 100, (math.random() + math.random(50, 99)) / 100, .4)
    }

    newScrollArea.render = function(self)
        if not self.state.visible() then
            return
        end

        -- external container
        Gui:beginStackContainer()

        if self.state.color().background then
            Gui:setBackgroundColor(self.state.color().background)
        end

        if self.state.borderWidth() > 0 then
            Gui:setBorderWidth(self.state.borderWidth())
            Gui:setBorderColor(self.state.borderColor())
        elseif self.state.showContainer() then
            Gui:setBorderColor(self.state.showContainerColor())
            Gui:setBorderWidth(1)
        end

        Gui:setAlignment(self.state.align()[1], self.state.align()[2])
        Gui:setChildrenAlignment(self.state.childrenAlign()[1], self.state.childrenAlign()[2])

        if self.state.size then
            local size = self.state.size()
            Gui:setFixedSize(size.x, size.y)
        else
            if self.state.width then Gui:setFixedWidth(self.state.width()) end
            if self.state.height then Gui:setFixedHeight(self.state.height()) end
        end

        if self.state.padding then Gui:setPadding(self.state.padding()[1], self.state.padding()[2]) end
        if self.state.margin then Gui:setMargin(self.state.margin()[1], self.state.margin()[2]) end

        -- internal 'scrollable' container
        Gui:beginContainer(self.state.layoutType())
        Gui:setAlignment(AlignHorizontal.Stretch, AlignVertical.Stretch)

        ---@type (UIComponent|UILayout|fun(): (UIComponent|UILayout))[]
        local contents = self.state.contents()
        if #contents > 1 then
            for _, component in ipairs(contents) do
                if type(component) == "function" then
                    component = component() -- dynamic components
                end
                component:render()
            end
        elseif #contents == 1 then
            local component = contents[1]

            if not component then
                return
            end

            if type(component) == "function" then
                component = component() -- dynamic components
            end
            component:render()
        end -- this allows scroll areas without any content

        -- recalculate container offset
        local innerSize = Gui:containerSize()
        local innerMinSize = Gui:containerMinSize()

        local maxScroll = Vec2f(math.max(0, innerMinSize.x - innerSize.x), math.max(0, innerMinSize.y - innerSize.y))

        -- store offset of the inner container
        local innerOffset = Gui:updateContainerOffset(maxScroll)

        Gui:endContainer() -- internal container

        -- the sizes above are screen pixels; sizes set inside are design pixels
        local scale = Gui:containerScale()

        local hScroll = self.state.showHScrollbar and (self.state.scrollDirection ~= Enums.UI.ScrollDirection.Vertical)
        local vScroll = self.state.showVScrollbar and (self.state.scrollDirection ~= Enums.UI.ScrollDirection.Horizontal)

        if hScroll or vScroll then
            local isMouseOver = Gui:isMouseOver(FocusType.Scroll)
            local scroll = Input:mouse():scroll()

            -- swap scroll values for horizontal scrolling
            if Input:keyboard():isDown(KeyboardButton.ShiftLeft) then
                scroll = Vec2f(scroll.y, scroll.x)
            end

            local fadeScale = 1
            if self.state.scrollbarFading() then
                local mouseDelata = Input:mouse():delta()
                if isMouseOver and
                    (math.abs(scroll.x) > 0.3 or math.abs(scroll.y) > 0.3 or
                        math.abs(mouseDelata.x) > 0.5 or math.abs(mouseDelata.y) > 0.5)
                then
                    self.scrollbarActivationTime = Meridian.lastUpdate
                elseif self.scrollbarActivationTime then
                    local elapsedTime = self.scrollbarActivationTime:getDifference(Meridian.lastUpdate) * 1000

                    ---@type number
                    local stableMs = self.state.scrollbarVisibilityStableTimeMs()
                    ---@type number
                    local fadeMs = self.state.scrollbarVisibilityFadeTimeMs()
                    if elapsedTime <= stableMs then
                        fadeScale = 1
                    elseif elapsedTime <= stableMs + fadeMs then
                        fadeScale = 1 - (elapsedTime - stableMs) / fadeMs
                    else
                        fadeScale = 0
                    end
                else
                    fadeScale = 0
                end
            end

            if isMouseOver then
                Gui:updateElementOffset(scroll:scale(self.state.scrollScale()) --[[@as Vec2f]])
            end

            if fadeScale > 0 then
                local sbSize = self.state.scrollbarSize()
                local sbBackgroundColor = self.state.scrollbarBackgroundColor():clone()
                sbBackgroundColor.a = sbBackgroundColor.a * fadeScale
                local sbKnobColor = self.state.scrollbarKnobColor():clone()
                sbKnobColor.a = sbKnobColor.a * fadeScale

                if hScroll and maxScroll.x > 0 then
                    Gui:beginHorizontalContainer()
                    Gui:setAlignment(AlignHorizontal.Stretch, AlignVertical.Bottom)

                    local knobSize = innerSize.x * (innerSize.x / innerMinSize.x) / scale;
                    local knobPos = lerp(0, (innerSize.x / scale - knobSize), (innerOffset.x / maxScroll.x));

                    Gui:rect();
                    Gui:setFixedSize(knobPos, sbSize);
                    Gui:setBackgroundColor(sbBackgroundColor);

                    Gui:rect();
                    Gui:setFixedSize(knobSize, sbSize);
                    Gui:setBackgroundColor(sbKnobColor);

                    Gui:rect();
                    Gui:setFixedHeight(sbSize);
                    Gui:setHorizontalAlignment(AlignHorizontal.Stretch);
                    Gui:setBackgroundColor(sbBackgroundColor);

                    Gui:endContainer()
                end

                if vScroll and maxScroll.y > 0 then
                    Gui:beginVerticalContainer()
                    Gui:setAlignment(AlignHorizontal.Right, AlignVertical.Stretch)

                    local knobSize = innerSize.y * (innerSize.y / innerMinSize.y) / scale;
                    local knobPos = lerp(0, (innerSize.y / scale - knobSize), (innerOffset.y / maxScroll.y));

                    Gui:rect();
                    Gui:setFixedSize(sbSize, knobPos);
                    Gui:setBackgroundColor(sbBackgroundColor);

                    Gui:rect();
                    Gui:setFixedSize(sbSize, knobSize);
                    Gui:setBackgroundColor(sbKnobColor);

                    Gui:rect();
                    Gui:setFixedWidth(sbSize);
                    Gui:setVerticalAlignment(AlignVertical.Stretch);
                    Gui:setBackgroundColor(sbBackgroundColor);

                    Gui:endContainer()
                end
            end
        end

        Gui:endContainer() -- external container
    end

    return newScrollArea
end

-- Add to global UIComponent table
UIComponent.ScrollArea = ScrollArea

return ScrollArea
