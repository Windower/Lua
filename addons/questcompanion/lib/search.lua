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

-- Finds zones, monsters, people and quests by a part of their name, and says where they are
-- (quest-compass's questcompass/search.py).
local map = require('lib/map')
local story = require('lib/story')
local travel = require('lib/travel')
local route = require('lib/route')
local links = require('lib/links')

local search = {}

local LIMIT = 40
local NEAR = 50             -- yalms: how close together spawn points count as one crowd
local DOTS = 250            -- so many dots on one map, so the window stays quick
local KINDS = {zone = {1, 'Zone'}, quest = {2, 'Quest or mission'}, monster = {3, 'Monster'}, person = {4, 'NPC'}}
local KEYS = {monster = 'm', person = 'p'}

local folder                -- of the add-on
local data, names, zones = nil, nil, {}
local last = {}             -- what was looked for and found last: a redraw asks again

local function load(path)
    local chunk = loadfile(folder .. path)
    return chunk and chunk()
end

function search.init(addon_path) folder = addon_path end

-- For comparing: small letters, without the signs nobody types. Ku'Jhu and kujhu are the same.
local function plain(text)
    text = text:lower():gsub("'", ''):gsub('\226\128\153', ''):gsub('%.', '')
    return (text:gsub('[^%w\128-\255]+', ' '):gsub('^ ', ''):gsub(' $', ''))
end

local function zone_name(id) return travel.zone_name(id) end

local function levels(low, high)
    if high == 0 then return '' end
    return low == high and 'level ' .. low or ('level %d to %d'):format(low, high)
end

-- What one zone holds: {m = monsters, p = people}.
local function in_zone(zone)
    if zones[zone] == nil then zones[zone] = load(('db/zones/%d.lua'):format(zone)) or {m = {}, p = {}} end
    return zones[zone]
end
search.in_zone = in_zone

-- {kind, key, title, plain, where}: where is a list of {zone, low, high, count}.
local function index()
    if names then return names end
    data = load('db/found.lua') or {monsters = '', people = '', pageless = {}}
    names = {}
    local by_name = {}
    for _, id in ipairs(travel.zones()) do
        local name = zone_name(id)
        if name then
            if not by_name[name] then
                by_name[name] = {kind = 'zone', title = name, plain = plain(name), where = {}}
                names[#names + 1] = by_name[name]
            end
            local where = by_name[name].where
            where[#where + 1] = {zone = id, low = 0, high = 0, count = 0}
        end
    end
    for kind, text in pairs({monster = data.monsters, person = data.people}) do
        for name, where in text:gmatch('([^\t\n]+)\t([^\n]*)') do
            names[#names + 1] = {kind = kind, title = name, plain = plain(name), places = where}
        end
    end
    for _, quest in ipairs(story.list()) do
        names[#names + 1] = {kind = 'quest', title = quest.name, plain = plain(quest.name), quest = quest}
    end
    return names
end

-- Where a name is: a list of {zone, low, high, count}, worked out when first asked.
local function where(entry)
    if not entry.where then
        entry.where = {}
        for zone, low, high, count in entry.places:gmatch('(%d+):(%d+):(%d+):(%d+)') do
            entry.where[#entry.where + 1] = {zone = tonumber(zone), low = tonumber(low), high = tonumber(high), count = tonumber(count)}
        end
    end
    return entry.where
end

-- The small line under a name in the list.
local function note(entry)
    if entry.kind == 'quest' then return KINDS.quest[2] .. ', ' .. entry.quest.label end
    if entry.kind == 'zone' then return KINDS.zone[2] end
    local found = where(entry)
    local parts = {KINDS[entry.kind][2]}
    if entry.kind == 'monster' then
        local low, high = nil, 0
        for _, known in ipairs({true, false}) do       -- the zones where its places are known count first
            for _, at in ipairs(found) do
                if at.high > 0 and (not known or at.count > 0) then
                    low, high = math.min(low or at.low, at.low), math.max(high, at.high)
                end
            end
            if high > 0 then break end
        end
        if high > 0 then parts[#parts + 1] = levels(low, high) end
    end
    parts[#parts + 1] = #found == 1 and (zone_name(found[1].zone) or 'zone ' .. found[1].zone) or #found .. ' zones'
    return table.concat(parts, ', ')
end

-- The best matches for what was typed. here: your zone, whose names come first among equals.
function search.find(text, here)
    local whole = plain(text or '')
    if whole == '' then return {} end
    if last.text == whole and last.here == here then return last.found end
    local words = {}
    for word in whole:gmatch('%S+') do words[#words + 1] = word end
    local found = {}
    for _, entry in ipairs(index()) do
        local name, match = entry.plain, true
        for _, word in ipairs(words) do
            if not name:find(word, 1, true) then match = false break end
        end
        if match then
            local starts, every = ' ' .. name, true
            for _, word in ipairs(words) do
                if not starts:find(' ' .. word, 1, true) then every = false end
            end
            local rank = name == whole and 0 or name:sub(1, #whole) == whole and 1 or every and 2 or 3
            local near = 1
            if entry.kind ~= 'quest' then
                for _, at in ipairs(where(entry)) do
                    if at.zone == here and (entry.kind == 'zone' or at.count > 0) then near = 0 end
                end
            end
            found[#found + 1] = {entry = entry, order = {rank, near, KINDS[entry.kind][1], #name, name}}
        end
    end
    table.sort(found, function(a, b)
        for index, value in ipairs(a.order) do
            if value ~= b.order[index] then return value < b.order[index] end
        end
        return a.entry.title < b.entry.title
    end)
    local out = {}
    for index = 1, math.min(#found, LIMIT) do
        local entry = found[index].entry
        out[index] = {kind = entry.kind, name = entry.title, quest = entry.quest, note = note(entry), entry = entry}
    end
    last = {text = whole, here = here, found = out}
    return out
end

-- The zones a name is in, yours first, then those with the most places.
function search.zones(row, here)
    local out = {}
    for _, at in ipairs(where(row.entry)) do out[#out + 1] = {zone = at.zone, count = at.count, name = zone_name(at.zone) or 'zone ' .. at.zone} end
    table.sort(out, function(a, b)
        if (a.zone == here) ~= (b.zone == here) then return a.zone == here end
        if a.count ~= b.count then return a.count > b.count end
        return a.name < b.name
    end)
    return out
end

-- The places of a monster or person in a zone: a list of {x, north, height}, and its levels.
local function places(kind, name, zone)
    local found = in_zone(zone)[KEYS[kind] or '']
    local entry = found and found[name]
    if not entry then return {} end
    local out = {}
    for x, north, height in (kind == 'monster' and entry.at or entry):gmatch('([^,;]+),([^,;]+),([^,;]+)') do
        out[#out + 1] = {tonumber(x), tonumber(north), tonumber(height)}
    end
    return out, kind == 'monster' and entry.low or 0, kind == 'monster' and entry.high or 0
end

-- A place as a spot to walk to, nil when there is no such place or its map is not known.
function search.spot(zone, spot)
    local kind, name, number = spot:match('^(%a+):(.*):(%d+)$')
    local at = kind and places(kind, name, zone)[tonumber(number)]
    if not at then return nil end
    local there = route.place(zone, at, at[3], name)
    if not there then return nil end
    local x, y = map.to_map(map.zone(zone)[there.map], at[1], at[2])
    local column, row = math.floor((x - 16) / 32), math.floor((y - 16) / 32)
    if column >= 0 and column < 15 and row >= 0 and row < 15 then
        there.label = ('%s, %s-%d%s'):format(name, string.char(65 + column), row + 1,
                                              #map.zone(zone) > 1 and (' (map %d)'):format(there.map) or '')
    end
    return there
end

-- The maps of one zone for the map window, the one with the most places first.
function search.maps(kind, name, zone)
    local maps = map.zone(zone) or {}
    local found, low, high = places(kind, name, zone)
    local by_map, order = {}, {}
    local function of(number)
        if not by_map[number] then
            by_map[number] = {}
            order[#order + 1] = number
        end
        return by_map[number]
    end
    if kind == 'zone' then
        for number = 1, #maps do of(number) end
    end
    for index, at in ipairs(found) do
        local number = route.map_of(zone, at, at[3])
        if number then
            local list = of(number)
            list[#list + 1] = index
        end
    end
    table.sort(order, function(a, b)
        if #by_map[a] ~= #by_map[b] then return #by_map[a] > #by_map[b] end
        return a < b
    end)
    local named = zone_name(zone) or 'zone ' .. zone
    local can = false      -- whether a way into the zone is known
    for _, id in ipairs(travel.zones()) do can = can or id == zone end
    local out = {}
    for _, number in ipairs(order) do
        local list, dots, counts, squares = by_map[number], {}, {}, {}
        for _, index in ipairs(list) do
            local x, y = map.to_map(maps[number], found[index][1], found[index][2])
            if #dots < DOTS then dots[#dots + 1] = {x, y} end
            local column, row = math.floor((x - 16) / 32), math.floor((y - 16) / 32)
            if column >= 0 and column < 15 and row >= 0 and row < 15 then
                local cell = ('%s-%d'):format(string.char(65 + column), row + 1)
                if not counts[cell] then counts[cell] = 0 squares[#squares + 1] = cell end
                counts[cell] = counts[cell] + 1
            end
        end
        table.sort(squares, function(a, b)
            if counts[a] ~= counts[b] then return counts[a] > counts[b] end
            return a < b
        end)
        local title = #maps > 1 and (', map %d of %d'):format(number, #maps) or ''
        local text = named .. title .. '.'
        if kind ~= 'zone' then
            local level = levels(low, high)
            text = ('%s%s%s: %d %s%s%s. Not checked in the game.'):format(named, title, level ~= '' and ', ' .. level or '', #list,
                kind == 'monster' and 'spawn point' or 'place', #list == 1 and '' or 's',
                squares[1] and ', most at ' .. table.concat(squares, ', ', 1, math.min(#squares, 3)) or '')
        end
        -- A route ends where there are many: the place with the most others around it.
        local go, to
        if can then
            local best, best_count
            for _, index in ipairs(list) do
                local close = 0
                for _, other in ipairs(list) do
                    if (found[index][1] - found[other][1]) ^ 2 + (found[index][2] - found[other][2]) ^ 2 < NEAR * NEAR then close = close + 1 end
                end
                if not best_count or close > best_count then best, best_count = index, close end
            end
            local spot = best and ('%s:%s:%d'):format(kind, name, best)
            spot = spot and search.spot(zone, spot) and spot or nil
            go, to = {zone = zone, spot = spot}, spot and name .. ', ' .. named or named
        end
        out[#out + 1] = {zone = zone, map = number, dots = dots, boxes = {}, text = text, go = go, to = to}
    end
    return out
end

-- The page on BG Wiki, nil for a name without one.
function search.url(name)
    index()
    if not data.pageless[name] then return links.address(name) end
end

-- Spawn points on one map of a zone of the Notorious Monsters, and of the monsters that can be above this level
-- (nil: not known, so only the former). The former come first. Those of Campaign battles are left out.
function search.dangers(zone, level, number)
    local out, rest = {}, {}
    for name, monster in pairs(in_zone(zone).m or {}) do
        if not monster.campaign and (monster.nm or level and monster.high > level) then
            local label = monster.high == 0 and name or name .. ', ' .. levels(monster.low, monster.high)
            for _, at in ipairs(places('monster', name, zone)) do
                if route.map_of(zone, at, at[3]) == number then
                    local list = monster.nm and out or rest
                    list[#list + 1] = {at = at, nm = monster.nm or false, label = label}
                end
            end
        end
    end
    table.sort(rest, function(a, b)
        if a.at[1] ~= b.at[1] then return a.at[1] < b.at[1] end
        return a.at[2] < b.at[2]
    end)
    for _, danger in ipairs(rest) do out[#out + 1] = danger end
    return out
end

function search.forget() last = {} end

return search
