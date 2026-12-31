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

-- Vana'diel's clock, day and moon, and the real resets, as in quest-compass (questcompass/guide.py).
local clock = {}

local DAY_ZERO = 1009810800
local GAME_DAY, EARTH_DAY = 3456, 86400
local VANA_YEARS = 886
local TALLY = 3 * 86400
local WEEK = {{'Firesday', {255, 106, 77}}, {'Earthsday', {217, 178, 76}}, {'Watersday', {77, 141, 255}}, {'Windsday', {111, 207, 122}},
              {'Iceday', {159, 227, 242}}, {'Lightningday', {197, 140, 242}}, {'Lightsday', {245, 242, 230}}, {'Darksday', {122, 111, 134}}}
local ahead_of = 0      -- seconds the game's clock is ahead of the computer's

-- Takes over the game's clock: it showed this minute of its day now.
function clock.set(minute, now)
    if not minute or minute < 0 or minute >= 1440 then return end
    local second = GAME_DAY / 1440
    local ahead = ((minute + 0.5) * second - (now - DAY_ZERO)) % GAME_DAY
    if ahead > GAME_DAY / 2 then ahead = ahead - GAME_DAY end
    if math.abs(ahead) <= 2 * second then ahead_of = 0
    elseif math.abs(ahead - ahead_of) > 2 * second then ahead_of = ahead end
end

local function day_number(now)
    return math.floor((now + ahead_of - DAY_ZERO) / GAME_DAY) + VANA_YEARS * 360
end

local function into_day(now)
    return (now + ahead_of - DAY_ZERO) % GAME_DAY
end

-- What a step can wait for: a game day, or a real one from midnight in Japan. now on the clock the day runs on.
local function on_clock(day, now)
    if day == 'game' then return now + ahead_of - DAY_ZERO, GAME_DAY end
    return now - DAY_ZERO, EARTH_DAY
end

function clock.day_passed(day, since, now)
    local at, length = on_clock(day, now)
    return math.floor(at / length) > math.floor((on_clock(day, since)) / length)
end

-- When the first game day or real day after since starts.
function clock.next_day(day, since)
    local at, length = on_clock(day, since)
    return since + length - at % length
end

function clock.until_day(day, now)
    local at, length = on_clock(day, now)
    local minutes = math.ceil((length - at % length) / 60)
    if minutes >= 60 then return ('%d h %d min'):format(math.floor(minutes / 60), minutes % 60) end
    return minutes .. ' min'
end

function clock.time(now)
    local minute = math.floor(into_day(now) * 1440 / GAME_DAY)
    return ('%02d:%02d'):format(math.floor(minute / 60), minute % 60)
end

-- Whether the game's clock is between the hours from and to, and the seconds until that changes.
function clock.hours(from, to, now)
    local hour = GAME_DAY / 24
    local since = (into_day(now) - from * hour) % GAME_DAY       -- since from:00 last came
    local length = (to - from) % 24 * hour
    if since < length then return true, length - since end
    return false, GAME_DAY - since
end

local function moon(day)
    local at = (day + 26) % 84        -- 0 is full, 42 is new
    local percent = math.floor(100 * math.abs(at - 42) / 42 + 0.5)
    local names = at < 42 and {{95, 'Full Moon'}, {62, 'Waning Gibbous'}, {43, 'Last Quarter'}, {11, 'Waning Crescent'}, {0, 'New Moon'}}
        or {{90, 'Full Moon'}, {57, 'Waxing Gibbous'}, {40, 'First Quarter'}, {7, 'Waxing Crescent'}, {0, 'New Moon'}}
    for _, name in ipairs(names) do
        if percent >= name[1] then return name[2], percent end
    end
end

function clock.today(now)
    local day = day_number(now)
    local today = WEEK[day % 8 + 1]
    local phase, percent = moon(day)
    return {day = today[1], color = today[2], moon = phase, percent = percent,
            date = ('%d-%02d-%02d'):format(math.floor(day / 360), math.floor(day % 360 / 30) + 1, day % 30 + 1)}
end

local function span(seconds)
    local minutes = math.ceil(seconds / 60)
    if minutes >= 1440 then return ('%d d %d h'):format(math.floor(minutes / 1440), math.floor(minutes % 1440 / 60)) end
    if minutes >= 60 then return ('%d h %d min'):format(math.floor(minutes / 60), minutes % 60) end
    return minutes .. ' min'
end

-- The coming days, the next full and new moon, and the real resets.
function clock.coming(now)
    local day, left = day_number(now), GAME_DAY - into_day(now)
    local function ahead(number)
        local start = now + left + (number - 1) * GAME_DAY
        local phase, percent = moon(day + number)
        return {name = WEEK[(day + number) % 8 + 1][1], color = WEEK[(day + number) % 8 + 1][2], moon = phase .. ' ' .. percent .. '%',
                ['in'] = span(start - now), at = os.date('%a %H:%M', start)}
    end
    local days, moons = {}, {}
    for number = 1, 8 do days[number] = ahead(number) end
    for index, at in ipairs({0, 42}) do
        local number = (at - day - 26) % 84
        moons[index] = ahead(number == 0 and 84 or number)
        moons[index].name = at == 0 and 'Full Moon' or 'New Moon'
    end
    local resets = {{'Midnight in Japan', EARTH_DAY - (now - DAY_ZERO) % EARTH_DAY},
                    {'Conquest tally', 7 * 86400 - (now - DAY_ZERO - TALLY - 3 * 86400) % (7 * 86400)}}
    for index, reset in ipairs(resets) do
        resets[index] = {name = reset[1], ['in'] = span(reset[2]), at = os.date('%a %H:%M', now + reset[2])}
    end
    return days, moons, resets
end

return clock
