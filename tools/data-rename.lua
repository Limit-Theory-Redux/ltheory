--[[----------------------------------------------------------------------------
  data-rename: carry renamed items and modules through the game.

  Items and modules are named in res/data/items.toml and modules.toml, and
  everything else -- recipes, ores, loot, salvage, zones, module `item`
  fields, the Lua, the docs -- refers to them by that name. Rename one there
  and every other place still says the old name; the game then stops at
  start-up ("names no item ..."). The id is what stays the same, so this
  compares the files with a version in git, id by id, to see what was
  renamed:

      luajit tools/data-rename.lua                 list the renames since the
                                                   last commit (HEAD) and
                                                   where the old names are
      luajit tools/data-rename.lua --since main    ...since another commit
      luajit tools/data-rename.lua --apply         rewrite them to the new
                                                   names, everywhere
      luajit tools/data-rename.lua --check         exit 1 while an old name
                                                   is still used (for CI)

  With --apply, the old names are replaced wherever they stand as whole
  names (not inside a longer name), in res/data, script, tools and doc, and
  the Lua keys made from them (ItemDefs: the name without spaces or marks,
  "Liquid Water" -> LiquidWater) too. An id that was removed is reported,
  not rewritten: what replaces it is for you to say.

  Run it from anywhere in the repository; it needs git.
------------------------------------------------------------------------------]]

---@type string[]
local args = { ... }
local since, mode = "HEAD", "list"
for i = 1, #args do
    local a = args[i]
    if a == "--since" then since = args[i + 1] or since
    elseif a == "--apply" then mode = "apply"
    elseif a == "--check" then mode = "check"
    elseif a == "-h" or a == "--help" then
        print("usage: luajit tools/data-rename.lua [--since <git ref>] [--apply | --check]")
        os.exit(0)
    end
end

--- Run a command; its output, or nil when it failed.
---@param cmd string
---@return string|nil
local function run(cmd)
    local p = io.popen(cmd .. " 2>/dev/null")
    if not p then return nil end
    local out = p:read("*a")
    local ok = p:close()
    if ok == true or ok == 0 then return out end
    return nil
end

local root = (run("git rev-parse --show-toplevel") or ""):gsub("%s+$", "")
if root == "" then
    io.stderr:write("data-rename: not in a git repository\n")
    os.exit(2)
end

---@param path string
---@return string|nil
local function readFile(path)
    local f = io.open(path, "rb")
    if not f then return nil end
    local s = f:read("*a")
    f:close()
    return s
end

---@param path string
---@param s string
local function writeFile(path, s)
    local f = assert(io.open(path, "wb"))
    f:write(s)
    f:close()
end

--- id -> name, for each [[<kind>]] entry of a TOML file's text.
---@param text string|nil
---@param kind string
---@return table<integer, string>
local function namesById(text, kind)
    ---@type table<integer, string>
    local out = {}
    if not text then return out end
    -- Each entry runs from its header to the next header of any kind
    local header = "%[%[" .. kind .. "%]%]"
    local pos = 1
    while true do
        local s, e = text:find(header, pos)
        if not s then break end
        local nextHeader = text:find("\n%s*%[", e + 1) or (#text + 1)
        local body = text:sub(e + 1, nextHeader - 1)
        ---@type string|nil
        local id = body:match("\n%s*id%s*=%s*(%d+)")
        ---@type string|nil
        local name = body:match('\n%s*name%s*=%s*"(.-)"')
        local idNum = id and tonumber(id)
        if idNum and name then out[math.floor(idNum)] = name end
        pos = nextHeader
    end
    return out
end

---@type table<string, string>
local renames = {}
---@type string[]
local removed = {}
for _, spec in ipairs({ { "items.toml", "item" }, { "modules.toml", "module" } }) do
    local file, kind = spec[1], spec[2]
    local path = "res/data/" .. file
    local old = run(string.format("git -C %q show %s:%s", root, since, path))
    if not old then
        io.stderr:write(string.format("data-rename: cannot read %s at %s\n", path, since))
        os.exit(2)
    end
    local afterText = readFile(root .. "/" .. path)
    local before = namesById(old, kind)
    local after = namesById(afterText, kind)
    -- A name renamed away and given to another entry of the same file (or
    -- still used as an item group, e.g. item "Waste" -> "Industrial Waste"
    -- while group = "Waste" stays) cannot be blindly word-replaced;
    -- data-check.lua still catches any stale item reference.
    ---@type table<string, boolean>
    local still = {}
    for _, name in pairs(after) do still[name] = true end
    if file == "items.toml" and afterText then
        for grp in (afterText:gmatch('\n%s*group%s*=%s*"(.-)"') --[[@as fun(): string?]]) do
            still[grp] = true
        end
    end
    ---@type integer[]
    local ids = {}
    for id in pairs(before) do ids[#ids + 1] = id end
    table.sort(ids)
    for _, id in ipairs(ids) do
        local was, now = before[id], after[id]
        if not now then
            removed[#removed + 1] = string.format("%s %s id %d (%s)", file, kind, id, was)
        elseif now ~= was and not still[was] then
            renames[was] = now
        end
    end
end

--- The Lua key of a name (as ItemDefs makes it).
---@param name string
---@return string
local function keyOf(name) return (name:gsub("[^%w]", "")) end

-- What to look for: the names, and in Lua the keys too. Longest first, so
-- "Rockrender Beam Mk II" is taken whole before "Rockrender Beam".
---@type string[][], string[][]
local nameRules, keyRules = {}, {}
for was, now in pairs(renames) do
    nameRules[#nameRules + 1] = { was, now }
    local k1, k2 = keyOf(was), keyOf(now)
    if k1 ~= was and k1 ~= k2 then keyRules[#keyRules + 1] = { k1, k2 } end
end
---@param a string[]
---@param b string[]
---@return boolean
local function longestFirst(a, b) return #a[1] > #b[1] or (#a[1] == #b[1] and a[1] < b[1]) end
table.sort(nameRules, longestFirst)
table.sort(keyRules, longestFirst)

--- Rules bucketed by their first byte, for the scan.
---@param rules string[][]
---@return table<integer, string[][]>
local function bucket(rules)
    ---@type table<integer, string[][]>
    local b = {}
    for _, r in ipairs(rules) do
        local c = r[1]:byte(1)
        b[c] = b[c] or {}
        table.insert(b[c], r)
    end
    return b
end
local nameBuckets, keyBuckets = bucket(nameRules), bucket(keyRules)

--- A whole name ends here: not inside a longer word or a hyphenated name.
--- (Keys stop at word characters only.)
---@param c string|nil
---@param hyphen boolean
---@return boolean
local function isBoundary(c, hyphen)
    if not c then return true end
    if c:match("[%w_]") then return false end
    return not (hyphen and c == "-")
end

---@alias DataRenameHit { [1]: integer, [2]: string, [3]: string }

--- One pass over a text: each place an old name stands whole, in order.
--- Returns the rewritten text and the hits { line, old, new }.
---@param text string
---@param buckets table<integer, string[][]>
---@param hyphen boolean
---@return string, DataRenameHit[]
local function scan(text, buckets, hyphen)
    ---@type string[]
    local out = {}
    ---@type DataRenameHit[]
    local hits = {}
    local i, n, line, last = 1, #text, 1, 1
    while i <= n do
        local c = text:byte(i)
        if c == 10 then line = line + 1 end
        local rules = buckets[c]
        ---@type string[]|nil
        local matched
        if rules and isBoundary(i > 1 and text:sub(i - 1, i - 1) or nil, hyphen) then
            for _, r in ipairs(rules) do
                local was, now = r[1], r[2]
                if text:sub(i, i + #was - 1) == was
                    and isBoundary(i + #was <= n and text:sub(i + #was, i + #was) or nil, hyphen) then
                    -- Skip if this match is already part of the new name (e.g. "Foo" inside "Super Foo")
                    local alreadyNew = false
                    local s = now:find(was, 1, true)
                    while s do
                        local start = i - (s - 1)
                        local finish = start + #now - 1
                        if start >= 1 and finish <= n and text:sub(start, finish) == now
                            and isBoundary(start > 1 and text:sub(start - 1, start - 1) or nil, hyphen)
                            and isBoundary(finish < n and text:sub(finish + 1, finish + 1) or nil, hyphen) then
                            alreadyNew = true
                            break
                        end
                        s = now:find(was, s + 1, true)
                    end
                    if not alreadyNew then
                        matched = r
                        break
                    end
                end
            end
        end
        if matched then
            out[#out + 1] = text:sub(last, i - 1)
            out[#out + 1] = matched[2]
            hits[#hits + 1] = { line, matched[1], matched[2] }
            i = i + #matched[1]
            last = i
        else
            i = i + 1
        end
    end
    out[#out + 1] = text:sub(last)
    return table.concat(out), hits
end

---@type string[][]
local wasNames = {}
for _, r in ipairs(nameRules) do wasNames[#wasNames + 1] = r end
if #wasNames > 0 then
    print(string.format("Renamed since %s:", since))
    ---@param a string[]
    ---@param b string[]
    ---@return boolean
    table.sort(wasNames, function(a, b) return a[1] < b[1] end)
    for _, r in ipairs(wasNames) do print(string.format("  %-28s -> %s", r[1], r[2])) end
end
for _, r in ipairs(removed) do print("Removed: " .. r) end

-- The files to look through: what git tracks in these places. The docs are
-- rewritten with the rest, but an old name in prose does not fail --check.
local list = run(string.format("git -C %q ls-files -z res/data script tools doc", root)) or ""
local total, files = 0, 0
for path in list:gmatch("([^%z]+)") do
    local isLua = path:match("%.lua$") ~= nil
    local isData = path:match("%.toml$") ~= nil
    local isDoc = path:match("%.md$") ~= nil
    if (isLua or isData or isDoc) and path ~= "tools/data-rename.lua" and #nameRules > 0 then
        local text = readFile(root .. "/" .. path)
        if text then
            local newText, hits = scan(text, nameBuckets, true)
            if isLua and #keyRules > 0 then
                local keyHits
                newText, keyHits = scan(newText, keyBuckets, false)
                for _, h in ipairs(keyHits) do hits[#hits + 1] = h end
            end
            if #hits > 0 then
                files = files + 1
                table.sort(hits, function(a, b) return a[1] < b[1] end)
                for _, h in ipairs(hits) do
                    if mode == "apply" or not isDoc then total = total + 1 end
                    if mode ~= "apply" and (mode == "list" or not isDoc) then
                        print(string.format("%s:%d: '%s' was renamed to '%s'", path, h[1], h[2], h[3]))
                    end
                end
                if mode == "apply" then writeFile(root .. "/" .. path, newText) end
            end
        end
    end
end

if mode == "apply" then
    print(string.format("Rewrote %d place(s) in %d file(s). Now run: luajit tools/data-check.lua", total, files))
elseif #nameRules == 0 then
    print(string.format("No renames since %s.", since))
elseif total > 0 then
    print(string.format("%d place(s) still use an old name. Fix them all: luajit tools/data-rename.lua --since %s --apply",
        total, since))
    if mode == "check" then os.exit(1) end
else
    print("Every old name has been carried through.")
end
