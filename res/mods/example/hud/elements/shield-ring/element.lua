-- Your shield as a ring, the hull round it: an example mod's HUD element.
-- luacheck: globals Colors

return {
    new = function()
        local element = { shield = 0, hull = 1 }

        function element:update(feeds)
            local ship = feeds.ship
            if ship then self.shield, self.hull = ship.shield or 0, ship.hull or 1 end
        end

        -- News of its own, beside its manifest's `news`: a popup shows it
        -- while the shield is low
        function element:hasNews()
            return self.shield < 0.25
        end

        function element:draw(view, p)
            local color = self.state.color()
            p.ring(Colors.dim, 0, 0, 40)
            p.arc(color, 4, 0, 0, 40, 0, 360 * self.shield)
            p.text(string.format("%d%%", math.floor(self.shield * 100 + 0.5)), 0, 7, 18, color, "center")
            if self.state.hull() then p.arc(Colors.good, 2, 0, 0, 50, 0, 360 * self.hull) end
        end

        return element
    end,
}
