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

-- Names in the guide's texts that can be clicked, and what each offers: a port of the links of quest-compass
-- (questcompass/wiki.py, guide.py and ui/app.js): keep them the same.
local map = require('lib/map')
local story = require('lib/story')
local travel = require('lib/travel')
local ui = require('lib/ui')

local links = {}
local BASE = 'https://www.bg-wiki.com/ffxi/'
local data, known, routes, sellers, zones, built_for

local function load()
    if data == nil then
        local chunk = loadfile(windower.addon_path .. 'db/links.lua')
        data = chunk and chunk() or {names = {}, pages = {}, quests = {}, spawns = {}, sources = {}}
    end
    return data
end

function links.url(name)
    name = load().pages[name] or name
    name = name:gsub('%[S%]', '(S)'):gsub(' ', '_')
    return BASE .. name:gsub("[^%w_%.%-~%(%)',!]", function(c) return ('%%%02X'):format(c:byte()) end)
end

local function zone_name(res, id)
    local found = res and res.zones[id]
    return found and found.en
end

local function maps_of(zone) return map.zone(zone) or {} end

-- A spot the steps point at, when the game has its map.
local function spot_of(zone, name)
    local spot = (story.places()[zone] or {})[name]
    return spot and maps_of(zone)[spot.map] and spot or nil
end

-- The first word of a name, or its first character: what names are looked up by.
local function key(text, at) return text:match('^%w+', at) or text:sub(at or 1, at or 1) end

-- The names that are links, and where a route can lead for them: {zone, spot}. The zones' names are the game's.
local function build(res)
    if known and built_for == res then return end
    built_for, known, routes, sellers, zones = res, {}, {}, {}, {}
    local names, all = {}, {}
    for _, name in ipairs(load().names) do names[name] = true end
    for name in pairs(data.quests) do all[name] = true end
    for _, id in ipairs(travel.zones()) do
        local name = zone_name(res, id)
        if name then
            routes[name], names[name], zones[name] = {{zone = id}}, true, true
        end
    end
    local spots = {}
    for zone, place in pairs(story.places()) do
        for id, spot in pairs(place) do spots[#spots + 1] = {zone = zone, spot = id, label = spot.label} end
    end
    table.sort(spots, function(a, b) return a.zone < b.zone or a.zone == b.zone and a.spot < b.spot end)
    for _, found in ipairs(spots) do
        local who = found.label:match('^[^,]*')
        if names[who] and spot_of(found.zone, found.spot) then
            routes[who] = routes[who] or {}
            table.insert(routes[who], {zone = found.zone, spot = found.spot})
        end
    end
    for item, list in pairs(data.sources) do
        local found, shops = {}, {}
        for _, to in ipairs(list) do
            if spot_of(to[1], to[2]) then
                found[#found + 1] = {zone = to[1], spot = to[2]}
                if to[3] then shops[#shops + 1] = {to[1], to[2], note = to[3]} end       -- a shop says what to expect
            end
        end
        sellers[item] = shops[1] and shops or nil
        routes[item] = found[1] and found or nil
    end
    for name in pairs(names) do all[name] = true end
    for name in pairs(all) do
        local first = key(name)
        known[first] = known[first] or {}
        table.insert(known[first], name)
    end
    for _, list in pairs(known) do table.sort(list, function(a, b) return #a > #b end) end
    links.names = names
end

function links.routes(res, name)
    build(res)
    return routes[name] or {}
end

-- The NPCs that sell an item, as places a route can choose between: {zone, spot name, note = price and limits}.
function links.sellers(res, name)
    build(res)
    return sellers[name]
end

local CALLED_WORDS = {'mission', 'missions', 'quest', 'quests'}
-- Whether the words before a name say it is a quest or mission.
local function called(before)
    local text = before:lower()
    if text:find('next is $') then return true end
    for _, word in ipairs(CALLED_WORDS) do
        for _, ending in ipairs({' $', ', $', ' is $', ' called $', ' is, $', ' called, $'}) do
            if text:find(word .. ending) then return true end
        end
    end
    return false
end

-- Whether a link with this name has something to offer, read as a quest or not.
local function address(name, as_quest)
    if links.names[name] then return true end
    return as_quest and data.quests[name] ~= nil
end

-- The names in a text: {from, to, name, as_quest}.
function links.find(res, text)
    build(res)
    local found, at = {}, 1
    local same = text:gsub('%(S%)', '[S]')       -- the wiki writes (S)
    while at <= #same do
        local next_at = at + 1
        if at == 1 or not same:sub(at - 1, at - 1):find("[%w']") then
            for _, name in ipairs(known[key(same, at)] or {}) do
                local to = at + #name - 1
                if same:sub(at, to) == name and not same:find('^%w', to + 1) and not same:find('^ %[S%]', to + 1) then
                    local quest = data.quests[name]
                    local as_quest = quest ~= nil and (not (quest.strict or zones[name]) or called(same:sub(1, at - 1)))
                    if address(name, as_quest) then
                        found[#found + 1] = {at, to, name = name, as_quest = as_quest}
                        next_at = to + 1
                        break
                    end
                end
            end
        end
        at = next_at
    end
    return found
end

-- The quests and missions a link opens, the one in view left out.
function links.quests(name, shown)
    local out = {}
    for _, to in ipairs(load().quests[name] and data.quests[name].to or {}) do
        if to[1] ~= shown then out[#out + 1] = {id = to[1], label = to[2]} end
    end
    return out
end

-- 'done' when a quest the link opens is completed, else 'now' when you are on one, as the game says.
function links.state(name, shown, progress)
    local state
    story.list()
    for _, to in ipairs(links.quests(name, shown)) do
        local quest = story.by_id[to.id]
        if quest then
            if story.completed(quest, progress) then return 'done' end
            if story.active(quest, progress) then state = 'now' end
        end
    end
    return state
end

function links.address(name)
    local quest = load().quests[name]
    return quest and quest.url or links.url(name)
end

local function square(x, y)
    return {16 + math.floor((x - 16) / 32) * 32, 16 + math.floor((y - 16) / 32) * 32}
end

local function cell_name(x, y)
    local column, row = math.floor((x - 16) / 32), math.floor((y - 16) / 32)
    if column < 0 or column >= 15 or row < 0 or row >= 15 then return nil end
    return ('%s-%d'):format(string.char(65 + column), row + 1)
end

local function label(res, to)
    local name = zone_name(res, to.zone) or 'zone ' .. to.zone
    local spot = to.spot and spot_of(to.zone, to.spot)
    return spot and spot.label .. ', ' .. name or name
end

links.label = label

-- A map for each zone a monster appears in. Not for zones with more maps: we don't know which one.
function links.spawns(res, name)
    build(res)
    local out = {}
    for _, place in ipairs(data.spawns[name] or {}) do
        local zone = place.zone
        local maps = maps_of(zone)
        if #maps == 1 then
            local dots, counts, squares = {}, {}, {}
            for x, north in place.at:gmatch('([^,;]+),([^,;]+)') do
                local at = {map.to_map(maps[1], tonumber(x), tonumber(north))}
                dots[#dots + 1] = at
                local cell = cell_name(at[1], at[2])
                if cell then
                    if not counts[cell] then counts[cell] = 0 squares[#squares + 1] = cell end
                    counts[cell] = counts[cell] + 1
                end
            end
            local first = {}
            for index, cell in ipairs(squares) do first[cell] = index end
            table.sort(squares, function(a, b)
                if counts[a] ~= counts[b] then return counts[a] > counts[b] end
                return first[a] < first[b]
            end)
            while #squares > 3 do squares[#squares] = nil end
            -- The known spot in this zone, or else the zone itself.
            local go
            for _, to in ipairs(routes[name] or {}) do
                if to.zone == zone then go = to break end
            end
            local zone_called = zone_name(res, zone) or 'zone ' .. zone
            go = go or routes[zone_called] and routes[zone_called][1]
            local low, high = place.level[1], place.level[2]
            out[#out + 1] = {zone = zone, map = 1, dots = dots, boxes = {}, go = go, to = go and label(res, go),
                             text = ('%s, level %s. %d spawn points, most at %s. Not checked in the game.'):format(
                                 zone_called, low == high and low or low .. ' to ' .. high, #dots, table.concat(squares, ', '))}
        end
    end
    return out
end

local function cell_center(cell)
    return 32 + 32 * (cell:byte() - 65), 32 * tonumber(cell:sub(3))
end

-- The maps behind a link, for looking only: one for each place it can mean, and each map of a zone named as a
-- whole. step: the step the link stands in, whose squares are marked. here, floor: your zone and map, shown first.
function links.maps(res, name, step, here, floor)
    build(res)
    local marked_in = {}
    if step then
        for _, place in ipairs(step.places or {{step.zone, step.spot}}) do
            if place[1] and place[2] then marked_in[#marked_in + 1] = {zone = place[1], spot = place[2]} end
        end
        for zone, spot in pairs(step.from or {}) do marked_in[#marked_in + 1] = {zone = zone, spot = spot} end
    end
    local words = step and table.concat({step.title or '', step.note or '', step.text or ''}, '. ') or ''
    local out = {}
    for _, to in ipairs(routes[name] or {}) do
        local maps = maps_of(to.zone)
        local found = {}
        for _, place in ipairs(to.spot and {to} or marked_in) do
            local spot = place.zone == to.zone and spot_of(place.zone, place.spot)
            if spot then found[#found + 1] = spot end
        end
        -- A zone named as a whole: every map of it. A spot: only its own.
        local first, last = 1, #maps
        if to.spot and found[1] then first, last = found[1].map, found[1].map end
        for number = first, last do
            local entry = maps[number]
            local dots, boxes, notes, written = {}, {}, {}, {}
            for _, spot in ipairs(found) do
                if spot.map == number then
                    local x, y = map.to_map(entry, spot.world[1], spot.world[2])
                    dots[#dots + 1] = {x, y}
                    if cell_name(x, y) then boxes[#boxes + 1] = square(x, y) end
                end
            end
            local zone_called = zone_name(res, to.zone) or 'zone ' .. to.zone
            if not to.spot and not found[1] and #maps == 1 then      -- with more maps we can't tell which one is meant
                local plain = zone_called:gsub('%W', '%%%0')
                local seen = {}
                for _, pattern in ipairs({', ', ' %('}) do
                    for cell in words:gmatch(plain .. pattern .. '([A-O]%-%d%d?)%f[%W]') do
                        local row = tonumber(cell:sub(3))
                        if not seen[cell] and row >= 1 and row <= 15 then seen[cell] = true written[#written + 1] = cell end
                    end
                end
                table.sort(written)
                for _, cell in ipairs(written) do boxes[#boxes + 1] = square(cell_center(cell)) end
            end
            local title = label(res, to) .. (#maps > 1 and (', map %d of %d'):format(number, #maps) or '')
            for _, spot in ipairs(found) do
                if spot.map == number and not title:find(spot.label, 1, true) then notes[#notes + 1] = spot.label end
            end
            for _, cell in ipairs(written) do notes[#notes + 1] = cell end
            out[#out + 1] = {zone = to.zone, map = number, dots = dots, boxes = boxes, go = to, to = label(res, to),
                             text = notes[1] and title .. '. ' .. table.concat(notes, '. ') .. '.' or title .. '.'}
        end
    end
    -- Start with a marked map, or else the one you are on.
    local function rank(m)
        return (m.boxes[1] and 0 or 4) + ((m.zone == here and m.map == floor) and 0 or 2) + (m.zone == here and 0 or 1)
    end
    for index, m in ipairs(out) do m.order = index end
    table.sort(out, function(a, b)
        if rank(a) ~= rank(b) then return rank(a) < rank(b) end
        return a.order < b.order
    end)
    return out
end

return links
