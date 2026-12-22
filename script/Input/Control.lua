local Control = {}

---@param key integer
---@return ControlBind
function Control.Single(key)
    return { type = Enums.ControlType.Single, key = key }
end

---@param ... integer|ControlBind
---@return ControlBind
function Control.Combo(...)
    return { type = Enums.ControlType.Combo, keys = { ... } }
end

---@param positive integer
---@param negative integer
---@return ControlBind
function Control.Pair(positive, negative)
    return { type = Enums.ControlType.Pair, positive = positive, negative = negative }
end

---@param button integer
---@return ControlBind
function Control.GamepadAxis(button)
    local bind = {
        type = Enums.ControlType.GamepadAxis,
        button = button,
        mult = 1.0,
        bias = 0.0,
        expn = 1.0,
    }
    
    function bind:invert()
        self.mult = -self.mult
        return self
    end
    
    ---@param value number
    ---@return ControlBind
    function bind:setMult(value)
        self.mult = value
        return self
    end
    
    ---@param value number
    ---@return ControlBind
    function bind:setBias(value)
        self.bias = value
        return self
    end
    
    ---@param value number
    ---@return ControlBind
    function bind:setExpn(value)
        self.expn = value
        return self
    end
    
    return bind
end

---@return ControlBind
function Control.MouseX()
    local bind = { type = Enums.ControlType.MouseX, mult = 1.0 }
    function bind:invert() self.mult = -self.mult; return self end
    ---@param value number
    ---@return ControlBind
    function bind:setMult(value) self.mult = value; return self end
    return bind
end

---@return ControlBind
function Control.MouseY()
    local bind = { type = Enums.ControlType.MouseY, mult = 1.0 }
    function bind:invert() self.mult = -self.mult; return self end
    ---@param value number
    ---@return ControlBind
    function bind:setMult(value) self.mult = value; return self end
    return bind
end

---@return ControlBind
function Control.MouseDX()
    local bind = { type = Enums.ControlType.MouseDX, mult = 1.0 }
    function bind:invert() self.mult = -self.mult; return self end
    ---@param value number
    ---@return ControlBind
    function bind:setMult(value) self.mult = value; return self end
    return bind
end

---@return ControlBind
function Control.MouseDY()
    local bind = { type = Enums.ControlType.MouseDY, mult = 1.0 }
    function bind:invert() self.mult = -self.mult; return self end
    ---@param value number
    ---@return ControlBind
    function bind:setMult(value) self.mult = value; return self end
    return bind
end

---@return ControlBind
function Control.MouseWheel()
    local bind = { type = Enums.ControlType.MouseWheel, mult = 1.0 }
    function bind:invert() self.mult = -self.mult; return self end
    ---@param value number
    ---@return ControlBind
    function bind:setMult(value) self.mult = value; return self end
    return bind
end

return Control