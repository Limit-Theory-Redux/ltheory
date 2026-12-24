--[[
    Log required for "RequireAll", but shouldn't be in global space
]]

---@class (exact) GeneratedTypeLoader
---@field declareType fun(): integer, string
---@field defineType? fun()

---@alias ModuleValue ModuleTable|GeneratedTypeLoader|ClassDef|fun(...): ...|string|number|boolean|ffi.cdata*
---@alias ModuleTable table<string, ModuleValue>

---@type table<string, ModuleTable>
local requireAllCache = {}

--- Load Lua modules from the path recursively.
---@overload fun(path: 'Render'): RenderNamespace
---@overload fun(path: 'Core.Structures'): CoreStructNamespace
---@overload fun(path: 'Core.Util'): CoreUtilNamespace
---@overload fun(path: 'UI'): UINamespace
---@param path string
---@return ModuleTable
function requireAll(path)
    -- NOTE : It may be more idiomatic to use package.searchers to handle this
    if requireAllCache[path] then return requireAllCache[path] end

    return collectAllLuaFiles(path,
        function(_fileName, filePath) return require(filePath) end,
        function(p, results) requireAllCache[p] = results end)
end

--- Loads generated Lua modules from the path recursively. Calls `declareType` function of each module loader.
---@param path string
---@return ModuleTable results path to subfolder or module loader table
---@return table<string, GeneratedTypeLoader>? genFiles Lua file path to loader table, used for later calling of `defineType` functions
---@return string[]? opaques array of opaque type names
---@return string[]? structs array of struct/transparent type names
function requireAllGenerated(path)
    -- NOTE : It may be more idiomatic to use package.searchers to handle this
    if requireAllCache[path] then return requireAllCache[path] end

    ---@type table<string, GeneratedTypeLoader>
    local genFiles = {}
    ---@type string[]
    local opaques = {}
    ---@type string[]
    local structs = {}

    local results = collectAllLuaFiles(path,
        function(fileName, filePath)
            ---@type GeneratedTypeLoader
            local loader = require(filePath)

            -- Load type declarations
            local typeId, typeName = loader.declareType()

            if typeId == 1 then
                table.insert(opaques, typeName)
            elseif typeId == 2 then
                table.insert(structs, typeName)
            end

            genFiles[fileName] = loader

            return loader
        end,
        function(p, r) requireAllCache[p] = r end)

    return results, genFiles, opaques, structs
end

-- Recursive walk through folders and Lua files.
-- Parameters:
-- @path - starting path
-- @processFile(fileName, filePath) - function to apply to each found Lua file
-- @processResults(path, results) - function to apply to each folder results
-- Returns:
-- @results - folder's hierarchical results
---@param path string
---@param processFile fun(fileName: string, filePath: string): ModuleValue
---@param processResults fun(path: string, results: ModuleTable)
---@return ModuleTable
function collectAllLuaFiles(path, processFile, processResults)
    local pathWithSlashes = path:gsub('%.', '/')

    ---@type string|nil
    local dir
    ---@type string[]
    local templates = string.split(package.path, ';')
    for i = 1, #templates do
        ---@type string
        local maybeDir = templates[i]
        if maybeDir ~= '' then
            maybeDir = string.gsub(maybeDir, '[^/\\]*%?[^/\\]*$', '')
            maybeDir = string.gsub(maybeDir, '%?', pathWithSlashes)
            maybeDir = maybeDir .. pathWithSlashes .. '/'
            if io.exists(maybeDir) and io.isdir(maybeDir) then
                dir = maybeDir
                break
            end
        end
    end
    if not dir then
        print('Failed to open directory', path)
        return {}
    end

    ---@type ModuleTable
    local results = {}
    local files, dirs = io.listdirex(dir)
    for i = 1, #dirs do
        local dirName = dirs[i]
        results[dirName] = collectAllLuaFiles(path .. '.' .. dirName, processFile, processResults)
    end

    for i = 1, #files do
        local fileName = files[i]
        if fileName:sub(-4) == ".lua" then
            fileName = fileName:gsub('%..*$', '')
            if fileName:len() > 0 then
                results[fileName] = processFile(fileName, path .. '.' .. fileName)
            end
        end
    end

    processResults(path, results)
    return results
end
