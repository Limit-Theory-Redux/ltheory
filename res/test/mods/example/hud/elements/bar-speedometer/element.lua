-- Your speed as a bar: the code of an example mod's HUD element (see
-- doc/script/hud-mods.md). Places are reference pixels round the element's
-- home at size 1, as its box has them.
-- luacheck: globals Colors

return {
    new = function()
        local element = { speed = 0, top = 1 }

        function element:update(feeds)
            local flight = feeds.flight
            if flight then
                self.speed, self.top = flight.speed, math.max(1, flight.maxSpeed)
            end
        end

        function element:draw(view, p)
            local state = self.state
            local w, color = state.width(), state.color()
            local fill = math.min(1, self.speed / self.top)
            p.rect(Colors.dim, -w / 2, -180, w, 320)
            p.rect(color, -w / 2, 140 - 320 * fill, w, 320 * fill)
            if state.ticks() then
                for i = 0, 4 do
                    local y = -180 + i * 80
                    p.line(Colors.pale, 1, w / 2 + 4, y, w / 2 + 12, y)
                end
            end
            p.text(string.format("%d m/s", math.floor(self.speed + 0.5)), 0, 176, 18, color, "center")
        end

        return element
    end,
}
