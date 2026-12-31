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

-- A still picture of a monster, rendered from the game's own model files and written below data/ as a DDS file.
-- Read-only towards the game. The work pauses (lib/budget.lua), so it can be spread over frames.
-- The formats as in github.com/teschnei/lotus-ffxi (ffxi/dat/os2, sk2, mo2 and dxt3).
local budget = require('lib/budget')
local map = require('lib/map')

local model = {}
local SIZE, EDGE = 256, 8
local YAW, PITCH = math.rad(-60), math.rad(12)     -- turned a little from facing you
local floor, abs, sqrt, min, max = math.floor, math.abs, math.sqrt, math.min, math.max

local function u16(data, at)
    local a, b = data:byte(at + 1, at + 2)
    return a + b * 256
end

local function u32(data, at)
    local a, b, c, d = data:byte(at + 1, at + 4)
    return a + b * 256 + c * 65536 + d * 16777216
end

local function f32(data, at)
    local a, b, c, d = data:byte(at + 1, at + 4)
    local sign = d >= 128 and -1 or 1
    local power = (d % 128) * 2 + floor(c / 128)
    local part = (c % 128) * 65536 + b * 256 + a
    if power == 0 then return sign * part * 2 ^ -149 end
    if power == 255 then return 0 end
    return sign * (1 + part / 8388608) * 2 ^ (power - 127)
end

-- The number of the file that holds a model. From 1500 up the models stand elsewhere.
function model.file(number)
    if number < 1500 then return 1300 + number end
    if number < 3000 then return 51795 + number - 1500 end
    return 99907 + number - 3000
end

-- The blocks of a game file: {name, kind, contents}.
local function chunks(data)
    local out, at = {}, 0
    while at + 16 <= #data do
        local word = u32(data, at + 4)
        local size = (floor(word / 128) % 524288) * 16
        if size == 0 then break end
        out[#out + 1] = {data:sub(at + 1, at + 4), word % 128, data:sub(at + 17, at + size)}
        at = at + size
    end
    return out
end

-- A texture: its size and a function that gives one pixel. Only the pixels that are used are read.
local function texture(data)
    local flag = data:byte(1)
    local width, height = u32(data, 21), u32(data, 25)
    if flag == 0xB1 then        -- 256 colours, bottom row first
        local palette, start = 61, 61 + 1024
        return width, height, function(x, y)
            local index = data:byte(start + (height - 1 - y) * width + x + 1) or 0
            local b, g, r, a = data:byte(palette + index * 4 + 1, palette + index * 4 + 4)
            return r, g, b, a
        end
    end
    if flag ~= 0xA1 then return nil end
    local kind = data:sub(58, 61)
    local step = (kind == '3TXD' or kind == '5TXD') and 16 or 8
    local cache = {}
    local function colour(value)
        return floor(floor(value / 2048) * 255 / 31), floor(floor(value / 32) % 64 * 255 / 63), floor((value % 32) * 255 / 31)
    end
    return width, height, function(x, y)
        local block = floor(y / 4) * floor((width + 3) / 4) + floor(x / 4)
        local found = cache[block]
        if not found then
            local at = 69 + block * step
            local colours = at + step - 8
            local first, second = u16(data, colours), u16(data, colours + 2)
            local r0, g0, b0 = colour(first)
            local r1, g1, b1 = colour(second)
            local palette = {{r0, g0, b0}, {r1, g1, b1},
                             {floor((2 * r0 + r1) / 3), floor((2 * g0 + g1) / 3), floor((2 * b0 + b1) / 3)},
                             {floor((r0 + 2 * r1) / 3), floor((g0 + 2 * g1) / 3), floor((b0 + 2 * b1) / 3)}}
            found = {}
            local bits = u32(data, colours + 4)
            for i = 0, 15 do
                local alpha = 255
                if step == 16 then
                    local byte = data:byte(at + floor(i / 2) + 1)
                    alpha = (i % 2 == 0 and byte % 16 or floor(byte / 16)) * 17
                end
                local c = palette[bits % 4 + 1]
                bits = floor(bits / 4)
                found[i] = {c[1], c[2], c[3], alpha}
            end
            cache[block] = found
        end
        local pixel = found[(y % 4) * 4 + x % 4]
        return pixel[1], pixel[2], pixel[3], pixel[4]
    end
end

-- Quaternions are x, y, z, w.
local function multiply(a, b)
    local ax, ay, az, aw, bx, by, bz, bw = a[1], a[2], a[3], a[4], b[1], b[2], b[3], b[4]
    return {aw * bx + ax * bw + ay * bz - az * by, aw * by - ax * bz + ay * bw + az * bx,
            aw * bz + ax * by - ay * bx + az * bw, aw * bw - ax * bx - ay * by - az * bz}
end

local function rotate(q, x, y, z)
    local qx, qy, qz, qw = q[1], q[2], q[3], q[4]
    local tx, ty, tz = 2 * (qy * z - qz * y), 2 * (qz * x - qx * z), 2 * (qx * y - qy * x)
    return x + qw * tx + qy * tz - qz * ty, y + qw * ty + qz * tx - qx * tz, z + qw * tz + qx * ty - qy * tx
end

-- The first frame of an idle animation: bone -> turn, move and scale. Added to pose.
local function idle(data, pose)
    local count = u16(data, 2)
    for element = 0, count - 1 do
        local at = 10 + element * 84
        local function value(offset, base)
            local index = u32(data, at + offset)
            if index > 0 and index < 2147483648 then return f32(data, 10 + 4 * (index + 1)) end
            return f32(data, at + base)
        end
        local moving = true
        for i = 0, 3 do if u32(data, at + 4 + 4 * i) >= 2147483648 then moving = false end end
        if moving then
            local found = {}
            for i = 0, 3 do found[i + 1] = value(4 + 4 * i, 20 + 4 * i) end
            for i = 0, 2 do found[i + 5] = value(36 + 4 * i, 48 + 4 * i) end
            for i = 0, 2 do found[i + 8] = value(60 + 4 * i, 72 + 4 * i) end
            pose[u32(data, at)] = found
        end
        budget.pause()
    end
end

-- Where each bone stands: {turn, x, y, z, scale x, y, z}, counted from 0.
local function skeleton(data, pose)
    local bones = {}
    for i = 0, u16(data, 2) - 1 do
        local at = 4 + i * 30
        local parent = data:byte(at + 1)      -- the other byte holds something else
        local turn = {f32(data, at + 2), f32(data, at + 6), f32(data, at + 10), f32(data, at + 14)}
        local x, y, z = f32(data, at + 18), f32(data, at + 22), f32(data, at + 26)
        local sx, sy, sz = 1, 1, 1
        local moved = pose[i]
        if moved then
            turn = multiply(moved, turn)
            x, y, z = x + moved[5], y + moved[6], z + moved[7]
            sx, sy, sz = moved[8], moved[9], moved[10]
        end
        local above = i > 0 and bones[parent]
        if above then
            local rx, ry, rz = rotate(above[1], x, y, z)
            x, y, z = above[2] + rx, above[3] + ry, above[4] + rz
            turn = multiply(above[1], turn)
            sx, sy, sz = sx * above[5], sy * above[6], sz * above[7]
        end
        bones[i] = {turn, x, y, z, sx, sy, sz}
    end
    return bones
end

-- Adds one mesh's triangles to out: {texture name, x1, y1, z1, u1, v1, x2, ...}.
local function mesh(data, bones, out)
    local flags, mirrored = u16(data, 2), u16(data, 4) > 0
    local at, last = u32(data, 6) * 2, u32(data, 6) * 2 + u16(data, 10) * 2
    local table_at, table_count = u32(data, 12) * 2, u16(data, 16)
    local counts, weights, vertex = u32(data, 18) * 2, u32(data, 24) * 2, u32(data, 30) * 2
    local parts, name = {}, ''       -- a name, also without one, so a triangle's numbers keep their places
    local function uv(where) return f32(data, where), f32(data, where + 4) end
    local function corner(where)          -- the first three corners of a list or strip
        local found = {}
        for k = 0, 2 do found[k + 1] = {u16(data, where + 2 * k), uv(where + 6 + 8 * k)} end
        return found
    end
    while at < last do
        local command = u16(data, at)
        at = at + 2
        if command == 0x8010 then
            at = at + 44
        elseif command == 0x8000 then
            name = data:sub(at + 1, at + 16)
            at = at + 16
        elseif command == 0x0054 then
            local count = u16(data, at)
            at = at + 2
            for _ = 1, count do
                parts[#parts + 1] = {name, unpack(corner(at))}
                at = at + 30
            end
        elseif command == 0x5453 then
            local count = u16(data, at)
            at = at + 2
            local first = corner(at)
            at = at + 30
            parts[#parts + 1] = {name, unpack(first)}
            local before, previous = first[2], first[3]
            for _ = 2, count do
                local found = {u16(data, at), uv(at + 2)}
                at = at + 10
                parts[#parts + 1] = {name, before, previous, found}
                before, previous = previous, found
            end
        elseif command == 0x4353 then at = at + 8 + 2 * u16(data, at)
        elseif command == 0x0043 then at = at + 10 * u16(data, at)
        elseif command ~= 0xFFFF then break
        end
        budget.pause()
    end

    local indirect = flags % 256 >= 128
    local normals = flags % 128 == 0
    local one, two = u16(data, counts), u16(data, counts + 2)
    local function bone(where)
        local value = u16(data, where)
        local a, b, axis = value % 128, floor(value / 128) % 128, floor(value / 16384)
        if indirect and a < table_count and b < table_count then a, b = u16(data, table_at + 2 * a), u16(data, table_at + 2 * b) end
        return {a, b, axis}
    end
    local vertices = {}
    for _ = 1, one do
        vertices[#vertices + 1] = {{f32(data, vertex), f32(data, vertex + 4), f32(data, vertex + 8), 1, bone(weights)}}
        vertex = vertex + (normals and 24 or 12)
        weights = weights + 4
        budget.pause()
    end
    for _ = 1, two do
        local f = {}
        for i = 0, 7 do f[i + 1] = f32(data, vertex + 4 * i) end
        vertices[#vertices + 1] = {{f[1], f[3], f[5], f[7], bone(weights)}, {f[2], f[4], f[6], f[8], bone(weights + 2)}}
        vertex = vertex + (normals and 56 or 32)
        weights = weights + 4
        budget.pause()
    end

    for side = 1, mirrored and 2 or 1 do
        local places = {}
        for index, both in ipairs(vertices) do
            local x, y, z = 0, 0, 0
            for _, part in ipairs(both) do
                local px, py, pz, weight, of = part[1], part[2], part[3], part[4], part[5]
                if side == 2 then
                    if of[3] == 1 then px = -px elseif of[3] == 2 then py = -py elseif of[3] == 3 then pz = -pz end
                end
                local b = bones[of[side]]
                if b then
                    local rx, ry, rz = rotate(b[1], px * b[5], py * b[6], pz * b[7])
                    x, y, z = x + rx + b[2] * weight, y + ry + b[3] * weight, z + rz + b[4] * weight
                end
            end
            places[index - 1] = {x, y, z}
            budget.pause()
        end
        for _, part in ipairs(parts) do
            local found = {part[1]}
            for k = 2, 4 do
                local place = places[part[k][1]]
                if not place then found = nil break end
                local n = #found
                found[n + 1], found[n + 2], found[n + 3], found[n + 4], found[n + 5] = place[1], place[2], place[3], part[k][2], part[k][3]
            end
            out[#out + 1] = found
        end
    end
end

-- The triangles seen from the camera, drawn into pixels: index -> {r, g, b}.
local function draw(triangles, textures)
    local cy, sy, cp, sp = math.cos(YAW), math.sin(YAW), math.cos(PITCH), math.sin(PITCH)
    local low_x, low_y, high_x, high_y = 1e9, 1e9, -1e9, -1e9
    for _, t in ipairs(triangles) do
        for at = 2, 12, 5 do
            local x, y, z = t[at], t[at + 1], t[at + 2]
            x, z = x * cy - z * sy, x * sy + z * cy
            y = -y                                  -- the game's y points down
            y, z = y * cp - z * sp, y * sp + z * cp
            t[at], t[at + 1], t[at + 2] = x, y, z
            low_x, low_y, high_x, high_y = min(low_x, x), min(low_y, y), max(high_x, x), max(high_y, y)
        end
        budget.pause()
    end
    local scale = (SIZE - 2 * EDGE) / max(high_x - low_x, high_y - low_y, 1e-6)
    local middle_x, middle_y = (low_x + high_x) / 2, (low_y + high_y) / 2
    local depth, pixels = {}, {}
    for _, t in ipairs(triangles) do
        local tex = textures[t[1]]
        local x0, y0, z0 = (t[2] - middle_x) * scale + SIZE / 2, SIZE / 2 - (t[3] - middle_y) * scale, t[4]
        local x1, y1, z1 = (t[7] - middle_x) * scale + SIZE / 2, SIZE / 2 - (t[8] - middle_y) * scale, t[9]
        local x2, y2, z2 = (t[12] - middle_x) * scale + SIZE / 2, SIZE / 2 - (t[13] - middle_y) * scale, t[14]
        local area = (x1 - x0) * (y2 - y0) - (x2 - x0) * (y1 - y0)
        if area ~= 0 then
            local ax, ay, az = t[7] - t[2], t[8] - t[3], t[9] - t[4]
            local bx, by, bz = t[12] - t[2], t[13] - t[3], t[14] - t[4]
            local nx, ny, nz = ay * bz - az * by, az * bx - ax * bz, ax * by - ay * bx
            local long = sqrt(nx * nx + ny * ny + nz * nz)
            local light = 0.65 + 0.5 * abs(nz) / (long > 0 and long or 1)
            for y = max(floor(min(y0, y1, y2)), 0), min(floor(max(y0, y1, y2)) + 1, SIZE - 1) do
                for x = max(floor(min(x0, x1, x2)), 0), min(floor(max(x0, x1, x2)) + 1, SIZE - 1) do
                    local dx, dy = x + 0.5 - x0, y + 0.5 - y0
                    local l1 = (dx * (y2 - y0) - (x2 - x0) * dy) / area
                    local l2 = ((x1 - x0) * dy - dx * (y1 - y0)) / area
                    local l0 = 1 - l1 - l2
                    if l0 >= -1e-6 and l1 >= -1e-6 and l2 >= -1e-6 then
                        local z = l0 * z0 + l1 * z1 + l2 * z2
                        local i = y * SIZE + x
                        if not depth[i] or z < depth[i] then
                            local r, g, b, a = 160, 160, 160, 255
                            if tex then
                                local u = l0 * t[5] + l1 * t[10] + l2 * t[15]
                                local v = l0 * t[6] + l1 * t[11] + l2 * t[16]
                                r, g, b, a = tex[3](floor((u % 1) * tex[1]), floor((v % 1) * tex[2]))
                            end
                            if a and a >= 16 then
                                depth[i] = z
                                pixels[i] = {min(floor(r * light), 255), min(floor(g * light), 255), min(floor(b * light), 255)}
                            end
                        end
                    end
                end
                budget.pause()
            end
        end
    end
    return pixels
end

local function le32(value)
    return string.char(value % 256, floor(value / 256) % 256, floor(value / 65536) % 256, floor(value / 16777216) % 256)
end

-- Pixels as a DDS file with see-through ground: Windower draws it as it is.
local function dds(pixels)
    local out = {'DDS ', le32(124), le32(0x100F), le32(SIZE), le32(SIZE), le32(SIZE * 4), le32(0), le32(0), ('\0'):rep(44),
                 le32(32), le32(0x41), le32(0), le32(32), le32(0xFF0000), le32(0xFF00), le32(0xFF), le32(0xFF000000),
                 le32(0x1000), ('\0'):rep(16)}
    local row = {}
    for y = 0, SIZE - 1 do
        for x = 0, SIZE - 1 do
            local p = pixels[y * SIZE + x]
            row[x + 1] = p and string.char(p[3], p[2], p[1], 255) or '\0\0\0\0'
        end
        out[#out + 1] = table.concat(row)
        budget.pause()
    end
    return table.concat(out)
end

-- The picture of a model file's contents, as the contents of a DDS file; nil when there's nothing to draw.
function model.picture(data)
    local found = chunks(data)
    local textures, pose, bones, triangles = {}, {}, nil, {}
    for _, chunk in ipairs(found) do
        if chunk[2] == 0x20 then
            local width, height, pixel = texture(chunk[3])
            if width then textures[chunk[3]:sub(2, 17)] = {width, height, pixel} end
        elseif chunk[2] == 0x2B and chunk[1]:sub(1, 3) == 'idl' then
            idle(chunk[3], pose)
        end
    end
    for _, chunk in ipairs(found) do
        if chunk[2] == 0x29 then bones = skeleton(chunk[3], pose) break end
    end
    if not bones then return nil end
    for _, chunk in ipairs(found) do
        if chunk[2] == 0x2A then mesh(chunk[3], bones, triangles) end
    end
    if not triangles[1] then return nil end
    local pixels = draw(triangles, textures)
    if not next(pixels) then return nil end
    return dds(pixels)
end

local numbers                   -- name -> {usual model, [zone] = another}, from db/models.lua
local made = {}                 -- model -> the picture's path, or false when there is none
local wanted, job, making       -- {number, folder}, its coroutine, and what that draws

-- The model of a monster in a zone, nil when it has none of its own (one built from equipment parts).
function model.of(name, zone)
    if numbers == nil then
        local chunk = loadfile(windower.addon_path .. 'db/models.lua')
        numbers = chunk and chunk() or {}
    end
    local found = numbers[name]
    return found and (found[zone] or found[1])
end

-- The picture of a model: its path, false when it can't be made, nil while it is still to be drawn.
function model.image(number, folder)
    if made[number] == nil then wanted = {number, folder} end
    return made[number]
end

local function make(number, folder)
    local data = map.dat(model.file(number))
    local picture = data and model.picture(data)
    if not picture then return false end
    local path = ('%smodel-%d.dds'):format(folder, number)
    local file = io.open(path, 'wb')
    if not file then return false end
    file:write(picture)
    file:close()
    return path
end

-- A slice of the drawing, once a frame. True when a picture is done, then also with the error if it failed.
function model.work(slice)
    if not job then
        if not wanted then return false end
        local number, folder = wanted[1], wanted[2]
        wanted, making = nil, number
        if made[number] ~= nil then return false end
        job = coroutine.create(function() return make(number, folder) end)
    end
    budget.job, budget.since, budget.slice = job, os.clock(), slice
    local ok, result = coroutine.resume(job)
    if coroutine.status(job) ~= 'dead' then return false end
    job = nil
    made[making] = ok and result
    return true, not ok and result or nil
end

return model
