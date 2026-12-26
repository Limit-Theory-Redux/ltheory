-- The red banner across the top of the window that tells a developer of an error the game goes on with: a shader
-- that doesn't compile (`ShaderErrorOverlay`), a script that doesn't load (`ReloadOverlay`).
local DrawEx = require('UI.DrawEx')

local ErrorBanner = {}

local FONT = 'Unageo-Medium'
local PADDING, MARGIN, BORDER, LINE = 12, 10, 3, 18
local HEIGHT = LINE * 3 + PADDING * 2
local MAX_CHARS = 100

local BACKGROUND = Color(0.4, 0.08, 0.08, 1.0)
local FRAME = Color(1.0, 0.3, 0.3, 1.0)

---Draws the banner. The backbuffer must be open (`Application:immediateUI`).
---@param header string
---@param message string only its first line shows
---@param hint string what to do about it
---@param slot integer|nil 0 for the topmost place, 1 for the one below it, ...
function ErrorBanner.draw(header, message, hint, slot)
    local line = message:match("^[^\n]+") or message
    if #line > MAX_CHARS then line = line:sub(1, MAX_CHARS - 3) .. "..." end

    local width = Window:size().x - MARGIN * 2
    local x, y = MARGIN, MARGIN + (slot or 0) * (HEIGHT + MARGIN)
    DrawEx.Panel(x, y, width, HEIGHT, BACKGROUND, 1.0)
    DrawEx.SimpleRect(x, y, width, BORDER, FRAME)
    DrawEx.SimpleRect(x, y + HEIGHT - BORDER, width, BORDER, FRAME)
    DrawEx.SimpleRect(x, y, BORDER, HEIGHT, FRAME)
    DrawEx.SimpleRect(x + width - BORDER, y, BORDER, HEIGHT, FRAME)

    local textX, textY = x + PADDING + BORDER, y + PADDING + BORDER
    DrawEx.TextAlpha(FONT, header, 14, textX, textY, width, LINE, 1, 1, 1, 1, 0, 0.5)
    DrawEx.TextAlpha(FONT, line, 12, textX, textY + LINE, width - PADDING * 2, LINE, 1, 1, 0.7, 1, 0, 0.5)
    DrawEx.TextAlpha(FONT, hint, 11, textX, textY + LINE * 2, width - PADDING * 2, LINE, 0.7, 0.7, 0.7, 1, 0, 0.5)
end

return ErrorBanner
