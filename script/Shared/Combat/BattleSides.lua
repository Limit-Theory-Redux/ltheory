---Who fights whom, from the single fights: which ships are in one fight, and on which side. Plain tables
---without the game, so it can be tested alone.
---
---Design: doc/script/battles.md
---@class BattleSides
local BattleSides = {}

---@class BattleShip
---@field id integer
---@field team string|integer Whom it flies for: ships of one team are always on one side
---@field x number
---@field y number
---@field z number

---@class BattleGroup
---@field ships BattleShip[] By id
---@field sides (string|integer)[][] The teams of each side, the two that fight each other most first

---@param parent table<integer, integer>
---@param id integer
---@return integer
local function rootOf(parent, id)
    while parent[id] ~= id do
        parent[id] = parent[parent[id]]
        id = parent[id]
    end
    return id
end

---@param parent table<integer, integer>
---@param a integer
---@param b integer
local function join(parent, a, b)
    a, b = rootOf(parent, a), rootOf(parent, b)
    if a < b then parent[b] = a elseif b < a then parent[a] = b end
end

---The order of teams: numbers before names, each by its size.
local function before(a, b)
    if type(a) ~= type(b) then return type(a) == "number" end
    return a < b
end

---The teams of a group in their sides: the two that fight each other most begin the first two, and each
---other team joins the side whose enemies it fights. One that fights both, or neither, stands alone.
---@param counts table<string|integer, integer> Ships by team
---@param fights table<string|integer, table<string|integer, integer>> Fights between two teams, both ways
---@param hostile fun(a: string|integer, b: string|integer): boolean
---@return (string|integer)[][]
function BattleSides.sidesOf(counts, fights, hostile)
    local teams = {}
    for team in pairs(counts) do teams[#teams + 1] = team end
    table.sort(teams, function(a, b)
        if counts[a] ~= counts[b] then return counts[a] > counts[b] end
        return before(a, b)
    end)
    local one, two, most = nil, nil, 0
    for i, a in ipairs(teams) do
        for j = i + 1, #teams do
            local n = fights[a] and fights[a][teams[j]] or 0
            if n > most then one, two, most = a, teams[j], n end
        end
    end
    if not one then return { teams } end
    local sides = { { one }, { two } }
    ---Whether a team is an enemy of a side: it fights one of its teams or is hostile to it.
    local function against(team, side)
        for _, other in ipairs(side) do
            if (fights[team] and fights[team][other] or 0) > 0 or hostile(team, other) then return true end
        end
        return false
    end
    local alone = {}
    for _, team in ipairs(teams) do
        if team ~= one and team ~= two then
            local first, second = against(team, sides[1]), against(team, sides[2])
            if second and not first then
                table.insert(sides[1], team)
            elseif first and not second then
                table.insert(sides[2], team)
            else
                alone[#alone + 1] = { team }
            end
        end
    end
    for _, side in ipairs(alone) do sides[#sides + 1] = side end
    return sides
end

---The fights that go on, each with its ships and sides. Ships that fight each other are in one fight, and
---so are the fights of the same teams within `reach` of each other.
---@param ships table<integer, BattleShip> By id
---@param duels { [1]: integer, [2]: integer }[] Who fights whom, by id
---@param hostile fun(a: string|integer, b: string|integer): boolean
---@param reach number
---@return BattleGroup[]
function BattleSides.groups(ships, duels, hostile, reach)
    local parent = {}
    for _, p in ipairs(duels) do
        parent[p[1]], parent[p[2]] = parent[p[1]] or p[1], parent[p[2]] or p[2]
    end
    for _, p in ipairs(duels) do join(parent, p[1], p[2]) end

    local ids = {}
    for id in pairs(parent) do ids[#ids + 1] = id end
    table.sort(ids)
    local byRoot, list = {}, {}
    for _, id in ipairs(ids) do
        local root, ship = rootOf(parent, id), ships[id]
        local g = byRoot[root]
        if not g then
            g = { root = root, x = 0, y = 0, z = 0, n = 0, teams = {} }
            byRoot[root], list[#list + 1] = g, g
        end
        g.x, g.y, g.z, g.n = g.x + ship.x, g.y + ship.y, g.z + ship.z, g.n + 1
        g.teams[ship.team] = true
    end
    for _, g in ipairs(list) do g.x, g.y, g.z = g.x / g.n, g.y / g.n, g.z / g.n end
    for i, a in ipairs(list) do
        for j = i + 1, #list do
            local b = list[j]
            local shared = 0
            for team in pairs(a.teams) do if b.teams[team] then shared = shared + 1 end end
            if shared >= 2 and (a.x - b.x) ^ 2 + (a.y - b.y) ^ 2 + (a.z - b.z) ^ 2 <= reach * reach then
                join(parent, a.root, b.root)
            end
        end
    end

    local groups, of = {}, {}
    for _, id in ipairs(ids) do
        local root = rootOf(parent, id)
        local group = of[root]
        if not group then
            group = { ships = {}, counts = {}, fights = {} }
            of[root], groups[#groups + 1] = group, group
        end
        group.ships[#group.ships + 1] = ships[id]
        group.counts[ships[id].team] = (group.counts[ships[id].team] or 0) + 1
    end
    for _, p in ipairs(duels) do
        local fights = of[rootOf(parent, p[1])].fights
        local a, b = ships[p[1]].team, ships[p[2]].team
        if a ~= b then
            fights[a], fights[b] = fights[a] or {}, fights[b] or {}
            fights[a][b], fights[b][a] = (fights[a][b] or 0) + 1, (fights[b][a] or 0) + 1
        end
    end
    local result = {}
    for _, group in ipairs(groups) do
        result[#result + 1] = { ships = group.ships,
            sides = BattleSides.sidesOf(group.counts, group.fights, hostile) }
    end
    return result
end

return BattleSides
