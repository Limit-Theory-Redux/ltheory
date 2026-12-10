-- AUTO GENERATED. DO NOT MODIFY!
---@meta

-- List of payloads of any types, in order.
---@class PayloadArray
PayloadArray = {}

---@return PayloadArray
function PayloadArray.Create() end

-- Returns number of elements in the array.
---@return integer
function PayloadArray:len() end

-- Checks if array is empty.
---@return boolean
function PayloadArray:isEmpty() end

-- Returns payload at position 'index' (from 0).
-- Returns `None`/`nil` if index is not less than the number of elements in the array.
---@param index integer
---@return Payload?
function PayloadArray:get(index) end

-- Add new element at the end of the array.
---@param value Payload
function PayloadArray:add(value) end
