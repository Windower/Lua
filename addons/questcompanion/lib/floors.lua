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

-- Which map of a zone belongs to a position, from the ground in the game's own zone files (questcompass/floors.py).
-- Read-only. The ground is stored as pieces: a mesh, where it stands, and the number of the map the game shows there.
local budget = require('lib/budget')
local map = require('lib/map')

local floors = {}
local GROUND, CELL, FLAGS, STEP = 0x1C, 4, 164, 1.5
local REACH = 2.5       -- ground further than this below your own feet isn't what you stand on
local KEY = '\226\229\6\169\237\38\244\66\21\244\129\127'      -- start of the 256 bytes in FFXiMain.dll that unscramble it
local kept, order = {}, {}      -- zone -> ground, of the last few zones
local last = {}                 -- the zone and map you were last known to be on
local loading = {}              -- zone -> the job reading its ground, or true outside a job
local keys, flip

local function u16(data, at)
    local low, high = data:byte(at + 1, at + 2)
    return low + high * 256
end
local function u32(data, at) return u16(data, at) + u16(data, at + 2) * 65536 end

local function f32(data, at)
    local b1, b2, b3, b4 = data:byte(at + 1, at + 4)
    local sign, power = b4 >= 128 and -1 or 1, (b4 % 128) * 2 + math.floor(b3 / 128)
    local rest = (b3 % 128) * 65536 + b2 * 256 + b1
    if power == 0 then return sign * rest * 2 ^ -149 end
    return sign * (rest + 8388608) * 2 ^ (power - 150)
end

-- The ground of a zone is some megabytes, most of which is never looked at: unscrambling all of it took longer
-- than everything else of a route. So it is done a block at a time, when the block is read.
local BLOCK, EVERY = 4096, 64        -- bytes in a block, pieces between two marks

local function unscramble(data)
    if data:byte(4) < 0x1B then return data end
    local finish = u32(data, 0) % 16777216
    local key = keys:byte(255 - data:byte(8) + 1)
    local at, count = 8, 0
    local marks, blocks = {{at, key, count}}, {}        -- where the walk over the pieces can be taken up again

    local function step(at, key, count)
        local size = math.floor(key / 16) % 8 + 16
        return at + size, key + count + 1, count + 1, key % 2 == 1 and at + size < finish and size
    end

    local function make(number)
        local first = number * BLOCK
        local last = math.min(first + BLOCK, #data)
        while marks[#marks][1] <= first and marks[#marks][1] < finish do
            local a, k, c = unpack(marks[#marks])
            for _ = 1, EVERY do
                if a >= finish then break end
                a, k, c = step(a, k, c)
            end
            marks[#marks + 1] = {a, k, c}
            if #marks % 8 == 0 then budget.pause() end
        end
        local low, high = 1, #marks
        while low < high do
            local middle = math.ceil((low + high) / 2)
            if marks[middle][1] <= first then low = middle else high = middle - 1 end
        end
        local a, k, c = unpack(marks[low])
        local parts, done = {}, first
        while a < last and a < finish do
            local from = a
            local size
            a, k, c, size = step(a, k, c)
            if size and a > first then
                local start, stop = math.max(from, first), math.min(a, last)
                parts[#parts + 1] = data:sub(done + 1, start)
                parts[#parts + 1] = data:sub(start + 1, stop):gsub('.', flip)
                done = stop
            end
        end
        parts[#parts + 1] = data:sub(done + 1, last)
        blocks[number] = table.concat(parts)
        budget.pause()
        return blocks[number]
    end

    -- Read like the string it stands for: byte(from, to), counted from 1.
    local plain = {}
    function plain.byte(_, from, to)
        to = to or from
        local number = math.floor((from - 1) / BLOCK)
        local block, o = blocks[number] or make(number), (from - 1) % BLOCK
        if o + to - from < BLOCK then return block:byte(o + 1, o + 1 + to - from) end
        local out = {}
        for i = from, to do out[#out + 1] = plain.byte(nil, i) end
        return unpack(out)
    end
    return plain
end

local function read(path)
    local file = io.open(path, 'rb')
    if not file then return nil end
    local data = file:read('*a')
    file:close()
    return data
end

local function open(zone)
    if keys == nil then
        local dll = read(windower.ffxi_path .. 'FFXiMain.dll')
        local at = dll and dll:find(KEY, 1, true)
        keys = at and dll:sub(at, at + 255) or false
        flip = {}
        for byte = 0, 255 do flip[string.char(byte)] = string.char(255 - byte) end
    end
    if not keys then return false end
    local relative = map.file(zone < 256 and zone + 100 or zone + 83635)
    local data = relative and read(windower.ffxi_path .. relative)
    if not data then return false end
    budget.pause()
    local at = 0
    while at + 16 <= #data do
        local word = u32(data, at + 4)
        local size = math.floor(word / 128) % 524288 * 16
        if size == 0 then break end
        if word % 128 == GROUND then
            local ground = unscramble(data:sub(at + 17, at + size))
            local head = u32(ground, 8)
            return {data = ground, grid = u32(ground, head + 16), cells = {},
                    width = math.floor(ground:byte(13) * ground:byte(15) / CELL), height = math.floor(ground:byte(14) * ground:byte(16) / CELL)}
        end
        at = at + size
    end
    return false
end

-- The triangles in a square of the ground: {map number, {x, north, height down} three times}.
local function triangles(ground, column, row)
    if column < 0 or column >= ground.width or row < 0 or row >= ground.height then return {} end
    local index = row * ground.width + column
    if ground.cells[index] then return ground.cells[index] end
    local data, found = ground.data, {}
    local at = u32(data, ground.grid + 4 * index)
    if at > 0 then
        for piece = 0, u32(data, at) % 16384 - 1 do
            local place, mesh = u32(data, at + 4 + 8 * piece), u32(data, at + 8 + 8 * piece)
            local m = {}
            for i = 0, 15 do m[i] = f32(data, place + 4 * i) end
            local points, corners, count = u32(data, mesh), u32(data, mesh + 8), u32(data, mesh + 12) % 65536
            local flags = u32(data, place + FLAGS)
            local number = math.floor(flags / 8) % 8 + math.floor(flags / 67108864) % 4 * 8
            for i = 0, count - 1 do
                local triangle = {number}
                for corner = 0, 2 do
                    local vertex = points + 12 * (u16(data, corners + 8 * i + 2 * corner) % 16384)
                    local x, y, z = f32(data, vertex), f32(data, vertex + 4), f32(data, vertex + 8)
                    triangle[corner + 2] = {x * m[0] + y * m[4] + z * m[8] + m[12], x * m[2] + y * m[6] + z * m[10] + m[14],
                                            x * m[1] + y * m[5] + z * m[9] + m[13]}
                end
                found[#found + 1] = triangle
            end
            budget.pause()
        end
    end
    ground.cells[index] = found
    return found
end

local function number_at(ground, x, north, height, reach)
    local column = math.floor(x / CELL) + math.floor(ground.width / 2)
    local row = math.floor(north / CELL) + math.floor(ground.height / 2)
    local below_best, found
    for _, t in ipairs(triangles(ground, column, row)) do
        local a, b, c = t[2], t[3], t[4]
        local area = (b[2] - c[2]) * (a[1] - c[1]) + (c[1] - b[1]) * (a[2] - c[2])
        if math.abs(area) >= 1e-6 then      -- else a wall
            local u = ((b[2] - c[2]) * (x - c[1]) + (c[1] - b[1]) * (north - c[2])) / area
            local v = ((c[2] - a[2]) * (x - c[1]) + (a[1] - c[1]) * (north - c[2])) / area
            if math.min(u, v, 1 - u - v) >= -1e-4 then
                local below = u * a[3] + v * b[3] + (1 - u - v) * c[3] - height
                if below >= -STEP and (not reach or below <= reach) and (not below_best or below < below_best) then below_best, found = below, t[1] end
            end
        end
    end
    return found
end

-- Which of the zone's maps (1 for the first) belongs to a position; nil when the game's files don't say.
-- reach: how far below the position the ground may be; any distance when not given.
function floors.at(zone, x, north, height, reach)
    local maps = map.zone(zone)
    if not maps or #maps < 2 then return nil end
    -- No pcall around these: Lua 5.1 can't yield through one. A zone file that fails is not tried again.
    local reader = loading[zone]
    -- Another job can be half way through this zone, or was dropped there: then it is read again, not given up.
    local unread = type(reader) == 'thread' and reader ~= coroutine.running() and coroutine.status(reader) ~= 'dead'
    if kept[zone] == nil or unread then
        if kept[zone] == nil then
            order[#order + 1] = zone
            if #order > 3 then kept[table.remove(order, 1)] = nil end
        end
        kept[zone], loading[zone] = false, coroutine.running() or true
        kept[zone] = open(zone)
        loading[zone] = nil
    elseif order[#order] ~= zone then       -- the one used longest ago goes first: yours stays
        for index, other in ipairs(order) do
            if other == zone then table.remove(order, index) order[#order + 1] = zone break end
        end
    end
    local ground = kept[zone]
    if not ground then return nil end
    local number = number_at(ground, x, north, height, reach)
    for index, entry in ipairs(maps) do
        if entry[1] == number then return index end
    end
end

-- The map you are on. At the edge of a ledge there can be no ground right under you, only that of another floor far
-- down: then you are still on the map you were on. Without one to keep, what lies below has to do.
function floors.mine(zone, x, north, height)
    local number = x and floors.at(zone, x, north, height or 0, REACH)
    if number then
        last.zone, last.map = zone, number
        return number
    end
    if last.zone == zone then return last.map end
    return x and floors.at(zone, x, north, height or 0) or nil
end

return floors
