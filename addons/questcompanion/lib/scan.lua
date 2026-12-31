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

-- Gathering points the game has loaded around you (about 50 yalms), for a step that asks for one. Every spot where one
-- was seen is kept, for all characters: the points move between set spots, so an old one is still worth a look.
local floors = require('lib/floors')
local store = require('lib/store')

local scan = {}

local path              -- the file in the add-on's data folder
local spots             -- zone -> name -> "x y" -> {x, y, floor}, read when first needed
local live = {}         -- the spots with a point loaded now: "x y" -> true
local of, shown         -- what is scanned for, and where; what the marks were last

function scan.init(file) path, spots = file, nil end

function scan.forget() live, of, shown = {}, nil, nil end

local function known(zone, name)
    spots = spots or store.load(path)
    spots[zone] = spots[zone] or {}
    spots[zone][name] = spots[zone][name] or {}
    return spots[zone][name]
end

-- name: what the points are called. True when the marks changed.
function scan.look(zone, name)
    of, live = {zone, name}, {}
    local here, added = known(zone, name), false
    for _, mob in pairs(windower.ffxi.get_mob_array()) do
        if mob.name == name and mob.valid_target and (mob.x ~= 0 or mob.y ~= 0) then
            local key = ('%.0f %.0f'):format(mob.x, mob.y)
            local floor = floors.at(zone, mob.x, mob.y, mob.z or 0)
            -- Keep the original key for the first floor, including spots saved by older versions.
            if here[key] and floor and here[key].floor and here[key].floor ~= floor then
                key = key .. ' ' .. floor
            end
            live[key] = true
            if not here[key] then
                here[key], added = {x = mob.x, y = mob.y, floor = floor}, true
            elseif floor and not here[key].floor then
                here[key].floor, added = floor, true
            end
        end
    end
    if added then store.save(path, spots) end
    local parts = {zone, name}
    for key, spot in pairs(here) do parts[#parts + 1] = key .. ':' .. tostring(spot.floor) .. tostring(live[key]) end
    table.sort(parts, function(a, b) return tostring(a) < tostring(b) end)
    local now = table.concat(parts, ',')
    local changed = now ~= shown
    shown = now
    return changed
end

-- The spots to mark for what was looked for last: {x, y, floor, live}.
function scan.points()
    local out = {}
    if not of then return out end
    for key, spot in pairs(known(of[1], of[2])) do
        out[#out + 1] = {x = spot.x, y = spot.y, floor = spot.floor, live = live[key] == true}
    end
    return out
end

return scan
