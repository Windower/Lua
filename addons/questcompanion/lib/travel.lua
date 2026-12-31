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

-- The fastest way to another zone, over zone lines and the teleporters this character has.
-- A port of questcompass/travel.py; its data is in db/travel.lua and db/walks.lua.
local budget = require('lib/budget')
local roads = require('lib/roads')

local RUN = 5 / 1.4             -- yalms per second in a straight line, with a margin because paths are never straight
local PATH = 5 / 1.1            -- and along a measured path, with a margin for steering
local GAP = 600                 -- seconds extra where the measured ground has no way
local LINE, MENU, CAST = 10, 20, 40
local UNSURE, HASSLE, GIL = 180, 10, 10
local WARP = 'warp'

local travel = {UNSURE = UNSURE, WARP = WARP}

local data, walks_data
local nodes, heights, by_zone, edges, desks, desk_of, arrive, signs, points, ships, by_kind, group
local measured, zone_roads = {}, {}
local seconds_of, cache, cached = {}, {}, 0
local kept_walks = 0

-- Set by the add-on: the game's name of a zone, and the names of the doors the story has opened.
travel.zone_name = function(zone) return 'zone ' .. zone end
travel.opened = function() return {} end

local open = {}

local function load(path)
    local chunk = loadfile(windower.addon_path .. path)
    return chunk and chunk()
end

local function node(zone, at, height)
    local index = #nodes + 1
    nodes[index], heights[index] = {zone, at[1], at[2]}, height
    by_zone[zone] = by_zone[zone] or {}
    table.insert(by_zone[zone], index)
    return index
end

local function edge(a, b, kind, point)
    edges[a] = edges[a] or {}
    table.insert(edges[a], {b, kind, point})
end

function travel.load()
    if data then return data end
    data = load('db/travel.lua') or {points = {}, desks = {}, ships = {}, lines = {}, regions = {}, avoid = {}, entrances = {}, hints = {},
                                     walled = {}, kinds = {}, claim = {}, check = {}, menus = {}, warp_items = {}, short = {}, superwarp = {}}
    nodes, heights, by_zone, edges, desks, desk_of, arrive, signs, points, ships, by_kind, group = {}, {}, {}, {}, {}, {}, {}, {}, {}, data.ships, {}, {}
    local one = {}
    for _, kind in ipairs(data.kinds) do one[kind.kind] = kind.one end
    data.one, data.list = one, {}       -- list: every teleporter, in the data's order
    for _, p in ipairs(data.points) do
        -- Both ends of a maw share an id, as do all Unity warps: you have them or you don't.
        p.own = p.own or p.id
        local at = node(p.zone, p.at, p.z)
        if p.kind == 'maw' then
            edge(node(p.other, p.at, p.z), at, 'maw', p)
            if not points[p.id] then points[p.id] = p data.list[#data.list + 1] = p end
        else
            points[p.id], arrive[p.id] = p, at
            data.list[#data.list + 1] = p
            if p.kind == 'home' or p.kind == 'guide' or p.kind == 'waypoint' then
                desks[p.kind] = desks[p.kind] or {}
                table.insert(desks[p.kind], at)
                signs[at] = one[p.kind] .. (p.kind == 'home' and ' ' .. p.label or '')
            end
        end
    end
    for _, d in ipairs(data.desks) do
        local at = node(d.zone, d.at, d.z)
        desks[d.kind] = desks[d.kind] or {}
        table.insert(desks[d.kind], at)
        signs[at] = d.name
        if d.kind == 'runic' then
            for _, p in ipairs(data.list) do
                if p.kind == 'runic' then edge(arrive[p.id], at, 'runic', p) end
            end
        end
    end
    desks.rune = desks.waypoint
    for _, kind in ipairs({'home', 'guide', 'waypoint', 'campaign', 'outpost', 'unity', 'runic', 'rune'}) do
        for _, at in ipairs(desks[kind] or {}) do
            desk_of[at] = desk_of[at] or {}
            table.insert(desk_of[at], kind)
        end
    end
    for _, s in ipairs(ships) do
        s.kind, s.own = 'ship', s.id
        local a, b = node(s.from, s.at, s.z), node(s.to, s.to_at, s.to_z)
        edge(a, b, 'ship', s)
        edge(b, a, 'ship', s)
    end
    local avoided = {}
    for _, pair in ipairs(data.avoid) do avoided[pair[1] .. ':' .. pair[2]] = true end
    for _, l in ipairs(data.lines) do
        if not avoided[l[1] .. ':' .. l[4]] then
            edge(node(l[1], {l[2], l[3]}, l[7]), node(l[4], {l[5], l[6]}, l[8]), 'line', l[9] and {name = l[9]})
        end
    end
    -- Ways in that the story opens, which the server's zone lines lack.
    for _, e in ipairs(data.entrances) do
        edge(node(e.from, e.at, e.at[3]), node(e.to, e.arrive, e.arrive[3]), 'line', e)
    end
    for _, p in ipairs(data.list) do
        if arrive[p.id] then
            if p.kind == 'home' then group[arrive[p.id]] = p.group end
            by_kind[p.kind] = by_kind[p.kind] or {}
            table.insert(by_kind[p.kind], p)
        end
    end
    budget.pause()
    return data
end

-- The zones there is a way into or out of.
function travel.zones()
    travel.load()
    local out = {}
    for zone in pairs(by_zone) do out[#out + 1] = zone end
    table.sort(out)
    return out
end

function travel.node(index) return nodes[index], heights[index] end
function travel.sign(index) return signs[index] end
function travel.point(id) travel.load() return points[id] end
function travel.arrives(id) travel.load() return arrive[id] ~= nil end

-- What lib/collect.lua walks over.
function travel.graph()
    travel.load()
    return {nodes = nodes, by_zone = by_zone, edges = edges, desks = desks, desk_of = desk_of, arrive = arrive, by_kind = by_kind}
end

-- Walking -----------------------------------------------------------------------------------------------------------

function travel.roads(zone)
    if zone_roads[zone] == nil then
        local lines = load(('db/roads/%d.lua'):format(zone))
        zone_roads[zone] = lines and roads.new(lines) or false
    end
    return zone_roads[zone] or nil
end

-- Can you walk between two points (x, north) of a zone, without leaving it? True when we don't know better.
function travel.reaches(zone, a, b)
    if not travel.load().walled[zone] then return true end
    local lines = travel.roads(zone)
    return not lines or lines:reaches(a, b)
end

local function key_of(x, north) return ('%.2f,%.2f'):format(x, north) end

local function walks(zone)
    if measured[zone] == nil then
        walks_data = walks_data or load('db/walks.lua') or {}
        local found, table_of = {}, walks_data[zone]
        if table_of then
            local from, to, yalms = roads.rows(table_of.from), roads.rows(table_of.to), roads.rows(table_of.yalms)
            for i, a in ipairs(from) do
                for j, b in ipairs(to) do
                    local value = yalms[i][j]
                    found[key_of(a[1], a[2]) .. '|' .. key_of(b[1], b[2])] = value < 0 and math.huge or value
                end
                budget.pause()
            end
        end
        measured[zone] = found
    end
    return measured[zone]
end

-- Time to walk between two points {x, north} of a zone, nil when you can't: measured, else along the lines, else a guess.
function travel.seconds(zone, a, b)
    if not (a[1] and a[2] and b[1] and b[2]) then return 0 end
    if not travel.reaches(zone, a, b) then return nil end
    local yalms = walks(zone)[key_of(a[1], a[2]) .. '|' .. key_of(b[1], b[2])]
    if not yalms then
        local lines = travel.roads(zone)
        yalms = lines and lines:length(a, b)
    end
    local straight = roads.dist(a, b)
    if not yalms then return straight / RUN end
    if yalms == math.huge then return straight / RUN + GAP end
    return math.max(yalms, straight) / PATH
end

-- What this character has -------------------------------------------------------------------------------------------

local function bytes(hex)
    return ((hex or ''):gsub('%x%x', function(pair) return string.char(tonumber(pair, 16)) end))
end

local function bit_of(mask, bit)
    return math.floor(mask:byte(math.floor(bit / 8) + 1) / 2 ^ (bit % 8)) % 2 == 1
end

local function either(a, b)
    local out, x, y = 0, a, b
    for bit = 0, 7 do
        if x % 2 == 1 or y % 2 == 1 then out = out + 2 ^ bit end
        x, y = math.floor(x / 2), math.floor(y / 2)
    end
    return out
end

-- {kind = bits of the open places} from the menus the player opened.
local function from_menus(menus)
    local out = {}
    for kind, menu in pairs(data.menus) do
        for _, key in ipairs(menu.keys) do
            local seen = menus[key] and bytes(menus[key])
            -- For outposts another nation's teleporter doesn't count.
            if seen and #seen >= 32 and not (kind == 'outpost' and seen:byte(21) ~= seen:byte(22)) then
                local found = seen:sub(menu.start + 1)
                -- A bit means closed for outposts. A place stays open, so what any menu showed counts.
                local merged = {}
                for i = 1, #found do
                    local byte = kind == 'outpost' and 255 - found:byte(i) or found:byte(i)
                    merged[i] = string.char(out[kind] and out[kind]:byte(i) and either(byte, out[kind]:byte(i)) or byte)
                end
                out[kind] = table.concat(merged)
            end
        end
    end
    return out
end

local function carries(progress, list)
    for _, item in ipairs(list or {}) do
        if progress.gear and progress.gear[item] or (progress.items or {})[item] then return true end
    end
    return false
end

-- Can this character use a teleport spell now? nil when the game doesn't tell.
local function spell_state(p, progress)
    local held, spells = progress.key_items, progress.spells
    if carries(progress, p.no_key) then return true end
    if held and p.key and not held[p.key] then return false end
    if not spells or not held then return nil end
    if not (carries(progress, p.items) or spells[p.spell] and ((progress.jobs or {})[p.job] or 0) >= p.level) then return false end
    if p.key then return true end
    return nil      -- Retrace: the spell is there, but to which nation?
end

local function every()
    local all = {}
    for _, p in ipairs(data.list) do all[#all + 1] = p end
    for _, s in ipairs(ships) do all[#all + 1] = s end
    return all
end

-- {own id = {have = true, false or nil when unknown, game = read from the game}}
function travel.owned(progress, marks)
    travel.load()
    local raw, held = bytes(progress.teleports), progress.key_items
    local masks = from_menus(progress.menus or {})
    if #raw >= 56 then masks.home, masks.guide, masks.waypoint, masks.maw = raw:sub(1, 16), raw:sub(17, 32), raw:sub(33, 48), raw:sub(53, 56) end
    local unity = progress.unity
    if type(marks.unity) == 'boolean' then unity = marks.unity end
    local out = {}
    for _, p in ipairs(every()) do
        local own = p.own
        if not out[own] then
            local state = nil
            if p.free then state = true
            elseif p.kind == 'unity' and (not p.bit or not unity) then
                if unity == false then state = false elseif unity and not p.bit then state = true end
            elseif p.kind == 'spell' then state = spell_state(p, progress)
            elseif p.bit and masks[p.kind] and math.floor(p.bit / 8) < #masks[p.kind] then state = bit_of(masks[p.kind], p.bit)
            elseif p.key and held then state = held[p.key] == true
            elseif p.kind == 'ship' and not p.key then state = true
            end
            if type(marks[own]) == 'boolean' then out[own] = {have = marks[own], game = false}
            else out[own] = {have = state, game = state ~= nil} end
        end
    end
    local home = marks[WARP]
    out[WARP] = {game = false}
    if home and arrive[home] then out[WARP].have = true end
    return out
end

-- Teleporters in this zone, or anywhere when it is nil, that the player can claim and surely doesn't have.
function travel.claimable(zone, progress, marks)
    local owned, held, out = travel.owned(progress, marks), progress.key_items, {}
    for _, p in ipairs(data.list) do
        if (not zone or zone == p.zone) and data.claim[p.kind] then
            local missing
            if p.kind == 'spell' then       -- only the crystal is claimed here, not the spell
                missing = p.key and held and not held[p.key] and marks[p.own] ~= true
            else
                missing = owned[p.own].have == false
            end
            if missing and not (p.kind == 'waypoint' and held and not held[data.geomagnetron]) then out[#out + 1] = p end
        end
    end
    return out
end

-- name, cost of what can warp this character now; nil when nothing can.
function travel.warp(progress)
    travel.load()
    local ready = progress.warps
    if not ready then return 'Warp', 'Spell, ring or scroll' end
    for _, w in ipairs(data.warp_items) do
        if ready[w.item] and ready[w.item] <= os.time() then return w.name, w.cost end
    end
    if progress.spells and progress.spells[data.warp_spell] and ((progress.jobs or {})[data.warp_job] or 0) >= data.warp_level then
        return 'Warp spell', 'MP'
    end
    if (progress.items or {})[data.warp_scroll] then return 'Scroll of Instant Warp', '1 scroll' end
end

-- name, item, seconds left of the ring or cudgel that is ready first; nil when something can warp now, or none is cooling down.
function travel.cooldown(progress)
    travel.load()
    local best
    for _, w in ipairs(data.warp_items) do
        local left = ((progress.warps or {})[w.item] or 0) - os.time()
        if left > 0 and (not best or left < best[3]) then best = {w.name, w.item, left} end
    end
    if best and not travel.warp(progress) then return best[1], best[2], best[3] end
end

function travel.check(p)
    local kind = p.kind == 'spell' and not p.key and 'retrace' or p.own == 'unity' and 'member' or p.kind
    return data.check[kind]
end

function travel.title(p)
    local name = travel.zone_name
    local zone = p.zone and name(p.zone) or ''
    if p.kind == 'ship' then return ('%s: %s - %s'):format(p.name, name(p.from), name(p.to)) end
    if p.kind == 'maw' then return name(p.other) .. ' - ' .. zone end
    if p.kind == 'unity' then
        if p.own == 'unity' then return 'Unity warps' end
        local found, seen = {}, {}
        for _, q in ipairs(by_kind.unity) do
            if q.own == p.own and not seen[q.zone] then seen[q.zone] = true found[#found + 1] = name(q.zone) end
        end
        return 'Unity warps: ' .. table.concat(found, ', ')
    end
    local label = p.label or ''
    if p.kind == 'spell' then return ('%s (%s)'):format(label, zone) end
    if p.kind == 'home' then return zone .. ' ' .. label end
    return label ~= '' and zone .. ', ' .. label or zone
end

-- Every teleporter by kind, for the page where the player marks them, and the home points to warp to.
function travel.listing(progress, marks)
    local owned, groups, seen, homes = travel.owned(progress, marks), {}, {}, {}
    local all = every()
    for _, kind in ipairs(data.kinds) do
        local rows = {}
        for _, p in ipairs(all) do
            if p.kind == kind.kind and not seen[p.own] and not p.free then
                seen[p.own] = true
                rows[#rows + 1] = {id = p.own, name = travel.title(p), have = owned[p.own].have, game = owned[p.own].game}
            end
        end
        table.sort(rows, function(a, b) return a.name < b.name end)
        groups[#groups + 1] = {kind = kind.kind, name = kind.name, about = kind.about, rows = rows}
    end
    for _, p in ipairs(by_kind.home or {}) do homes[#homes + 1] = {name = travel.title(p), id = p.id} end
    table.sort(homes, function(a, b) return a.name < b.name end)
    return {groups = groups, homes = homes}
end

-- Finding the way ---------------------------------------------------------------------------------------------------

-- Whether a zone line can be taken: the doors that the story opens only once it has.
local function passable(line) return not line or not line.quest or open[line.name] end

travel.passable = passable
function travel.open_doors(progress) open = travel.opened(progress) end

-- What home points and survival guides are divided by.
local function cheapness(progress) return (progress.key_items or {})[data.rhapsody] and 5 or 1 end

-- Gil for one teleport. from: the group of the home point it starts at.
local function fare(kind, p, from, cheap)
    if kind == 'home' then
        if p.group and p.group ~= 0 and p.group == from then return 0 end
        return math.floor(p.cost / cheap)
    end
    return kind == 'guide' and math.floor(1000 / cheap) or 0
end

local function walk(a, b, start, goal)
    local from = a == 'start' and start or a == 'goal' and goal or nodes[a]
    local to = b == 'start' and start or b == 'goal' and goal or nodes[b]
    local key = ('%d:%s,%s:%s,%s'):format(from[1], tostring(from[2]), tostring(from[3]), tostring(to[2]), tostring(to[3]))
    local found = seconds_of[key]
    if found == nil then
        if kept_walks > 20000 then seconds_of, kept_walks = {}, 0 end
        found = travel.seconds(from[1], {from[2], from[3]}, {to[2], to[3]}) or false
        seconds_of[key], kept_walks = found, kept_walks + 1
    end
    return found or nil
end

-- Best way by time and gil from start to goal, both {zone, x, north} with x nil when unknown.
local function search(start, goal, allowed, marks, banned, cheap)
    -- Teleporters of a kind lead to one hub, and the hub to every place this character has.
    -- A home point hub per group: inside a group the teleport is free.
    local queue, done, hubs, count = roads.heap(), {}, {}, 0
    queue.push(0, 'start')
    while true do
        local cost, at, from = queue.pop()
        if not cost then break end
        if not done[at] then
            done[at] = {from = from and from[1], how = from and from[2], cost = cost}
            if at == 'goal' then break end
            count = count + 1
            if count % 10 == 0 then budget.pause() end
            local function go(to, seconds, kind, point, gil)
                if not done[to] then queue.push(cost + seconds + (gil or 0) / GIL, to, {at, {kind, point}}) end
            end
            local hub = hubs[at]
            if hub then
                for _, p in ipairs(by_kind[hub[1]] or {}) do
                    if allowed(p) then go(arrive[p.id], MENU, hub[1], p, fare(hub[1], p, hub[2], cheap)) end
                end
            else
                local here = at == 'start' and start or nodes[at]
                local how = done[at].how
                if here[1] == goal[1] then
                    local seconds = walk(at, 'goal', start, goal)
                    if seconds then go('goal', seconds, 'walk') end
                end
                if at == 'start' then
                    if not banned.spell then
                        for _, p in ipairs(by_kind.spell or {}) do
                            if allowed(p) then go(arrive[p.id], CAST, 'spell', p) end
                        end
                    end
                    if marks[WARP] and arrive[marks[WARP]] and not banned[WARP] then
                        go(arrive[marks[WARP]], CAST, WARP, points[marks[WARP]])
                    end
                end
                if not how or how[1] ~= 'walk' then
                    for _, other in ipairs(by_zone[here[1]] or {}) do
                        if other ~= at and (edges[other] or desk_of[other]) then
                            local seconds = walk(at, other, start, goal)
                            if seconds then go(other, seconds, 'walk') end
                        end
                    end
                end
                if at ~= 'start' then
                    for _, kind in ipairs(desk_of[at] or {}) do
                        if not banned[kind] then
                            local from_group = kind == 'home' and group[at] or nil
                            local name = kind .. ':' .. tostring(from_group)
                            hubs[name] = {kind, from_group}
                            go(name, 0, 'desk')
                        end
                    end
                    for _, e in ipairs(edges[at] or {}) do
                        local to, kind, p = e[1], e[2], e[3]
                        if kind == 'line' then
                            if passable(p) then go(to, LINE, 'line', p) end
                        elseif not banned[kind] and allowed(p) then
                            go(to, kind == 'ship' and p.wait + p.ride or MENU, kind, p, fare(kind, p, nil, cheap))
                        end
                    end
                end
            end
        end
    end
    if not done.goal then return nil end
    local path, at = {}, 'goal'
    while at ~= 'start' do
        local step = done[at]
        table.insert(path, 1, {step.from, step.how, at})
        at = step.from
    end
    return done.goal.cost, path, hubs       -- seconds, with the gil counted as time
end

-- {from node, kind, point, to node} of each leg, without walking and hubs.
local function legs_of(path, hubs)
    local legs, at = {}, nil
    for _, step in ipairs(path) do
        local from, kind, point, to = step[1], step[2][1], step[2][2], step[3]
        if kind == 'desk' then at = from
        elseif kind ~= 'walk' then
            legs[#legs + 1] = {from = hubs[from] and at or from, kind = kind, point = point, to = to}
        end
    end
    return legs
end

local function unsure_leg(legs, owned)
    for _, leg in ipairs(legs) do
        if leg.point and leg.kind ~= 'line' and leg.kind ~= WARP and owned[leg.point.own].have == nil then return leg.point end
    end
end

local function teleports(legs)
    local total = 0
    for _, leg in ipairs(legs) do
        if leg.kind ~= 'line' then total = total + 1 end
    end
    return total
end

-- Different ways to go, the best one first. Each: id, legs, seconds, paid, unsure (a teleporter or nil).
function travel.options(start, goal, progress, marks)
    travel.load()
    local owned = travel.owned(progress, marks)
    open = travel.opened(progress)
    if not travel.warp(progress) then       -- on cooldown, or nothing to warp with
        local rest = {}
        for k, v in pairs(marks) do
            if k ~= WARP then rest[k] = v end
        end
        marks = rest
    end
    local function rough(value) return value and math.floor(value / 15 + 0.5) * 15 end
    local key = {start[1], tostring(rough(start[2])), tostring(rough(start[3])), goal[1], tostring(goal[2]), tostring(goal[3]),
                 tostring(marks[WARP]), cheapness(progress)}
    -- Near a wall, a rounded position can lie on the other side.
    for _, at in ipairs(by_zone[start[1]] or {}) do
        key[#key + 1] = travel.reaches(start[1], {start[2], start[3]}, {nodes[at][2], nodes[at][3]}) and '1' or '0'
    end
    for _, p in ipairs(every()) do key[#key + 1] = tostring(owned[p.own].have) end
    for name in pairs(open) do key[#key + 1] = name end
    local unused = {}
    for kind in pairs(marks.unused or {}) do unused[#unused + 1] = kind end
    table.sort(unused)
    key[#key + 1] = '-' .. table.concat(unused, ',')
    key = table.concat(key, ' ')
    if cache[key] then return cache[key] end
    local cheap = cheapness(progress)
    local found, ways = {}, {}
    for _, sure in ipairs({true, false}) do
        local function allowed(p)
            if sure then return owned[p.own].have end
            return owned[p.own].have ~= false
        end
        local banned, bans = {}, 0
        for kind in pairs(marks.unused or {}) do banned[kind] = true end
        while bans < 6 do
            local cost, path, hubs = search(start, goal, allowed, marks, banned, cheap)
            if not cost then break end
            local legs = legs_of(path, hubs)
            local paid, name, first = 0, {}, nil
            for _, leg in ipairs(legs) do
                paid = paid + fare(leg.kind, leg.point or {}, group[leg.from], cheap) / GIL
                name[#name + 1] = leg.point and leg.kind ~= 'line' and leg.point.id or tostring(leg.to)
                if not first and leg.kind ~= 'line' then first = leg.kind end
            end
            name = table.concat(name, '>')
            if not found[name] then
                found[name] = {id = name, legs = legs, seconds = cost - paid, paid = paid, unsure = unsure_leg(legs, owned)}
                ways[#ways + 1] = found[name]
                found[name].order = #ways
            end
            if not first then break end
            banned[first], bans = true, bans + 1
        end
    end
    local function weight(o) return o.seconds + o.paid + (o.unsure and UNSURE or 0) + HASSLE * teleports(o.legs) end
    table.sort(ways, function(a, b)
        local x, y = weight(a), weight(b)
        return x < y or x == y and a.order < b.order
    end)
    local sure, maybe, best = {}, {}, {}
    for _, o in ipairs(ways) do
        if not o.unsure then sure[#sure + 1] = o end
    end
    -- Asking about a teleporter is only worth it when it would beat what is certain.
    local limit = sure[1] and sure[1].seconds or math.huge
    for _, o in ipairs(ways) do
        if o.unsure and o.seconds < limit * 0.8 and #maybe < 2 then maybe[#maybe + 1] = o maybe[o] = true end
    end
    for index = 1, math.min(#sure, 4) do maybe[sure[index]] = true end
    for _, o in ipairs(ways) do
        if maybe[o] then best[#best + 1] = o end
    end
    if cached > 200 then cache, cached = {}, 0 end
    cache[key], cached = best, cached + 1
    return best
end

local function thousands(value)
    local text = tostring(value)
    repeat
        local n
        text, n = text:gsub('^(%d+)(%d%d%d)', '%1,%2')
    until n == 0
    return text
end

local COSTS = {campaign = 'Allied Notes', waypoint = 'Kinetic units', rune = 'Kinetic units', unity = 'Unity accolades',
               runic = 'Permit or Imperial Standing', ship = 'Fare', spell = 'Spell, ring or scroll'}

-- What the trip costs, in words.
function travel.cost(legs, progress)
    local cheap, gil, words, seen = cheapness(progress), 0, {}, {}
    for _, leg in ipairs(legs) do
        local more
        if leg.kind == 'home' or leg.kind == 'guide' then
            gil = gil + fare(leg.kind, leg.point, group[leg.from], cheap)
        elseif leg.kind == 'outpost' then
            more = ('%d gil, or %d if another nation holds the region'):format(leg.point.cost, leg.point.cost * 3)
        elseif leg.kind == WARP then
            more = select(2, travel.warp(progress))
        else
            more = COSTS[leg.kind]
        end
        if more and more ~= 'Free' and not seen[more] then seen[more] = true words[#words + 1] = more end
    end
    if gil > 0 then table.insert(words, 1, thousands(gil) .. ' gil') end
    return words[1] and table.concat(words, ' + ') or 'Free'
end

-- The command of the Superwarp add-on for one leg of a trip, or nil. there: the zone arrived in.
function travel.superwarp(kind, p, there)
    if p and (p.quest or p.door) then return nil end    -- a door you examine yourself
    local special = p and p.id and data.superwarp[p.id]
    local name, system, short, number = travel.zone_name(there)
    if special then system, name, number = special[1], special[2], special[3]
    elseif kind == 'home' then system, number = 'hp', (p.label:gsub('^#', ''))
    elseif kind == 'guide' then system = 'sg'
    elseif kind == 'rune' then system = 'wp'
    elseif kind == 'waypoint' then
        system = 'wp'
        if p.label == 'Enigmatic Device' then number = 'ed'
        elseif p.label == 'Frontier Station' then number = 'fs'
        elseif data.adoulin[there] then number = tonumber(p.id:match('-(%d+)')) % 20     -- numbered in the menu's order
        else number = tonumber(p.label:match('#(%d+)$')) end
    elseif kind == 'runic' then
        if there == 50 then return '//po return' end
        system, name = 'po', p.label
    elseif kind == 'campaign' then system, name = 'ca', (name:gsub('^The ', ''))
    elseif kind == 'unity' then system = 'un'
    elseif kind == 'maw' then return '//ca port'
    elseif kind == 'line' and p then return data.escha[there] and '//ew enter' or '//ew exit'
    else return nil end
    -- Superwarp takes part of a name; a zone with one point needs no number.
    local known = (data.short[system] or {})[(name:lower():gsub('[^%w%s]', ''))]
    short = known and known[1] or name
    local tail = (number == nil or known and known[2]) and '' or ' ' .. number
    return ('//%s %s%s'):format(system, short, tail)
end

return travel
