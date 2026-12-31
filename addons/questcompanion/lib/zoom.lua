--[[
Copyright (c) 2026, DutchProcrastinator
All rights reserved.

Redistribution and use in source and binary forms, with or without
modification, are permitted provided that the following conditions are met:

    * Redistributions of source code must retain the above copyright
      notice, this list of conditions and the following disclaimer.
    * Redistributions in binary form must reproduce the above copyright
      notice, this list of conditions and the following disclaimer in the
      documentation and/or other materials provided with the distribution.
    * Neither the name of quest-companion nor the names of its contributors
      may be used to endorse or promote products derived from this software
      without specific prior written permission.

THIS SOFTWARE IS PROVIDED BY THE COPYRIGHT HOLDERS AND CONTRIBUTORS "AS IS"
AND ANY EXPRESS OR IMPLIED WARRANTIES, INCLUDING, BUT NOT LIMITED TO, THE
IMPLIED WARRANTIES OF MERCHANTABILITY AND FITNESS FOR A PARTICULAR PURPOSE
ARE DISCLAIMED. IN NO EVENT SHALL THE COPYRIGHT HOLDER BE LIABLE FOR ANY
DIRECT, INDIRECT, INCIDENTAL, SPECIAL, EXEMPLARY, OR CONSEQUENTIAL DAMAGES
(INCLUDING, BUT NOT LIMITED TO, PROCUREMENT OF SUBSTITUTE GOODS OR SERVICES;
LOSS OF USE, DATA, OR PROFITS; OR BUSINESS INTERRUPTION) HOWEVER CAUSED AND
ON ANY THEORY OF LIABILITY, WHETHER IN CONTRACT, STRICT LIABILITY, OR TORT
(INCLUDING NEGLIGENCE OR OTHERWISE) ARISING IN ANY WAY OUT OF THE USE OF THIS
SOFTWARE, EVEN IF ADVISED OF THE POSSIBILITY OF SUCH DAMAGE.
]]

-- The mouse wheel over a map: it shows a half, a quarter or an eighth of the map, around the point under the mouse.
-- Places on a map are in its own 512 pixels; x, y here is the top left of the part that is shown.
-- It can also frame a way by itself (zoom.frame), with parts of more sizes than the wheel's.
local map = require('lib/map')

local zoom = {}
local LEVELS = {1, 2, 4, 8}     -- the wheel's
local MARGIN, EDGE = 32, 8       -- room around a way when framed, and how near the edge it may get before moving

function zoom.new() return {times = 1, x = 0, y = 0} end

-- Before drawing: another map is shown whole.
function zoom.on(view, key)
    if view.key ~= key then view.key, view.times, view.x, view.y, view.fit, view.held, view.mine = key, 1, 0, 0, nil, nil, nil end
end

-- A notch in (closer) or out, at across, down: where the mouse is on the drawn map, from 0 to 1.
-- True when what is shown changes. The part moves in eighths of itself, so only so many pictures are made.
function zoom.turn(view, closer, across, down)
    local times
    for _, level in ipairs(LEVELS) do       -- the next one in that direction, also from a framed size
        if closer and level > view.times then times = times or level end
        if not closer and level < view.times then times = level end
    end
    if not times then return false end
    view.held = true        -- the wheel goes before framing, until there is another goal
    local old, new = 512 / view.times, 512 / times
    local function from(corner, part)
        local at = corner + part * old - part * new
        return math.max(0, math.min(512 - new, math.floor(at / (new / 8) + 0.5) * (new / 8)))
    end
    view.x, view.y, view.times = from(view.x, across), from(view.y, down), times
    view.mine = nil
    return true
end

-- The smallest part that holds all the points, in steps of an eighth of the map, a quarter of it at the smallest.
-- close: keeps zooming in as the points near each other, down to an eighth of the map, in steps of half the size.
-- goal: what is being framed. The part stays while the points are well inside it and it is not much too large, so the
-- picture doesn't change at every step. True when what is shown changes.
function zoom.frame(view, goal, points, close)
    local fresh = view.fit ~= goal     -- another goal: framed as closely as can be
    if fresh then view.fit, view.held = goal, nil end
    if view.held then return false end
    local left, top, right, bottom = 512, 512, 0, 0
    for _, point in ipairs(points) do
        local x, y = math.max(0, math.min(512, point[1])), math.max(0, math.min(512, point[2]))
        left, top, right, bottom = math.min(left, x), math.min(top, y), math.max(right, x), math.max(bottom, y)
    end
    if right < left then return false end
    -- slack: how much too large the part may stay; corners: how many places per step its corner can be.
    local least, step, margin, edge, slack, corners = 128, 64, MARGIN, EDGE, 64, 2
    if close then least, step, margin, edge, slack, corners = 64, 32, MARGIN / 4, EDGE / 2, 0, 4 end
    local side = math.max(least, math.min(512, math.ceil((math.max(right - left, bottom - top) + 2 * margin) / step) * step))
    local now = 512 / view.times
    local function inside(from, to, corner)
        return (corner == 0 or from >= corner + edge) and (corner + now >= 512 or to <= corner + now - edge)
    end
    if not fresh and now >= least and now <= side + slack and inside(left, right, view.x) and inside(top, bottom, view.y) then return false end
    local function corner(from, to)
        return math.max(0, math.min(512 - side, math.floor(((from + to - side) / 2) / (step / corners) + 0.5) * (step / corners)))
    end
    local x, y = corner(left, right), corner(top, bottom)
    if side == now and x == view.x and y == view.y then return false end
    view.x, view.y, view.times = x, y, 512 / side
    return true
end

-- No more framing: a framed map is shown whole again.
function zoom.unframe(view)
    if not view.fit then return false end
    local changed = view.times ~= 1
    view.times, view.x, view.y, view.fit, view.held, view.mine = 1, 0, 0, nil, nil, nil
    return changed
end

-- Keeps you, at x, y on the map, in the middle half of a zoomed part. A part the wheel was zoomed to elsewhere stays
-- until you walk into it. True when what is shown changes.
function zoom.follow(view, x, y)
    if view.times == 1 then return false end
    local part = 512 / view.times
    view.mine = view.mine or x >= view.x and y >= view.y and x <= view.x + part and y <= view.y + part
    if not view.mine then return false end
    local function corner(from, at)
        if at >= from + part / 4 and at <= from + part * 3 / 4 then return from end
        return math.max(0, math.min(512 - part, math.floor((at - part / 2) / (part / 8) + 0.5) * (part / 8)))
    end
    local new_x, new_y = corner(view.x, x), corner(view.y, y)
    if new_x == view.x and new_y == view.y then return false end
    view.x, view.y = new_x, new_y
    return true
end

-- Where a place on the map is on the drawn one of size pixels, and whether that is in view.
function zoom.point(view, x, y, size)
    local scale = view.times * size / 512
    x, y = (x - view.x) * scale, (y - view.y) * scale
    return x, y, x >= 0 and y >= 0 and x <= size and y <= size
end

-- A square of the map, cut off at the edges of the view: x, y, width, height on the drawn map, or nil.
function zoom.square(view, x, y, side, size)
    local left, top = zoom.point(view, x, y, size)
    local right, bottom = zoom.point(view, x + side, y + side, size)
    left, top, right, bottom = math.max(0, left), math.max(0, top), math.min(size, right), math.min(size, bottom)
    if right > left and bottom > top then return left, top, right - left, bottom - top end
end

-- The picture of the part in view, or the whole map's when it can't be cut.
function zoom.image(view, path)
    if view.times == 1 then return path end
    return map.crop(path, view.x, view.y, view.times) or path
end

return zoom
