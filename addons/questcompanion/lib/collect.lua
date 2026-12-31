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

-- The fastest order to claim the teleporters this character misses. A port of questcompass/collect.py.
-- Planning takes long: the add-on runs plan as a coroutine, and budget.pause gives up the frame.
local budget = require('lib/budget')
local roads = require('lib/roads')
local travel = require('lib/travel')

local collect = {}
-- The kinds you claim by touching them, in the order the page lists them.
collect.KINDS = {'home', 'guide', 'waypoint', 'maw', 'spell', 'runic'}
collect.DEFAULT = {'home', 'guide'}
local HUBS = {'home', 'guide', 'waypoint', 'runic'}  -- once claimed, you can travel to these from any other of their kind
local NEVER = 1e7       -- seconds: stands for "no known way", and still adds up
local NEAR = 8          -- how many of the closest stops to try each stop beside
local PASSES = 6        -- rounds of improving the order; it mostly stops earlier because nothing gets better
local LINE, MENU, CAST = 10, 20, 40

local on_foot, hubs, kind_of, node_at = {}, nil, nil, nil

local function ready()
    local data = travel.load()
    local graph = travel.graph()
    if not hubs then
        hubs, kind_of, node_at = {}, {}, {}
        local number = 0
        for kind in pairs(graph.desks) do       -- a menu as a node, beside the real ones
            number = number - 1
            hubs[kind], kind_of[number] = number, kind
        end
        for index, node in ipairs(graph.nodes) do
            local key = node[1] .. ' ' .. node[2] .. ' ' .. node[3]
            node_at[key] = node_at[key] or index
        end
    end
    return graph, data
end

-- The teleporters of these kinds that the player can claim and surely doesn't have. kinds: {kind = true}.
function collect.missing(kinds, progress, marks)
    local out = {}
    for _, p in ipairs(travel.claimable(nil, progress, marks)) do
        if kinds[p.kind] then out[#out + 1] = p end
    end
    return out
end

-- How many teleporters of this kind the game has not told about.
function collect.unknown(kind, progress, marks)
    local owned, held, total = travel.owned(progress, marks), progress.key_items, 0
    for _, p in ipairs(travel.load().list) do
        if p.kind == kind then
            local unknown
            if kind == 'spell' then unknown = held == nil and marks[p.own] ~= true
            else unknown = owned[p.own].have == nil end
            if unknown then total = total + 1 end
        end
    end
    return total
end

function collect.needs_geomagnetron(progress)
    local held = progress.key_items
    return held ~= nil and not held[travel.load().geomagnetron]
end

-- The order ------------------------------------------------------------------------------------------------------

-- times[a][b]: seconds from stop a to stop b with what the player has now; the last row is the start.
-- gates[a][k]: seconds from a to a place claimed on this trip, through the nearest menu of kind k.
-- kind: that kind of each stop, or nil.
local Order = {}
Order.__index = Order

local function by_time(a, b) return a[1] < b[1] or a[1] == b[1] and a[2] < b[2] end

function collect.order(times, gates, kind, count, kinds)
    local order = setmetatable({times = times, gates = gates, kind = kind, count = count, back = {}}, Order)
    -- For each stop and kind: the other stops it is quickest to reach from.
    for b = 1, count do
        order.back[b] = {}
        for k = 1, kinds do
            local found = {}
            for a = 1, count do
                if kind[a] == k and a ~= b and times[a][b] < NEVER then found[#found + 1] = {times[a][b], a} end
            end
            table.sort(found, by_time)
            order.back[b][k] = found
        end
        budget.pause()
    end
    return order
end

-- Seconds to the next stop, directly or by way of a teleporter claimed before.
function Order:leg(last, to, claimed)
    local best = self.times[last][to]
    local back = self.back[to]
    for k, gate in ipairs(self.gates[last]) do
        for _, found in ipairs(back[k]) do
            if gate + found[1] >= best then break end
            if claimed[found[2]] then
                best = gate + found[1]
                break
            end
        end
    end
    return best
end

function Order:legs(order)
    local claimed, last, out = {}, self.count + 1, {}
    for index, stop in ipairs(order) do
        out[index] = self:leg(last, stop, claimed)
        claimed[stop], last = true, stop
    end
    return out
end

-- Always the quickest next stop: order, stops that can't be reached.
function Order:nearest_first()
    local claimed, last, order, left = {}, self.count + 1, {}, {}
    for stop = 1, self.count do left[stop] = stop end
    while #left > 0 do
        local seconds, best, at
        for index, stop in ipairs(left) do
            local found = self:leg(last, stop, claimed)
            if not seconds or found < seconds then seconds, best, at = found, stop, index end
        end
        if seconds >= NEVER then break end
        order[#order + 1] = best
        table.remove(left, at)
        claimed[best], last = true, best
        budget.pause()
    end
    return order, left
end

local function append(out, list, from, to, step)
    for index = from, to, step or 1 do out[#out + 1] = list[index] end
    return out
end

-- Orders that bring stop i beside stop j, each made only when asked for.
local function moves(order, i, j)
    local out, n = {}, #order
    for size = 1, 3 do
        local last = math.min(i + size - 1, n)
        if j >= i and j <= last then break end
        local function moved(after, turned)
            return function()
                local rest = append(append({}, order, 1, i - 1), order, last + 1, n)
                local at = j < i and j or j - (last - i + 1)
                local new = append({}, rest, 1, after and at or at - 1)
                if turned then append(new, order, last, i, -1) else append(new, order, i, last) end
                return append(new, rest, after and at + 1 or at, #rest)
            end
        end
        out[#out + 1] = moved(true)
        out[#out + 1] = moved(false)
        if size > 1 then out[#out + 1] = moved(true, true) end
    end
    local low, high = math.min(i, j), math.max(i, j)
    out[#out + 1] = function() return append(append(append({}, order, 1, low), order, high, low + 1, -1), order, high + 1, n) end
    out[#out + 1] = function() return append(append(append({}, order, 1, low - 1), order, high - 1, low, -1), order, high, n) end
    return out
end
collect.moves = moves

-- The legs of the new order when it is quicker, else nil. Stops counting as soon as it can't be.
function Order:compare(order, legs, new)
    local first
    for index = 1, math.min(#order, #new) do
        if order[index] ~= new[index] then first = index break end
    end
    if not first then return nil end
    local claimed, room, out = {}, -1, {}
    for index = 1, first - 1 do claimed[new[index]], out[index] = true, legs[index] end
    for index = first, #legs do room = room + legs[index] end
    local last = first > 1 and new[first - 1] or self.count + 1
    for index = first, #new do
        local stop = new[index]
        local seconds = self:leg(last, stop, claimed)
        room = room - seconds
        if room <= 0 then return nil end
        out[index] = seconds
        claimed[stop], last = true, stop
    end
    return out
end

local function index_of(list, value)
    for index, item in ipairs(list) do
        if item == value then return index end
    end
end

-- Move or turn round pieces of the order as long as that saves time.
function Order:improve(order)
    local legs, near = self:legs(order), {}
    for _, b in ipairs(order) do
        local found = {}
        for _, a in ipairs(order) do
            if a ~= b then found[#found + 1] = {math.min(self.times[a][b], self.times[b][a]), a} end
        end
        table.sort(found, by_time)
        near[b] = {}
        for index = 1, math.min(NEAR, #found) do near[b][index] = found[index][2] end
        budget.pause()
    end
    for _ = 1, PASSES do
        local better = false
        local stops = append({}, order, 1, #order)
        for _, stop in ipairs(stops) do
            for _, other in ipairs(near[stop]) do
                for _, make in ipairs(moves(order, index_of(order, stop), index_of(order, other))) do
                    local new = make()
                    local found = self:compare(order, legs, new)
                    budget.pause()
                    if found then
                        order, legs, better = new, found, true
                        break
                    end
                end
            end
        end
        if not better then break end
    end
    return order, legs
end

-- {{stop, seconds}, ...}, stops that can't be reached
function Order:best()
    local order, lost = self:nearest_first()
    local legs
    order, legs = self:improve(order)
    local out = {}
    for index, stop in ipairs(order) do out[index] = {stop, legs[index]} end
    return out, lost
end

-- The travel times -----------------------------------------------------------------------------------------------

-- {{seconds, node}}: the zone lines and teleporters you can walk to from here. Doesn't depend on the player.
local function foot(graph, node)
    if not on_foot[node] then
        local zone, x, north = graph.nodes[node][1], graph.nodes[node][2], graph.nodes[node][3]
        local found = {}
        for _, other in ipairs(graph.by_zone[zone]) do
            if graph.edges[other] or graph.desk_of[other] then
                local seconds = 0
                if other ~= node then seconds = travel.seconds(zone, {x, north}, {graph.nodes[other][2], graph.nodes[other][3]}) end
                if seconds then found[#found + 1] = {seconds, other} end
            end
        end
        on_foot[node] = found
    end
    return on_foot[node]
end

-- {{where to, seconds}} straight from a zone line or teleporter.
local function leave(graph, node, have)
    local out = {}
    for _, kind in ipairs(graph.desk_of[node] or {}) do out[#out + 1] = {hubs[kind], 0} end
    for _, edge in ipairs(graph.edges[node] or {}) do
        local to, kind, p = edge[1], edge[2], edge[3]
        if kind == 'line' then
            if travel.passable(p) then out[#out + 1] = {to, LINE} end
        elseif have(p) then
            out[#out + 1] = {to, kind == 'ship' and p.wait + p.ride or MENU}
        end
    end
    return out
end

-- {where to = seconds} from a place you arrive at, or from a menu.
local function links_from(graph, node, have)
    local out = {}
    if node < 0 then
        for _, p in ipairs(graph.by_kind[kind_of[node]] or {}) do
            if have(p) then out[graph.arrive[p.id]] = MENU end
        end
        return out
    end
    for _, walk in ipairs(foot(graph, node)) do
        for _, way in ipairs(leave(graph, walk[2], have)) do
            local seconds = walk[1] + way[2]
            if seconds < (out[way[1]] or NEVER) then out[way[1]] = seconds end
        end
    end
    return out
end

-- {node = seconds} to every place, from {{seconds, node}}.
local function reach(graph, from, have, links)
    local done, queue = {}, roads.heap()
    for _, start in ipairs(from) do queue.push(start[1], start[2]) end
    local count = 0
    while true do
        local cost, node = queue.pop()
        if not cost then break end
        if not done[node] then
            done[node] = cost
            if not links[node] then links[node] = links_from(graph, node, have) end
            for to, seconds in pairs(links[node]) do
                if not done[to] then queue.push(cost + seconds, to) end
            end
            count = count + 1
            if count % 20 == 0 then budget.pause() end
        end
    end
    return done
end

-- The travel times between the stops. start: {zone, x, north} with x nil when unknown, or nil when even the zone is:
-- then it begins at any home point or survival guide.
function collect.prepare(start, stops, progress, marks)
    local graph, data = ready()
    local owned = travel.owned(progress, marks)
    travel.open_doors(progress)
    local anywhere = start == nil
    start = start or {}
    local unused = marks.unused or {}
    local function have(p) return owned[p.own].have == true and not unused[p.kind] end
    local links, nodes, last, entries = {}, {}, {}, {}

    for i, p in ipairs(stops) do
        nodes[i] = node_at[p.zone .. ' ' .. p.at[1] .. ' ' .. p.at[2]]
        last[i], entries[i] = {}, {}
        for _, node in ipairs(graph.by_zone[p.zone]) do
            local seconds = travel.seconds(p.zone, {graph.nodes[node][2], graph.nodes[node][3]}, p.at)
            if seconds then last[i][node] = seconds end
        end
        -- Also by way of an exit or teleporter close by: the measured ground may start there, not where you arrive.
        for _, node in ipairs(graph.by_zone[p.zone]) do
            local best = last[i][node] or NEVER
            for _, walk in ipairs(foot(graph, node)) do
                local more = last[i][walk[2]]
                if more and walk[1] + more < best then best = walk[1] + more end
            end
            entries[i][#entries[i] + 1] = {best, node}
        end
        budget.pause()
    end

    local near, first = {}, {}
    for _, node in ipairs(graph.by_zone[start[1] or false] or {}) do
        local seconds = travel.seconds(start[1], {start[2], start[3]}, {graph.nodes[node][2], graph.nodes[node][3]})
        if seconds then
            near[node] = seconds
            for _, way in ipairs(leave(graph, node, have)) do first[#first + 1] = {seconds + way[2], way[1]} end
        end
        budget.pause()
    end
    if anywhere then
        for _, kind in ipairs(collect.DEFAULT) do
            if hubs[kind] then first[#first + 1] = {0, hubs[kind]} end
        end
    end
    -- Spells and Warp only count for the way to the first stop: later they may be used up or on cooldown.
    for _, p in ipairs(graph.by_kind.spell or {}) do
        if have(p) then first[#first + 1] = {CAST, graph.arrive[p.id]} end
    end
    if marks[travel.WARP] and graph.arrive[marks[travel.WARP]] and travel.warp(progress) then
        first[#first + 1] = {CAST, graph.arrive[marks[travel.WARP]]}
    end

    local rows = {}
    for i = 1, #stops do rows[i] = reach(graph, {{0, nodes[i]}}, have, links) end
    rows[#stops + 1] = reach(graph, first, have, links)

    local times = {}
    for a, row in ipairs(rows) do
        times[a] = {}
        for b, entry in ipairs(entries) do
            local best = NEVER
            for _, way in ipairs(entry) do
                local seconds = row[way[2]]
                if seconds and seconds + way[1] < best then best = seconds + way[1] end
            end
            times[a][b] = best
        end
        budget.pause()
    end
    for i, p in ipairs(stops) do
        if p.zone == start[1] then
            local direct = travel.seconds(start[1], {start[2], start[3]}, p.at) or NEVER
            local best = math.min(times[#rows][i], direct)
            for node, walk in pairs(near) do
                if last[i][node] and (graph.edges[node] or graph.desk_of[node]) then best = math.min(best, walk + last[i][node]) end
            end
            times[#rows][i] = best
        end
    end

    local kinds, number = {}, {}
    for _, kind in ipairs(HUBS) do
        for _, p in ipairs(stops) do
            if p.kind == kind then
                kinds[#kinds + 1], number[kind] = kind, #kinds + 1
                break
            end
        end
    end
    local gates, kind = {}, {}
    for a, row in ipairs(rows) do
        gates[a] = {}
        for k, name in ipairs(kinds) do gates[a][k] = (hubs[name] and row[hubs[name]] or NEVER) + MENU end
    end
    for i, p in ipairs(stops) do kind[i] = number[p.kind] end
    return collect.order(times, gates, kind, #stops, #kinds)
end

-- {{stop, seconds from the one before}}, {stops without a known way}
function collect.plan(start, stops, progress, marks)
    local order, lost = collect.prepare(start, stops, progress, marks):best()
    local rows, rest = {}, {}
    for index, found in ipairs(order) do rows[index] = {stops[found[1]], found[2]} end
    for index, stop in ipairs(lost) do rest[index] = stops[stop] end
    return rows, rest
end

collect.NEVER = NEVER
return collect
