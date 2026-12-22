-- AUTO GENERATED. DO NOT MODIFY!
---@meta

---@class (exact) ScopeTimers
---@field Create fun(): ScopeTimers
ScopeTimers = {}

---@return ScopeTimers
function ScopeTimers.Create() end

-- How many seconds each report covers (default 1).
---@param seconds number
function ScopeTimers:setWindow(seconds) end

-- Starts timing the scope in `slot`.
---@param slot integer
function ScopeTimers:begin(slot) end

-- Stops the scope begun last (`stop`: `end` is a Lua keyword). Returns false when none was open.
---@return boolean
function ScopeTimers:stop() end

-- Closes the frame. Scopes still open (an error skipped their end) are
-- dropped. Returns true when a new report is ready.
---@return boolean
function ScopeTimers:endFrame() end

-- How many reports there have been.
---@return uint64
function ScopeTimers:getReports() end

-- Frames in the last report.
---@return integer
function ScopeTimers:getFrames() end

-- The mean whole-frame time over the last report, in ms.
---@return number
function ScopeTimers:getFrameMs() end

-- Slots seen so far (the highest slot begun, plus one).
---@return integer
function ScopeTimers:getSlotCount() end

-- The slot's mean time a frame over the last report, in ms.
---@param slot integer
---@return number
function ScopeTimers:getMeanMs(slot) end

-- The slot's worst frame over the last report, in ms.
---@param slot integer
---@return number
function ScopeTimers:getWorstMs(slot) end

-- How many times a frame the slot ran, on average, over the last report.
---@param slot integer
---@return number
function ScopeTimers:getCalls(slot) end
