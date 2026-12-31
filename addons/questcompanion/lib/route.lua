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

-- Where the step in view takes you and how to get there: the part of quest-compass's view that concerns travel
-- (questcompass/guide.py). route.plan is slow at times, so the add-on runs it as a coroutine.
local budget = require('lib/budget')
local floors = require('lib/floors')
local map = require('lib/map')
local roads = require('lib/roads')
local story = require('lib/story')
local travel = require('lib/travel')

local route = {}
local LIFT = 3                                      -- yalms: some zone lines stand a little below the ground
local MENU_PATH = {home = true, guide = true}       -- worded as the path through their menu
local known = {}                                    -- place in a zone with more maps -> its map

local function maps_of(zone) return map.zone(zone) or {} end

local function cell_name(x, y)
    local column, row = math.floor((x - 16) / 32), math.floor((y - 16) / 32)
    if column < 0 or column >= 15 or row < 0 or row >= 15 then return '' end
    return ('%s-%d'):format(string.char(65 + column), row + 1)
end

function route.duration(seconds)
    local minutes = math.max(1, math.floor(seconds / 60 + 0.5))
    if minutes >= 60 then return ('%d h %d min'):format(math.floor(minutes / 60), minutes % 60) end
    return minutes .. ' min'
end

-- Which map of its zone a teleporter or exit is on; nil when there is none, or the ground doesn't say.
local function map_of(zone, at, height)
    local maps = maps_of(zone)
    if #maps < 2 then return #maps == 1 and 1 or nil end
    local key = ('%d %s %s %s'):format(zone, at[1], at[2], tostring(height))
    if known[key] == nil then
        known[key] = floors.at(zone, at[1], at[2], height or 0) or floors.at(zone, at[1], at[2], (height or 0) - LIFT) or false
        budget.pause()
    end
    return known[key] or nil
end

-- Map square of a teleporter or exit, with the map in zones that have more. "" when not known.
local function cell(zone, at, height)
    local number = map_of(zone, at, height)
    if not number then return '' end
    local square = cell_name(map.to_map(maps_of(zone)[number], at[1], at[2]))
    if square ~= '' and #maps_of(zone) > 1 then return ('%s (map %d)'):format(square, number) end
    return square
end

local function cell_of(index)       -- of a node of the travel graph
    local node, height = travel.node(index)
    return cell(node[1], {node[2], node[3]}, height)
end

-- A teleporter or exit as a spot to walk to, nil when its map is not known.
local function place(zone, at, height, label)
    if cell(zone, at, height) == '' then return nil end
    -- The height tells floors apart, so it only counts where there are more.
    return {world = {at[1], at[2], #maps_of(zone) > 1 and height or nil}, map = map_of(zone, at, height), label = label}
end

local function claim_name(p)
    local name = p.kind == 'spell' and ('Telepoint (%s)'):format(p.label)
        or (travel.load().one[p.kind] .. ' ' .. (p.label or '')):gsub('%s+$', '')
    local where = cell(p.zone, p.at, p.z)
    return where ~= '' and name .. ', ' .. where or name
end

route.claim_name = claim_name

local function claim_spot(zone, name)
    local p = travel.point(name)
    if not p or p.zone ~= zone or not travel.load().claim[p.kind] then return nil end
    return place(zone, p.at, p.z, claim_name(p))
end

route.claim_spot = claim_spot

-- A spot by name: one the steps point at, or a teleporter to claim.
-- A place from the search ("monster:Name:3") as a spot.
route.place, route.map_of = place, map_of

function route.spot(zone, name)
    if not (zone and name) then return nil end
    if name:find(':', 1, true) then return require('lib/search').spot(zone, name) end
    local spot = (story.places()[zone] or {})[name]
    if spot and maps_of(zone)[spot.map] then return spot end
    return claim_spot(zone, name)
end

-- Teleporters to claim in this zone, for the warning and the map.
function route.claims(zone, progress, marks)
    local out = {}
    for _, p in ipairs(travel.claimable(zone, progress, marks)) do
        local spot = claim_spot(zone, p.id)
        -- A new gate crystal is seen at once; the rest may wait for a zone change, so you can say it.
        out[#out + 1] = {id = p.own, point = spot and p.id, name = claim_name(p), how = travel.load().claim[p.kind], spot = spot, mark = p.kind ~= 'spell'}
    end
    return out
end

-- False when the route goes to a teleporter that is not missing any more. Other destinations stay.
function route.to_claim(destination, progress, marks)
    if not destination.spot or not travel.point(destination.spot) then return true end
    for _, p in ipairs(travel.claimable(destination.zone, progress, marks)) do
        if p.id == destination.spot then return true end
    end
    return false
end

local function quest_by_id(id)
    for _, quest in ipairs(story.list()) do
        if quest.id == id then return quest end
    end
end

-- Whether the story has opened a door: once its mission is finished ("after"), or else from when it is under way.
local function entered(entrance, progress)
    local quest = quest_by_id(entrance.quest)
    if not quest then return false end
    return story.completed(quest, progress) or not entrance.after and story.active(quest, progress) == true
end

travel.opened = function(progress)
    local open = {}
    for _, e in ipairs(travel.load().entrances) do
        if entered(e, progress) then open[e.name] = true end
    end
    return open
end

-- What the story still has to open before there is a way into this zone, nil when nothing.
local function locked(zone, progress)
    for _, e in ipairs(travel.load().entrances) do
        if e.to == zone and not entered(e, progress) then
            local quest = quest_by_id(e.quest)
            return quest and ('The %s opens %s %s, %s.'):format(e.name, e.after and 'after' or 'in', quest.label, quest.name)
        end
    end
end

route.locked = locked

local function hint(here, there, came)
    for _, h in ipairs(travel.load().hints) do
        if h.from == here and h.to == there and (h.after == nil or h.after == came) then return h.text end
    end
    return ''
end

-- The ways to a goal, each in words. goal: {zone, x, north}.
local function ways(env, zone, goal)
    local name, out = travel.zone_name, {}
    local warp = travel.warp(env.progress) or 'Warp'
    local data = travel.load()
    for _, way in ipairs(travel.options({zone, env.x, env.north}, goal, env.progress, env.marks)) do
        local lines, names, target, came = {}, {}, nil, nil
        for number, leg in ipairs(way.legs) do
            local node, kind, point, to = leg.from, leg.kind, leg.point, leg.to
            local here = node == 'start' and zone or travel.node(node)[1]
            local there = travel.node(to)[1]
            local at = node == 'start' and '' or cell_of(node)
            local spot_text, arrive = at ~= '' and ' at ' .. at or '', cell_of(to)
            arrive = arrive ~= '' and ', ' .. arrive or ''
            local sign, text, path
            if kind == 'line' then
                sign = point and point.name or 'Exit'
                text = ('%s%s to %s. %s'):format(point and sign or 'exit', spot_text, name(there), hint(here, there, came)):gsub('%s+$', '')
            elseif kind == 'ship' then
                sign = point.name .. ' to ' .. name(there)
                text = ('%s%s to %s, about %d min with waiting.'):format(point.name:lower(), spot_text, name(there),
                                                                         math.floor((point.wait + point.ride) / 60 + 0.5))
            elseif kind == 'maw' then
                sign = 'Cavernous Maw'
                text = ('Cavernous Maw%s to %s.'):format(spot_text, name(there))
            elseif kind == 'spell' or kind == travel.WARP then
                sign = kind == 'spell' and point.label or warp
                text = ('%s to %s%s.'):format(sign, name(there), arrive)
            else
                sign = travel.sign(node) or data.one[kind]
                local label = point.label and ' ' .. point.label or ''
                local region = (kind == 'home' or kind == 'guide' or kind == 'outpost') and data.regions[there] or ''
                local choose
                if MENU_PATH[kind] then     -- what to pick in the menu, in order: region, then place
                    path = (region ~= '' and ' > ' .. region or '') .. ' > ' .. name(there) .. label
                    choose = path
                else
                    choose = ', choose ' .. name(there) .. label .. (region ~= '' and ', under ' .. region or '')
                end
                text = ('%s%s%s. You arrive%s.'):format(sign, spot_text, choose, arrive ~= '' and ' at' .. arrive:sub(2) or '')
                text = text:gsub(' You arrive%.$', '')
            end
            if number == 1 and node ~= 'start' then
                local to_zone = (kind == 'line' or kind == 'ship' or kind == 'maw') and '' or ' to ' .. name(there)
                local position, height = travel.node(node)
                target = place(zone, {position[2], position[3]}, height, sign .. to_zone .. (at ~= '' and ', ' .. at or ''))
            end
            if kind ~= 'line' then
                -- A stop on the way is named, or it reads as if the teleporter goes straight to the goal.
                local stop = MENU_PATH[kind] and path or kind ~= 'ship' and there ~= goal[1] and ' to ' .. name(there) or ''
                names[#names + 1] = ((kind == 'spell' or kind == travel.WARP or kind == 'ship') and sign or data.one[kind]) .. stop
            end
            came = here
            local command = env.superwarp and travel.superwarp(kind, point, there)
            lines[#lines + 1] = {from = name(here), text = text:sub(1, 1):upper() .. text:sub(2), command = command or nil}
        end
        local unsure = way.unsure
        out[#out + 1] = {
            id = way.id, name = names[1] and table.concat(names, ', then ') or 'On foot',
            note = ('About %d min'):format(math.max(1, math.floor(way.seconds / 60 + 0.5))),
            cost = travel.cost(way.legs, env.progress), legs = lines, target = target, seconds = way.seconds, unsure = unsure and true,
            ask = unsure and {id = unsure.own, check = travel.check(unsure),
                              name = ((data.one[unsure.kind] or '') ~= '' and data.one[unsure.kind] .. ': ' or '') .. travel.title(unsure)},
        }
        budget.pause()
    end
    return out
end

-- What to say while the ring or cudgel is on cooldown: a hint about the home point, or what it would gain.
local function warp_wait(env, zone, goal, options)
    local name, item, seconds = travel.cooldown(env.progress)
    if not name or (env.marks.unused or {}).warp then return nil end
    local again = ('%s: ready again in %s'):format(name, route.duration(math.ceil(seconds / 60) * 60))
    local home = env.marks[travel.WARP]
    if not (home and travel.arrives(home)) then return again .. ", but the add-on doesn't know your home point." end
    local with = {}
    for k, v in pairs(env.progress) do with[k] = v end
    with.warps = {[item] = 0}
    local ready = travel.options({zone, env.x, env.north}, goal, with, env.marks)
    local warps = false
    for _, leg in ipairs(ready[1] and ready[1].legs or {}) do
        if leg.kind == travel.WARP then warps = true end
    end
    if not warps then return nil end        -- warping wouldn't be the way to go: nothing to wait for
    local then_cost = travel.cost(ready[1].legs, with)
    local then_text = route.duration(ready[1].seconds) .. ', ' .. then_cost
    local now = options[1] and options[1].note:gsub('^About ', '') .. ', ' .. options[1].cost
    if then_text == now then return nil end     -- as long and as dear either way
    return ('%s. With it the trip takes about %s%s'):format(again, then_text, now and '; the way above about ' .. now .. '.' or '.')
end

-- {zone, spot name} of where the step leads. With more places to choose from: this zone, or else the quickest to reach.
local function goal_of(env, step, zone)
    local places = step.places or {{step.zone, step.spot}}
    if #places == 1 then return places[1][1], places[1][2] end
    for _, p in ipairs(places) do
        local spot = route.spot(p[1], p[2])
        if p[1] == zone and (not spot or not env.x or travel.reaches(zone, {env.x, env.north}, spot.world)) then return p[1], p[2] end
    end
    local best, best_seconds
    for _, p in ipairs(places) do
        local spot = route.spot(p[1], p[2])
        local options = travel.options({zone, env.x, env.north}, {p[1], spot and spot.world[1], spot and spot.world[2]}, env.progress, env.marks)
        local seconds = options[1] and options[1].seconds + (options[1].unsure and travel.UNSURE or 0) or math.huge
        if not best or seconds < best_seconds then best, best_seconds = p, seconds end
        budget.pause()
    end
    return best[1], best[2]
end

-- env: zone, x, north, height (where you are; nil when unknown), progress, marks (with .warp), step (of the quest, or nil),
-- destination ({zone, spot} you asked for, instead of the step), option (id of the way you picked), superwarp.
-- Returns: head, note, travel = {to, chosen, options, wait, warp}, claims, floor (your map), target (spot in this zone,
-- the step's or the way's first), walk (the way there on foot, points in the world), guess (a straight line).
function route.plan(env)
    travel.load()
    local zone, destination = env.zone, env.destination
    local out = {claims = zone ~= 0 and route.claims(zone, env.progress, env.marks) or {}}
    out.floor = floors.mine(zone, env.x, env.north, env.height)
    local step = env.step
    local there
    if destination and destination.places then       -- an item: the shop that is quickest to reach from here
        local to_zone, name = goal_of(env, destination, zone)
        local note
        for _, p in ipairs(destination.places) do
            if p[1] == to_zone and p[2] == name then note = p.note end
        end
        destination = {zone = to_zone, spot = name, item = destination.item, note = note}
    end
    if destination then
        there = destination.spot and route.spot(destination.zone, destination.spot)
        out.label = there and there.label or travel.zone_name(destination.zone)
        if destination.item then out.label = ('%s from %s, %s'):format(destination.item, out.label, destination.note) end
        step = {zone = destination.zone, spot = destination.spot}
        local arrived = zone == destination.zone and not there
        out.head = arrived and 'You are in ' .. out.label or 'Go to ' .. out.label
        if arrived then return out end
    end
    if not step or zone == 0 or not destination and step.battle == zone then return out end
    local goal, name = goal_of(env, step, zone)
    if not goal then return out end
    out.goal = goal
    -- Here already, or in a zone where the step has its own target.
    local here
    if zone == goal then here = name else here = step.from and step.from[zone] end
    local target = here and route.spot(zone, here)
    -- Some zones fall apart in areas: then the way leads through another zone.
    local apart = target and env.x and not travel.reaches(zone, {env.x, env.north}, target.world)
    if apart then here, target = nil, nil end
    if goal == zone and not name then return out end
    if not here then
        local aim = route.spot(goal, name)
        local to = {goal, aim and aim.world[1], aim and aim.world[2]}
        local options = ways(env, zone, to)
        local chosen = 1
        for index, option in ipairs(options) do
            if option.id == env.option then chosen = index end
        end
        local round = apart and goal == zone
        if round then out.note = ("You can't walk there from this part of %s: go round, as below."):format(travel.zone_name(zone))
        else out.head = 'Go to ' .. travel.zone_name(goal) end
        if destination and there and not round then out.note = 'Then to ' .. there.label .. '.' end
        out.travel = {to = round and aim.label or travel.zone_name(goal), chosen = chosen, options = options,
                      locked = not options[1] and locked(goal, env.progress) or nil}
        -- A warp that is ready but leads to an unknown place can't be in the list.
        local home = env.marks[travel.WARP]
        if env.progress.warps and not (env.marks.unused or {}).warp and not (home and travel.arrives(home)) then
            local ready = travel.warp(env.progress)
            if ready then out.travel.warp = ready .. ": ready, but the add-on doesn't know your home point." end
        end
        out.travel.wait = warp_wait(env, zone, to, options)
        target = options[chosen] and options[chosen].target
    end
    out.target = target
    if target and env.x then
        local lines = travel.roads(zone)
        local me = {env.x, env.north, env.height or 0}
        out.walk = lines and lines:route(me, target.world) or {me, target.world}
        out.guess = not lines       -- a straight line, because the ground here isn't known
        -- On another floor: the first part of the way, up to where it leaves this map.
        if out.floor and target.map ~= out.floor then
            local part = {me}
            for index = 2, #out.walk - 1 do
                local point = out.walk[index]
                local on = point[3] and floors.at(zone, point[1], point[2], point[3])
                if on and on ~= out.floor then break end
                part[#part + 1] = point
            end
            out.part = part[2] and part or nil
            out.note = ('%s is on map %d of %d; you are on map %d. %s'):format(here and 'It' or (target.label:match('^[^,]*')), target.map,
                                                                              #maps_of(zone), out.floor, out.note or '')
        end
    end
    return out
end

return route
