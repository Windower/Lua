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

-- The fastest missing teleports route as the window uses it: your choices, the plan, and the next stop.
-- A port of that part of questcompass/controller.py and guide.py.
local budget = require('lib/budget')
local collect = require('lib/collect')
local route = require('lib/route')
local travel = require('lib/travel')

local tour = {}
local plan, key             -- {rows, lost} of the last plan, and what the newest one is made for

-- Your choices, per character: whether it is on, which kinds, what you skipped.
function tour.choice(memory)
    if not memory.tour then
        local kinds = {}
        for _, kind in ipairs(collect.DEFAULT) do kinds[kind] = true end
        memory.tour = {on = false, kinds = kinds, skip = {}}
    end
    return memory.tour
end

function tour.stop_route(memory)
    if memory and memory.tour then memory.tour.on = false end
end

local function marks_of(memory)
    local unused = memory.unused or {}      -- the ways of travel switched off, by kind
    local marks = {warp = not unused.warp and memory.warp or nil, unused = unused}
    for id, have in pairs(memory.marks) do marks[id] = have end
    return marks
end
tour.marks = marks_of

-- Plans from where you are at the next look.
function tour.again() key = nil end

function tour.forget() plan, key = nil, nil end

local function stops_of(memory, progress)
    local choice, stops = tour.choice(memory), {}
    for _, p in ipairs(collect.missing(choice.kinds, progress, marks_of(memory))) do
        if not choice.skip[p.id] then stops[#stops + 1] = p end
    end
    return stops
end

-- A new plan when what is missing, chosen or owned changed: returns the coroutine that makes it, else nil.
-- Until it is done the old one goes on. start: {zone, x, north}, or nil when nobody knows.
function tour.job(memory, progress, start)
    local marks, stops = marks_of(memory), stops_of(memory, progress)
    local parts, left = {}, {}
    for _, p in ipairs(stops) do parts[#parts + 1], left[p.id] = p.id, true end
    local have = {}
    for name, owned in pairs(travel.owned(progress, marks)) do
        if owned.have then have[#have + 1] = tostring(name) end
    end
    table.sort(have)
    for kind in pairs(marks.unused) do have[#have + 1] = '-' .. kind end
    table.sort(have)
    local found = table.concat({table.concat(parts, ','), table.concat(have, ','), tostring(start == nil), tostring(marks.warp)}, ' ')
    if found == key then return nil end
    if plan then        -- the old plan, without what is no longer missing
        local rows, lost = {}, {}
        for _, row in ipairs(plan.rows) do
            if left[row[1].id] then rows[#rows + 1] = row end
        end
        for _, p in ipairs(plan.lost) do
            if left[p.id] then lost[#lost + 1] = p end
        end
        plan = {rows = rows, lost = lost}
    end
    key = found
    return coroutine.create(function()
        local rows, lost = collect.plan(start, stops, progress, marks)
        if key == found then plan = {rows = rows, lost = lost} end
        budget.pause()
    end)
end

local function claim_how(kind) return travel.load().claim[kind] end

-- What the quest page says while the route is on: the next stop, and what is left.
function tour.stop()
    local rows, lost = plan and plan.rows or {}, plan and plan.lost or {}
    if not rows[1] then
        local text = not plan and 'Planning the route...' or lost[1] and ('No known way to the last %d.'):format(#lost)
            or 'Nothing left to claim, as far as the game has told.'
        return {text = text}
    end
    local p, total = rows[1][1], 0
    for _, row in ipairs(rows) do total = total + row[2] end
    return {text = ('%d left, about %s'):format(#rows, route.duration(total)),
            next = ('Next: %s in %s. %s'):format(route.claim_name(p), travel.zone_name(p.zone), claim_how(p.kind)),
            id = p.id, own = p.own, mark = p.kind ~= 'spell',
            to = {zone = p.zone, spot = route.claim_spot(p.zone, p.id) and p.id or nil}}
end

-- The page of the route: the kinds, the stops in order, those without a known way and those you skipped.
function tour.page(memory, progress)
    local choice, marks = tour.choice(memory), marks_of(memory)
    local data = travel.load()
    local names = {}
    for _, kind in ipairs(data.kinds) do names[kind.kind] = {kind.name, kind.one} end
    local more = {maw = ' Only from the past.',
                  waypoint = collect.needs_geomagnetron(progress) and ' You need the geomagnetron first.' or nil}
    local function row(p, seconds)
        return {id = p.id, name = travel.title(p), kind = p.kind == 'spell' and 'Telepoint' or names[p.kind][2],
                time = seconds and route.duration(seconds)}
    end
    local every = {}
    for _, kind in ipairs(collect.KINDS) do every[kind] = true end
    local missing = collect.missing(every, progress, marks)
    local out = {on = choice.on, busy = not plan, kinds = {}, rows = {}, lost = {}, skipped = {}, unread = false, chosen = false}
    for _, kind in ipairs(collect.KINDS) do
        local found = {kind = kind, name = kind == 'spell' and 'Telepoints' or names[kind][1], how = claim_how(kind) .. (more[kind] or ''),
                       on = choice.kinds[kind] == true, missing = 0, unknown = collect.unknown(kind, progress, marks)}
        for _, p in ipairs(missing) do
            if p.kind == kind then found.missing = found.missing + 1 end
        end
        out.chosen = out.chosen or found.on
        out.unread = out.unread or found.on and found.unknown > 0
        out.kinds[#out.kinds + 1] = found
    end
    local total = 0
    for _, found in ipairs(plan and plan.rows or {}) do
        out.rows[#out.rows + 1] = row(found[1], found[2])
        total = total + found[2]
    end
    out.total = route.duration(total)
    for _, p in ipairs(plan and plan.lost or {}) do
        local lost = row(p)
        lost.why = route.locked(p.zone, progress)
        out.lost[#out.lost + 1] = lost
    end
    for _, p in ipairs(missing) do
        if choice.kinds[p.kind] and choice.skip[p.id] then out.skipped[#out.skipped + 1] = row(p) end
    end
    return out
end

return tour
