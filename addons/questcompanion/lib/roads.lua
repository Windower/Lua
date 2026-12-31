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

-- Walkable lines of one zone, as in the Roads class of quest-compass (questcompass/guide.py).
-- A point is {x, north, height down}. The lines come already cut where they cross, see tools/build_data.py.
local budget = require('lib/budget')

local roads = {}

-- A queue that gives the lowest cost first, and of equal costs the one put in first.
local function heap()
    local items, count = {}, 0
    local function before(a, b) return a[1] < b[1] or a[1] == b[1] and a[2] < b[2] end
    return {
        push = function(cost, value, from)
            count = count + 1
            local item, at = {cost, count, value, from}, #items + 1
            while at > 1 do
                local up = math.floor(at / 2)
                if not before(item, items[up]) then break end
                items[at], at = items[up], up
            end
            items[at] = item
        end,
        pop = function()
            local first, size = items[1], #items
            if not first then return nil end
            local last = items[size]
            items[size] = nil
            size = size - 1
            if size > 0 then
                local at = 1
                while true do
                    local down = at * 2
                    if down > size then break end
                    if down < size and before(items[down + 1], items[down]) then down = down + 1 end
                    if not before(items[down], last) then break end
                    items[at], at = items[down], down
                end
                items[at] = last
            end
            return first[1], first[3], first[4]
        end,
    }
end
roads.heap = heap

-- "1,2;3,4" as {{1,2},{3,4}}.
local function rows(text)
    local out = {}
    for row in (text or ''):gmatch('[^;]+') do
        local values = {}
        for value in row:gmatch('[^,]+') do values[#values + 1] = tonumber(value) end
        out[#out + 1] = values
        if #out % 200 == 0 then budget.pause() end
    end
    return out
end
roads.rows = rows

-- Distance over as many numbers as both have: a point without a height counts east and north only.
local function dist(a, b)
    local x, y = a[1] - b[1], a[2] - b[2]
    local z = a[3] and b[3] and a[3] - b[3] or 0
    return math.sqrt(x * x + y * y + z * z)
end
roads.dist = dist

local function side(o, p, q) return (p[1] - o[1]) * (q[2] - o[2]) - (p[2] - o[2]) * (q[1] - o[1]) end
local function crossing(a, b, c, d)
    return side(a, b, c) * side(a, b, d) < 0 and side(c, d, a) * side(c, d, b) < 0
end

local Roads = {}
Roads.__index = Roads

function roads.new(data)
    data = data or {}
    local self = setmetatable({points = rows(data.points), segments = rows(data.segments), walls = rows(data.walls),
                               edges = {}, reached = {}, starts = {}, entries = {}, kept = 0}, Roads)
    local function edge(a, b)
        self.edges[a] = self.edges[a] or {}
        self.edges[a][#self.edges[a] + 1] = {b, dist(self.points[a], self.points[b])}
    end
    for _, segment in ipairs(self.segments) do
        edge(segment[1], segment[2])
        edge(segment[2], segment[1])
    end
    for _, drop in ipairs(rows(data.drops)) do edge(drop[1], drop[2]) end
    budget.pause()
    return self
end

function Roads:walled(a, b)
    for _, wall in ipairs(self.walls) do
        if crossing(a, b, wall, {wall[3], wall[4]}) then return true end
    end
    return false
end

function Roads:scan(point, walls)
    local points, best, near, ia, ib = self.points, math.huge, nil, nil, nil
    local px, py, pz = point[1], point[2], point[3]
    for _, segment in ipairs(self.segments) do
        local a, b = points[segment[1]], points[segment[2]]
        local ax, ay, az, dx, dy, dz = a[1], a[2], a[3], b[1] - a[1], b[2] - a[2], b[3] - a[3]
        local length, t = dx * dx + dy * dy, (px - ax) * dx + (py - ay) * dy
        if pz then length, t = length + dz * dz, t + (pz - az) * dz end
        t = length > 0 and math.min(1, math.max(0, t / length)) or 0
        local x, y, z = ax + dx * t, ay + dy * t, az + dz * t
        local far = math.sqrt((px - x) ^ 2 + (py - y) ^ 2 + (pz and (pz - z) ^ 2 or 0))
        if far < best and not (walls and self:walled(point, {x, y})) then
            best, near, ia, ib = far, {x, y, z}, segment[1], segment[2]
        end
    end
    return {best, near, ia, ib}
end

-- {distance, position on the lines, its two ends}. Not through a wall, unless there is no other line.
function Roads:nearest(point)
    local key = ('%.2f,%.2f,%s'):format(point[1], point[2], point[3] and ('%.2f'):format(point[3]) or '')
    local found = self.entries[key]
    if found then return found end
    if self.kept > 2000 then self.entries, self.kept = {}, 0 end
    found = self.walls[1] and self:scan(point, true)
    if not (found and found[2]) then found = self:scan(point, false) end
    self.entries[key], self.kept = found, self.kept + 1
    budget.pause()
    return found
end

-- Can you walk from start to goal inside this zone? Only a zone with walls can say no.
function Roads:reaches(start, goal)
    if not self.walls[1] or not (start[1] and goal[1]) then return true end
    local a, b = self:nearest(start)[3], self:nearest(goal)[3]
    if not self.reached[a] then
        local seen, queue = {[a] = true}, {a}
        while #queue > 0 do
            for _, edge in ipairs(self.edges[table.remove(queue)] or {}) do
                if not seen[edge[1]] then
                    seen[edge[1]] = true
                    queue[#queue + 1] = edge[1]
                end
            end
        end
        self.reached[a] = seen
    end
    return self.reached[a][b] == true
end

-- Yalms from start to goal over the lines, math.huge when they don't connect, nil without lines.
function Roads:length(start, goal)
    if not self.segments[1] then return nil end
    local from, to = self:nearest(start), self:nearest(goal)
    local off, enter, a, b = from[1], from[2], from[3], from[4]
    local rest, leave, c, d = to[1], to[2], to[3], to[4]
    local straight = dist(start, goal)
    if straight <= off + rest and not self:walled(start, goal) then return straight end
    local key = ('%.2f,%.2f'):format(start[1], start[2])
    if self.far_from ~= key then
        local far, queue, done = {}, heap(), 0
        queue.push(dist(enter, self.points[a]), a)
        queue.push(dist(enter, self.points[b]), b)
        while true do
            local cost, point = queue.pop()
            if not cost then break end
            if not far[point] then
                far[point] = cost
                for _, edge in ipairs(self.edges[point] or {}) do
                    if not far[edge[1]] then queue.push(cost + edge[2], edge[1]) end
                end
                done = done + 1
                if done % 100 == 0 then budget.pause() end
            end
        end
        self.far_from, self.far = key, far
    end
    local best = math.huge
    for _, last in ipairs({c, d}) do best = math.min(best, (self.far[last] or math.huge) + dist(self.points[last], leave)) end
    if a == c and b == d then best = math.min(best, dist(enter, leave)) end
    return off + best + rest
end

-- Shortest way over the lines, entered and left at the nearest points. Straight when there is none.
function Roads:route(start, goal)
    local straight = {start, goal}
    if not self.segments[1] then return straight end
    local from, to = self:nearest(start), self:nearest(goal)
    local enter, a, b, leave, c, d = from[2], from[3], from[4], to[2], to[3], to[4]
    if dist(start, goal) <= from[1] + to[1] and not self:walled(start, goal) then return straight end
    -- 0 is where the lines are entered, -1 where they are left.
    local function at(point) return point == 0 and enter or point == -1 and leave or self.points[point] end
    local extra = {[0] = {{a, dist(enter, self.points[a])}, {b, dist(enter, self.points[b])}}}
    for _, last in ipairs({c, d}) do
        extra[last] = extra[last] or {}
        table.insert(extra[last], {-1, dist(self.points[last], leave)})
    end
    if a == c and b == d then table.insert(extra[0], {-1, dist(enter, leave)}) end
    local queue, done, count = heap(), {}, 0
    queue.push(0, 0)
    while true do
        local cost, point, previous = queue.pop()
        if not cost then return straight end
        if done[point] == nil then
            done[point] = previous or false
            if point == -1 then
                local path = {goal}
                while point do
                    table.insert(path, 1, at(point))
                    point = done[point]
                end
                table.insert(path, 1, start)
                return path
            end
            for _, list in ipairs({self.edges[point] or {}, extra[point] or {}}) do
                for _, edge in ipairs(list) do
                    if done[edge[1]] == nil then queue.push(cost + edge[2], edge[1], point) end
                end
            end
            count = count + 1
            if count % 100 == 0 then budget.pause() end
        end
    end
end

return roads
