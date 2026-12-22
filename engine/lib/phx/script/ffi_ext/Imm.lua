local libphx = require('libphx').lib

-- The immediate batcher draws into the open render pass of the current
-- Renderer (see doc/engine/render-api-v2.md, section 3d); inject the global
-- `Renderer` set by SetEngine so call sites don't pass it.
---@param t Imm
---@param _mt FfiMetatable<Imm>
function onDef_Imm(t, _mt)
    ---@param x number
    ---@param y number
    ---@param w number
    ---@param h number
    ---@param color Color
    t.Rect = function(x, y, w, h, color)
        libphx.Imm_Rect(Renderer, x, y, w, h, color)
    end

    ---@param s number
    ---@param x number
    ---@param y number
    ---@param w number
    ---@param h number
    ---@param color Color
    t.Border = function(s, x, y, w, h, color)
        libphx.Imm_Border(Renderer, s, x, y, w, h, color)
    end

    --- `Imm.Image(tex, sampler, x, y, w, h, u0, v0, u1, v1, color)`
    ---@param tex Tex2D
    ---@param sampler integer
    ---@param x number
    ---@param y number
    ---@param w number
    ---@param h number
    ---@param u0 number
    ---@param v0 number
    ---@param u1 number
    ---@param v1 number
    ---@param color Color
    t.Image = function(tex, sampler, x, y, w, h, u0, v0, u1, v1, color)
        libphx.Imm_Image(Renderer, tex, sampler, x, y, w, h, u0, v0, u1, v1, color)
    end

    ---@param tex Tex2D
    ---@param sampler integer
    ---@param x number
    ---@param y number
    ---@param w number
    ---@param h number
    ---@param color Color
    t.Icon = function(tex, sampler, x, y, w, h, color)
        libphx.Imm_Icon(Renderer, tex, sampler, x, y, w, h, color)
    end

    --- `Imm.Shape(Shape.Circle, x, y, w, h, color, a, b, c, d)`: `a..d` are the
    --- shape's parameters (radius, ...), see the `Shape` enum in imm.rs.
    ---@param shape Shape|integer
    ---@param x number
    ---@param y number
    ---@param w number
    ---@param h number
    ---@param color Color
    ---@param a? number
    ---@param b? number
    ---@param c? number
    ---@param d? number
    t.Shape = function(shape, x, y, w, h, color, a, b, c, d)
        libphx.Imm_Shape(Renderer, shape, x, y, w, h, color, a or 0, b or 0, c or 0, d or 0)
    end

    ---@param x1 number
    ---@param y1 number
    ---@param x2 number
    ---@param y2 number
    ---@param x3 number
    ---@param y3 number
    ---@param color Color
    t.Tri = function(x1, y1, x2, y2, x3, y3, color)
        libphx.Imm_Tri(Renderer, x1, y1, x2, y2, x3, y3, color)
    end

    ---@param x1 number
    ---@param y1 number
    ---@param x2 number
    ---@param y2 number
    ---@param x3 number
    ---@param y3 number
    ---@param color Color
    ---@param pad number
    t.TriGlow = function(x1, y1, x2, y2, x3, y3, color, pad)
        libphx.Imm_TriGlow(Renderer, x1, y1, x2, y2, x3, y3, color, pad)
    end

    ---@param x1 number
    ---@param y1 number
    ---@param x2 number
    ---@param y2 number
    ---@param color Color
    ---@param width number
    t.Line = function(x1, y1, x2, y2, color, width)
        libphx.Imm_Line(Renderer, x1, y1, x2, y2, color, width)
    end

    ---@param x1 number
    ---@param y1 number
    ---@param x2 number
    ---@param y2 number
    ---@param color Color
    ---@param fade boolean
    ---@param pad number
    t.LineGlow = function(x1, y1, x2, y2, color, fade, pad)
        libphx.Imm_LineGlow(Renderer, x1, y1, x2, y2, color, fade, pad)
    end

    ---@param x number
    ---@param y number
    ---@param size number
    ---@param color Color
    t.Point = function(x, y, size, color)
        libphx.Imm_Point(Renderer, x, y, size, color)
    end

    ---@param b Box3f
    t.Box3 = function(b)
        libphx.Imm_Box3(Renderer, b)
    end

    --- Debug line of `width` pixels in camera-relative world space; depth
    --- tested unless `depth == false`.
    ---@param p1 Vec3f
    ---@param p2 Vec3f
    ---@param color Color
    ---@param width number
    ---@param depth? boolean
    t.Line3 = function(p1, p2, color, width, depth)
        libphx.Imm_Line3(Renderer, p1, p2, color, width, depth ~= false)
    end

    ---@param p Vec3f
    ---@param color Color
    ---@param size number
    ---@param depth? boolean
    t.Point3 = function(p, color, size, depth)
        libphx.Imm_Point3(Renderer, p, color, size, depth ~= false)
    end
end
