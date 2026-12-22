-- AUTO GENERATED. DO NOT MODIFY!
---@meta

---@class (exact) Cursor
Cursor = {}

---@return CursorIcon
function Cursor:icon() end

---@param icon CursorIcon
function Cursor:setIcon(icon) end

---@return boolean
function Cursor:isVisible() end

---@param visible boolean
function Cursor:setVisible(visible) end

---@return CursorGrabMode
function Cursor:grabMode() end

---@param grabMode CursorGrabMode
function Cursor:setGrabMode(grabMode) end

---@return boolean
function Cursor:isHitTest() end

---@param hitTest boolean
function Cursor:setHitTest(hitTest) end

-- The custom cursor image shown, or -1 when the icon is shown.
---@return integer
function Cursor:image() end

-- Show a custom cursor image (an id from `Window:addCursorImages`), or
-- the icon again with -1.
---@param image integer
function Cursor:setImage(image) end
