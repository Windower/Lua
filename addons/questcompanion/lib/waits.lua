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

-- Waiting for a new game day or real day (time_waits and on in quest-compass's questcompass/guide.py), or for
-- the hours of the game's day at which a step works: a wait with from and to instead of day.
-- times (memory.waits): wait key -> when its start was first seen, in seconds since 1970.
local clock = require('lib/clock')
local story = require('lib/story')

local waits = {}

local NAMES = {game = 'game day', earth = 'real day'}
local LENGTHS = {game = 'A game day lasts about 58 minutes.', earth = 'It starts at midnight in Japan.'}

-- What starts the wait of a step: a quest, or the step before it. number counts from 0, as in quest.waits.
local function key(quest, number)
    return quest.waits[number].after or quest.id .. ':' .. (number - 1)
end

local function hour(number)
    return number % 24 .. ':00'
end

local function need(wait)
    if wait.from then return ('the hours %s to %s'):format(hour(wait.from), hour(wait.to)) end
    return 'a new ' .. NAMES[wait.day] .. (wait.zone and ' and a zone change' or '')
end

-- Keeps in memory.waits when the start of each wait was first seen done. Returns whether it changed.
function waits.watch(memory, progress, now)
    if not next(progress.quests) then return false end      -- nothing from the game yet
    memory.waits = memory.waits or {}
    local times, changed = memory.waits, false
    for _, quest in ipairs(story.list()) do
        for number, wait in pairs(quest.waits or {}) do
            local id = not wait.from and key(quest, number)     -- hours have no start to keep
            if wait.from then
            elseif wait.after then
                if not times[id] and story.completed(story.by_id[id], progress) then times[id], changed = now, true end
            elseif story.step(quest, memory, progress) >= number then
                if not times[id] then times[id], changed = now, true end
            elseif times[id] then
                times[id], changed = nil, true        -- the tick was taken back
            end
        end
    end
    return changed
end

-- Whether the step's wait is over; for hours, whether it is within them now.
function waits.dawned(quest, number, memory, now)
    local wait = quest.waits[number]
    if wait.from then return (clock.hours(wait.from, wait.to, now)) end
    local since = (memory.waits or {})[key(quest, number)]
    return since ~= nil and clock.day_passed(wait.day, since, now)
end

-- The kind of day the quest still waits for, nil when none.
function waits.waits_for(quest, memory, now)
    local first
    for number, wait in pairs(quest.waits or {}) do
        if wait.day and (not first or number < first) and not waits.dawned(quest, number, memory, now) then first = number end
    end
    return first and quest.waits[first].day
end

-- The warning for a step that needs a new day, or that it has started: head, text, dawned. nil when the step needs none.
function waits.warning(quest, number, memory, now)
    local wait = quest.waits and quest.waits[number]
    if not wait then return nil end
    if wait.from then
        local open, left = clock.hours(wait.from, wait.to, now)
        local time = ('It is %s in the game.'):format(clock.time(now))
        if open then
            return ('You can do this now, until %s.'):format(hour(wait.to)),
                   ('%s %s comes in %d min.'):format(time, hour(wait.to), math.ceil(left / 60)), true
        end
        return ('Wait until %s'):format(hour(wait.from)),
               ('%s %s comes in %d min.'):format(time, hour(wait.from), math.ceil(left / 60)), false
    end
    if waits.dawned(quest, number, memory, now) then
        return 'A new day has dawned, you can continue your hard work.',
               wait.zone and "Change zones first, if you haven't since the wait began." or '', true
    end
    local since = wait.after and 'finishing ' .. story.by_id[wait.after].name or 'the step before this one'
    return 'Needs ' .. need(wait),
           ('Counted from %s. The next %s starts in %s. %s'):format(since, NAMES[wait.day], clock.until_day(wait.day, now),
                                                                    LENGTHS[wait.day]), false
end

-- Waits still to come: in later steps of this quest, and in the next quest to do, if it counts from finishing this one.
function waits.ahead(quest, current, memory, progress)
    local out = {}
    for number = current + 1, quest.steps - 1 do
        local wait = quest.waits and quest.waits[number]
        if wait then out[#out + 1] = ('step %d needs %s'):format(number + 1, need(wait)) end
    end
    local after = story.after(quest, memory, progress)
    for number = 0, after and after.steps - 1 or -1 do
        local wait = after.waits and after.waits[number]
        if wait and wait.after == quest.id then out[#out + 1] = ('after this quest, %s needs %s'):format(after.name, need(wait)) end
    end
    return out[1] and 'Wait ahead: ' .. table.concat(out, '; ') .. '.'
end

-- (when, text) of the notice for a step still waiting for a new day, else nil.
function waits.due(quest, number, memory, now)
    local wait = quest.waits and quest.waits[number]
    if wait and wait.from then
        local open, left = clock.hours(wait.from, wait.to, now)
        if open or memory.told_hours == quest.id .. ':' .. number then return nil end
        return math.ceil(now + left - 0.01),
               ('It is %s in the game. You can continue %s.'):format(hour(wait.from), quest.name)
    end
    local since = wait and (memory.waits or {})[key(quest, number)]
    if not since or waits.dawned(quest, number, memory, now) then return nil end
    return clock.next_day(wait.day, since),
           ('A new day has dawned. You can continue %s.%s'):format(quest.name, wait.zone and ' Change zones first.' or '')
end

local within         -- whether the hours of your step were on at the last look

-- One notice, for the wait of the step you are on; it stays while you look at another quest. Returns what to say now,
-- and whether there is something new to keep or draw. Hours are told only the first time they come.
function waits.notice(quest, memory, progress, now)
    local number = story.step(quest, memory, progress)
    local set = memory.due
    local when, text = waits.due(quest, number, memory, now)
    local changed = false
    local say
    local wait = quest.waits and quest.waits[number]
    local open
    if wait and wait.from then open = waits.dawned(quest, number, memory, now) end
    if open ~= within then within, changed = open, true end
    if set and now >= set.when then
        if memory.notify ~= false then say = set.text end
        local told = story.by_id[set.quest]
        if told and told.waits and told.waits[set.step] and told.waits[set.step].from then
            memory.told_hours = set.quest .. ':' .. set.step
        end
        memory.due, set, changed = nil, nil, true
    end
    if when then
        if not set or set.quest ~= quest.id or set.step ~= number or set.when ~= when then
            memory.due, changed = {quest = quest.id, step = number, when = when, text = text}, true
        end
    elseif set and set.quest == quest.id and set.step ~= number then
        memory.due, changed = nil, true        -- the step was done or taken back
    end
    return say, changed
end

return waits
