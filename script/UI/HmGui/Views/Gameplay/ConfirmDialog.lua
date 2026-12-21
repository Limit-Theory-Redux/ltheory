local UIMouse = require("Input.UIMouse")
local Motion = require("UI.HmGui.Components.Motion")
local E = require("UI.HmGui.Styles.EdgeStyle")
local C = E.color

-- A question in the middle of the screen with two answers: whatever the game
-- has put in Meridian.confirmation ({ title, lines, confirm,
-- cancel }), answered through Meridian:answerConfirmation: the warning
-- before an attack turns a faction hostile (Meridian:askHostilityConfirmation)
-- and before any other action does (Meridian:confirmStandingCost).
--
-- Drawn last in the in-game view (InGame.lua), over the overview, and in the
-- station (Station.lua). While it
-- is up the game frees the cursor and the mouse does not steer
-- (Meridian:updateOverview), and it is modal: it holds the mouse
-- wherever the cursor is (UIMouse.overPanel), and nothing under it takes a
-- click. It is not answered by keys: a stray Enter in a fight should not
-- start a war.

local ConfirmDialog = {}

local WHITE = C.white
local GREY = C.sub
local WARN = C.hostile
local DIALOG_BG = E.alpha(C.bgSolid, 0.78) -- over the blurred scene
local DIALOG_BORDER = E.alpha(C.hostile, 0.70)
local BUTTON_BG = C.panel
local BUTTON_HI = E.alpha(C.teal, 0.35)
local CONFIRM_HI = E.alpha(C.error, 0.45)
local CONFIRM_BORDER = E.alpha(C.error, 0.65)
local SCREEN_DIM = E.alpha(C.scrim, 0.50)

local WIDTH = 520
local INNER_WIDTH = WIDTH - 40

--- A button; returns whether it was clicked this frame.
---@param label string
---@param highlight Color
---@param borderIdle Color
---@param borderHover Color
---@return boolean
local function button(label, highlight, borderIdle, borderHover)
    Gui:beginStackContainer()
    Gui:setFixedSize(200, 34)
    local hover = Gui:isMouseOver(FocusType.Mouse)
    Gui:setBackgroundColor(hover and highlight or BUTTON_BG)
    Gui:setBorderWidth(1)
    Gui:setBorderColor(hover and borderHover or borderIdle)
    Gui:text(label, E.font(16, "medium"), WHITE)
    Gui:setAlignment(AlignHorizontal.Center, AlignVertical.Center)
    Gui:endContainer()
    return hover and Input:mouse():isPressed(MouseControl.Left)
end

function ConfirmDialog.render()
    local game = Meridian
    if not (game and game.confirmationShowing and game:confirmationShowing()) then return end
    local question = game.confirmation

    local s = E.hudScale()
    local answer = nil

    -- Its own layer, so it sits over the HUD and the overview alike. The
    -- screen-filling container under it asks for the mouse too, so a click
    -- anywhere but its buttons lands on nothing: the overview's rows, the
    -- cameras and the fire button all wait for the answer.
    Gui:beginLayer()
    Gui:beginStackContainer()
    Gui:setScale(s)
    Gui:setAlignment(AlignHorizontal.Stretch, AlignVertical.Stretch)
    Gui:setChildrenAlignment(AlignHorizontal.Center, AlignVertical.Center)
    Gui:isMouseOver(FocusType.Mouse)
    Gui:setBackgroundColor(SCREEN_DIM)
    Gui:setAlpha(Motion.appear("confirmDialog"))

    Gui:beginVerticalContainer()
    Gui:setFixedWidth(WIDTH)
    Gui:setBackgroundColor(DIALOG_BG)
    Gui:setBackdropBlur(1)
    Gui:setBorderWidth(2)
    Gui:setBorderColor(DIALOG_BORDER)
    Gui:setPadding(20, 16)
    Gui:setSpacing(6)
    Gui:setChildrenAlignment(AlignHorizontal.Left, AlignVertical.Top)

    E.para(question.title or "Are you sure?", E.font(22, "bold"), WARN, INNER_WIDTH)
    for _, line in ipairs(question.lines or {}) do
        if line == "" then
            E.gap(1, 8)
        else
            E.para(line, E.font(14, "medium"), GREY, INNER_WIDTH)
        end
    end

    Gui:beginHorizontalContainer()
    Gui:setFixedWidth(INNER_WIDTH)
    Gui:setChildrenAlignment(AlignHorizontal.Center, AlignVertical.Center)
    Gui:setSpacing(16)
    Gui:setMarginTop(10)
    if button(question.cancel or "Cancel", BUTTON_HI, C.edge, C.teal) then answer = false end
    if button(question.confirm or "Confirm", CONFIRM_HI, CONFIRM_BORDER, C.error) then answer = true end
    Gui:endContainer()

    Gui:endContainer()
    Gui:endContainer()
    Gui:endLayer()

    -- Modal: the mouse is the dialog's wherever it is
    UIMouse.claim()

    if answer ~= nil then game:answerConfirmation(answer) end
end

return ConfirmDialog
