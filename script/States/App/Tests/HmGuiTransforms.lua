--- HmGui widgets rotated and tilted (Gui:setRotation, Gui:setTilt,
--- Gui:setTransformOrigin, Gui:setPerspective): the same panel upright and
--- turned each way, a turn inside a tilt, and one that spins. A panel under the
--- mouse lights up, found where it is drawn. Layout doesn't follow a turn:
--- every panel keeps its slot in the grid.
--- Run: `./bin/ltr.exe HmGuiTransforms` (capture with LTHEORY_CAPTURE).
local Test = require('States.Application')

function Test:getTitle() return 'HmGui Transforms' end

local white = Color(1.0, 1.0, 1.0, 1.0)
local dim = Color(0.6, 0.65, 0.7, 1.0)
local cyan = Color(0.20, 0.90, 1.00, 1.0)
local blue = Color(0.10, 0.60, 1.00, 1.0)
local panelColor = Color(0.06, 0.10, 0.16, 1.0)
local hoverColor = Color(0.10, 0.30, 0.50, 1.0)
local backdrop = Color(0.02, 0.025, 0.04, 1.0)

local PANEL_W, PANEL_H = 240, 130

function Test:onInit()
    self.font = Cache.Font('Unageo-Medium', 16)
    self.small = Cache.Font('Unageo-Medium', 12)
    self.titleFont = Cache.Font('Exo2Bold', 22)
    self.frame = 0
end

function Test:onInput() end

--- The panel: a framed box with a ring, a line and two lines of text, lit
--- while the mouse is over it.
function Test:panel(title, detail)
    Gui:beginStackContainer()
    Gui:setFixedSize(PANEL_W, PANEL_H)
    Gui:setBorderWidth(1)
    Gui:setBorderColor(cyan)
    Gui:setBackgroundColor(Gui:isMouseOver(FocusType.Mouse) and hoverColor or panelColor)
    Gui:setOpacity(1.0)
    Gui:ring(blue, true)
    Gui:setFixedSize(70, 70)
    Gui:setAlignment(AlignHorizontal.Right, AlignVertical.Center)
    Gui:setMargin(14, 0)
    Gui:line(cyan, 0.05, 0.85, 0.6, 0.85, true)
    Gui:setPercentSize(100, 100)
    Gui:beginVerticalContainer()
    Gui:setAlignment(AlignHorizontal.Left, AlignVertical.Top)
    Gui:setPadding(14, 14)
    Gui:setSpacing(4)
    Gui:text(title, self.font, white)
    Gui:text(detail, self.small, dim)
    Gui:endContainer()
    Gui:endContainer()
end

--- A slot of the grid with a caption under it; `turn` turns the panel
--- (Gui:set* calls on the last widget).
function Test:slot(caption, title, detail, turn)
    Gui:beginVerticalContainer()
    Gui:setClipping(false)
    Gui:setSpacing(10)
    self:panel(title, detail)
    if turn then turn() end
    Gui:text(caption, self.small, dim)
    Gui:setHorizontalAlignment(AlignHorizontal.Center)
    Gui:endContainer()
end

function Test:row(slots)
    Gui:beginHorizontalContainer()
    Gui:setClipping(false)
    Gui:setSpacing(60)
    for _, s in ipairs(slots) do self:slot(unpack(s)) end
    Gui:endContainer()
end

function Test:buildGui()
    self.frame = self.frame + 1
    Gui:beginGui(self.resX, self.resY)

    Gui:beginVerticalContainer()
    Gui:setClipping(false)
    Gui:setPadding(60, 30)
    Gui:setSpacing(56)

    Gui:text('HmGui transforms', self.titleFont, white)

    self:row({
        { 'upright', 'Speed 167 m/s', 'the panel as laid out' },
        { 'rotate 15', 'Speed 167 m/s', 'clockwise round its middle', function() Gui:setRotation(15) end },
        { 'rotate -90 round its bottom left', 'Speed 167 m/s', 'origin 0, ' .. PANEL_H,
            function()
                Gui:setRotation(-90)
                Gui:setTransformOrigin(0, PANEL_H)
            end },
    })
    self:row({
        { 'tilt back 45', 'Speed 167 m/s', 'top away from you', function() Gui:setTilt(45, 0) end },
        { 'turn in 40', 'Speed 167 m/s', 'right side away', function() Gui:setTilt(0, 40) end },
        { 'turn -40, perspective 500', 'Speed 167 m/s', 'a nearer eye',
            function()
                Gui:setTilt(0, -40)
                Gui:setPerspective(500)
            end },
    })

    -- A rotated panel inside a tilted container, and one that spins.
    Gui:beginHorizontalContainer()
    Gui:setClipping(false)
    Gui:setSpacing(60)
    Gui:beginStackContainer()
    Gui:setClipping(false)
    Gui:setFixedSize(PANEL_W + 60, PANEL_H + 60)
    Gui:setBorderWidth(1)
    Gui:setBorderColor(dim)
    self:panel('Inner panel', 'rotate 10 in a tilt of 30')
    Gui:setAlignment(AlignHorizontal.Center, AlignVertical.Center)
    Gui:setRotation(10)
    Gui:endContainer()
    Gui:setTilt(30, 20)
    self:slot('spinning (by frame)', 'Speed 167 m/s', 'a quarter turn every 90 frames',
        function() Gui:setRotation(self.frame % 360) end)
    Gui:endContainer()

    Gui:endContainer()
    Gui:endGui()
end

-- Built and drawn from the render event.
function Test:onRender()
    self:buildGui()
    self:immediateUI(function()
        Imm.Rect(0, 0, self.resX, self.resY, backdrop)
        Gui:draw()
    end)
end

return Test
