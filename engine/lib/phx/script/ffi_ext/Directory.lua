local libphx = require('libphx').lib

---@param t Directory
---@param _mt FfiMetatable<Directory>
function onDef_Directory(t, _mt)
    ---@param path string
    ---@param root string
    ---@param fn fun(root: string, filename: string, fullpath: string)
    ---@param recurse? boolean
    local function walkDirectory(path, root, fn, recurse)
        local dir = t.Open(path)
        if dir == nil then return end

        ---@type { path: string, root: string }[]
        local subdirs = {}
        while true do
            local name = dir:getNext()
            if name == nil then break end
            name = ffi.string(name)
            local fullpath = format('%s/%s', path, name)
            if File.IsDir(fullpath) then
                local subRoot = #root > 0 and (root .. '/' .. name) or name
                subdirs[#subdirs + 1] = { path = fullpath, root = subRoot }
            else
                fn(root, name, fullpath)
            end
        end
        dir:close()

        if recurse then
            for i = 1, #subdirs do
                local subdir = subdirs[i]
                walkDirectory(subdir.path, subdir.root, fn)
            end
        end
    end

    -- Collects all files in a directory tree for which the given filter function
    -- returns true. The filter is called with arguments filterFn(root, filename,
    -- fullpath). Note that files are returned as full (relative) paths.
    ---@param path string
    ---@param filterFn fun(root: string, filename: string, fullpath: string): boolean
    ---@param recurse? boolean
    ---@return List
    t.Filter = function(path, filterFn, recurse)
        recurse = recurse or true
        local elems = List()
        t.Foreach(path, function(root, filename, fullpath)
            if filterFn(root, filename, fullpath) then elems:add(fullpath) end
        end, recurse)
        return elems
    end

    -- Visit each file in the directory tree, calling fn(root, filename, fullpath)
    -- for each file found
    ---@param path string
    ---@param fn fun(root: string, filename: string, fullpath: string)
    ---@param recurse? boolean
    t.ForEach = function(path, fn, recurse)
        recurse = recurse or true
        if path:sub(#path, #path) == '/' then path = path:sub(1, #path - 1) end
        walkDirectory(path, '', fn, recurse)
    end

    -- Return a List of all elements in the given directory
    ---@param path string
    ---@return List
    t.List = function(path)
        local dir = t.Open(path)
        if dir == nil then error('Failed to open directory at ' .. path) end
        local elems = List()
        while true do
            local elem = dir:getNext()
            if elem == nil then break end
            elems:add(ffi.string(elem))
        end
        dir:close()
        return elems
    end

    ---@param org string
    ---@param app string
    ---@return string
    t.GetPrefPath = function(org, app)
        ---@type ffi.cdata*
        local path = libphx.Directory_GetPrefPath(org, app)
        return (tostring(path):gsub('"', ''))
    end
end
