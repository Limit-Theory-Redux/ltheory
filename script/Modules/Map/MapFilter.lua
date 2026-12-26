-- The map's filter: a key of the mode's legend, and the search's text.

return function(MapView)
    ---Which systems the filter and the search keep in front, by id, or nil when nothing is filtered.
    ---@return table<integer, boolean>|nil
    function MapView:matchSystems()
        local d, mode = self.data, self.modes[self.mode]
        local key, query = self.filter.key, self.filter.query
        if key == nil and query == "" then return nil end
        local match = {}
        local q = query:lower()
        for i = 1, d.count do
            local ok = true
            if key ~= nil then ok = mode.matches ~= nil and mode.matches(d, i, key) end
            -- Only what the player knows is found.
            if ok and q ~= "" then
                ok = d:known(i) and d.names[i]:lower():find(q, 1, true) ~= nil
                if not ok then
                    -- Or its owner's name.
                    local c = d:civ(i)
                    local owner = d:known(i) and c and c.owner and d:factionName(c.owner)
                    ok = owner and owner:lower():find(q, 1, true) ~= nil
                end
            end
            match[i] = ok
        end
        return match
    end

    ---The panel of the filtered key (`MapMode` keyInfo, or systemKeyInfo while the system's legend shows), made
    ---once a style write or system scan: it reads the whole galaxy or system.
    ---@return table|nil
    function MapView:keyInfo()
        local key = self.filter.key
        local cache = self.keyInfoCache
        local mode = self.modes[self.mode]
        local inSystem = mode.systemKeyInfo ~= nil and self.overlay:systemLegendShown()
        local make = inSystem and mode.systemKeyInfo or mode.keyInfo
        if not make then return nil end
        local stamp = inSystem and self.scanStamp or 0
        if not cache or cache.key ~= key or cache.mode ~= mode or cache.stamp ~= stamp then
            cache = { key = key, mode = mode, stamp = stamp, info = make(inSystem and self or self.data, key) }
            self.keyInfoCache = cache
        end
        return cache.info
    end

    ---Filters by a legend entry's key (nil: none); the same key again clears it.
    function MapView:setFilter(key)
        if self.filter.key == key then key = nil end
        self.filter.key = key
        self.stylesDirty = self.stylesDirty or "fade"
    end
end
