---@class (exact) Cache
---@field Clear fun()
---@field OnShaderReload fun(fn: fun(shader: Shader, changed: table<string, boolean>): table<string, boolean>|nil)
---@field ReloadShader fun(key: string): boolean
---@field ReloadShaders fun(): integer, integer
---@field File fun(path: string): string|nil
---@field Font fun(name: string, size: number): Font
---@field Shader fun(vs: string, fs: string): Shader
---@field GetShader fun(key: string): Shader|nil
---@field GetShaderKeys fun(): string[]
---@field GetShaderInfo fun(key: string): { vsPath: string, fsPath: string }|nil
---@field Texture fun(name: string, filtered?: boolean, srgb?: boolean): Tex2D
---@field ReleaseTexture fun(name: string): boolean
local Cache    = {}

---@type table<string, string>
local files    = {}
---@type table<string, Font>
local fonts    = {}
---@type table<string, Shader>
local shaders  = {}
---@type table<string, Tex2D>
local textures = {}

-- Track shader key -> {vsPath, fsPath} so already-cached shaders (many are
-- loaded eagerly at `require`-time, e.g. via MaterialDefs, before
-- ShaderHotReload:init() runs) can be registered with the watcher later.
---@type table<string, { vsPath: string, fsPath: string }>
local shaderInfo = {}

--- Forget everything cached. Shaders and textures have no `free`: the garbage
--- collector frees each once nothing else uses it.
function Cache.Clear()
    shaders = {}
    shaderInfo = {}
    textures = {}
end

-- Functions called after a shader was reloaded from disk (see Cache.OnShaderReload).
---@type (fun(shader: Shader, changed: table<string, boolean>): table<string, boolean>|nil)[]
local reloadHooks = {}

--- Register `fn(shader, changed)`, called after a cached shader was reloaded
--- successfully. `changed` is the set of uniform block names whose layout
--- (`shader:blockHash`) differs from before (empty when only the code changed);
--- the function returns the set of block names it took care of. Whatever
--- changed and nobody handled is reported: LuaJIT types made from such a block
--- before the reload are stale.
---@param fn fun(shader: Shader, changed: table<string, boolean>): table<string, boolean>|nil
function Cache.OnShaderReload(fn)
    table.insert(reloadHooks, fn)
end

---@param shader Shader
---@return table<string, integer> layout hash by uniform block name
local function blockHashes(shader)
    ---@type table<string, integer>
    local hashes = {}
    for name in ffi.string(shader:blockNames()):gmatch('[^\n]+') do
        hashes[name] = shader:blockHash(name)
    end
    return hashes
end

--- Reload one cached shader (`'vs:fs'`) from disk and let the reload hooks
--- bring everything that was made from it up to date. On a compile error the
--- old shader stays in use and the error is queued for the overlay.
---@param key string
---@return boolean ok
function Cache.ReloadShader(key)
    local shader = shaders[key]
    if not shader then return false end

    local before = blockHashes(shader)
    if not shader:reload() then return false end
    local after = blockHashes(shader)

    ---@type table<string, boolean>
    local changed = {}
    for name, hash in pairs(after) do
        if before[name] ~= hash then changed[name] = true end
    end
    for name in pairs(before) do
        if after[name] == nil then changed[name] = true end
    end

    ---@type table<string, boolean>
    local handled = {}
    for _, hook in ipairs(reloadHooks) do
        local ok, result = pcall(hook, shader, changed)
        if not ok then
            Log.Warn("Shader '%s' reloaded, but a reload hook failed: %s", key, tostring(result))
        elseif result then
            for name in pairs(result) do handled[name] = true end
        end
    end
    for name in pairs(changed) do
        if not handled[name] then
            Log.Warn("Shader '%s': the layout of uniform block <%s> changed; types made from it before the reload are stale",
                key, name)
        end
    end
    return true
end

--- Hot-reload all cached shaders from disk.
--- Returns the number of shaders successfully reloaded.
function Cache.ReloadShaders()
    local count = 0
    local failed = 0
    local keys = Cache.GetShaderKeys()
    for _, key in ipairs(keys) do
        if Cache.ReloadShader(key) then
            count = count + 1
        else
            failed = failed + 1
        end
    end
    Log.Info("Shader hot-reload: %d reloaded, %d failed", count, failed)
    return count, failed
end

---@param path string
---@return string|nil
function Cache.File(path)
    if not File.Exists(path) then return nil end
    if files[path] then return files[path] end
    local f = io.open(path, 'rb')
    if not f then
        Log.Error('Failed to open file <%s> for reading', path)
        return nil
    end
    local self = f:read('*a')
    f:close()
    files[path] = self
    return self
end

-- TODO AB : Figure out proper way to do UI font caching
---@param name string
---@param size number
---@return Font
function Cache.Font(name, size)
    local key = name .. size
    local self = fonts[key]
    if self then return self end
    self = Font.Load(name, size --[[@as integer]])
    fonts[key] = self
    return self
end

---@param vs string
---@param fs string
---@return Shader
function Cache.Shader(vs, fs)
    local key = vs .. ':' .. fs
    local self = shaders[key]
    if self then return self end

    local vsPath = 'vertex/' .. vs
    local fsPath = 'fragment/' .. fs
    self = Shader.Load(vsPath, fsPath)
    shaders[key] = self
    shaderInfo[key] = { vsPath = vsPath, fsPath = fsPath }

    if ShaderWatcher and ShaderWatcher.IsActive() then
        local vsFile = Resource.GetPath(ResourceType.Shader, vsPath)
        local fsFile = Resource.GetPath(ResourceType.Shader, fsPath)
        ShaderWatcher.Register(key, vsFile, fsFile)
    end

    return self
end

--- Look up an already-cached shader by its canonical `vs:fs` key.
--- Used by ShaderHotReload to reload the exact Shader object in place.
---@param key string
---@return Shader|nil
function Cache.GetShader(key)
    return shaders[key]
end

--- All currently-cached shader keys ('vs:fs').
--- Used by ShaderHotReload to catch up shaders that were cached before the
--- watcher was initialized.
---@return string[]
function Cache.GetShaderKeys()
    ---@type string[]
    local keys = {}
    for key in pairs(shaders) do
        table.insert(keys, key)
    end
    return keys
end

--- {vsPath, fsPath} for a cached shader key, or nil.
---@param key string
---@return { vsPath: string, fsPath: string }|nil
function Cache.GetShaderInfo(key)
    return shaderInfo[key]
end

---@param name string
---@param filtered? boolean
---@param srgb? boolean
---@return Tex2D
function Cache.Texture(name, filtered, srgb)
    local key = srgb and (name .. ":srgb") or name
    local self = textures[key]
    if self then return self end
    self = srgb and Tex2D.LoadSrgb(name) or Tex2D.Load(name)
    textures[key] = self
    if filtered then
        -- Mip chain only: the filter and wrap mode belong to the sampler the user binds.
        self:genMipmap()
    end
    return self
end

--- Forget a single cached texture by name; the garbage collector frees it once
--- nothing else uses it.
---@param name string
---@return boolean released
function Cache.ReleaseTexture(name)
    if not textures[name] then return false end
    textures[name] = nil
    return true
end

return Cache
