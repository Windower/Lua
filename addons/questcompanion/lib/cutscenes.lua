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

-- How long a cutscene takes: its dialog and scripted pauses, from the game's event scripts. Nothing is written there.
-- A port of quest-compass's questcompass/cutscenes.py: keep the reading of dialog the same. Unlike there, pauses
-- are added up too, and only what an event needs is decoded, as this runs on the game's thread.
local map = require('lib/map')
local budget = require('lib/budget')

local cutscenes = {}
-- File numbers of the zone's scripts and English dialog: below zone 256, and from there on.
local EVENTS, TEXTS = {5820, 84735}, {6420, 85335}
local TICKS = 60        -- a second, in the scripts' pauses (0x1C counts down by the frame delay)

-- Bytes of each instruction, from atom0s/XiEvents. 0: unknown, ends that path. A table: the length depends on the
-- byte after the instruction, [-1] when that byte isn't listed.
local LENGTHS = {}
do
    local rows = {
        {1,3,8,5,3,3,3,5,5,5,5,3,3,5,5,5},              -- 0x00
        {5,5,3,5,5,5,7,7,7,5,3,1,3,3,5,0},              -- 0x10
        {2,1,2,1,7,1,1,7,7,7,6,7,13,13,1,6},            -- 0x20
        {1,0,3,2,3,3,7,9,3,3,7,11,7,7,7,7},             -- 0x30
        {9,9,1,2,5,17,0,0,3,7,9,7,1,1,6,3},             -- 0x40
        {13,13,15,13,13,15,5,3,1,0,0,15,0,5,5,0},       -- 0x50
        {0,2,17,3,11,11,15,5,1,4,7,9,9,7,7,1},          -- 0x60
        {1,0,0,11,2,0,5,5,1,0,0,5,6,3,0,1},             -- 0x70
        {5,6,7,3,1,1,6,2,2,3,1,25,0,5,1,1},             -- 0x80
        {1,3,6,3,6,3,1,5,1,5,1,1,3,0,2,17},             -- 0x90
        {15,15,15,15,2,2,0,0,6,3,17,0,0,12,0,8},        -- 0xa0
        {12,4,0,0,0,4,0,0,27,8,13,17,15,15,3,0},        -- 0xb0
        {3,5,0,7,12,17,15,15,7,1,0,0,0,17,15,15},       -- 0xc0
        {17,15,15,6,0,17,15,15,0,2},                    -- 0xd0
    }
    local op = 0
    for _, row in ipairs(rows) do
        for _, length in ipairs(row) do
            LENGTHS[op] = length
            op = op + 1
        end
    end
    local function by(at, default, subs)
        subs[-1] = default
        LENGTHS[at] = subs
    end
    by(0x1F, 8, {[0x01] = 2})
    by(0x31, 10, {[0x01] = 2})
    by(0x46, 2, {[0x02] = 4})
    by(0x47, 10, {[0x01] = 2})
    by(0x5A, 8, {[0x01] = 2})
    by(0x59, 0, {[0x00] = 4, [0x01] = 8, [0x02] = 4, [0x03] = 8, [0x04] = 8, [0x05] = 7, [0x06] = 6, [0x07] = 4, [0x08] = 8})
    by(0x5C, 6, {[0x00] = 4, [0x01] = 4, [0x02] = 4, [0x03] = 4, [0x04] = 4, [0x05] = 4, [0x06] = 4, [0x07] = 4})
    by(0x5F, 2, {[0x02] = 6, [0x03] = 16, [0x04] = 16, [0x05] = 18, [0x06] = 18, [0x07] = 14})
    by(0x60, 2, {[0x00] = 4, [0x01] = 4, [0x02] = 6})
    by(0x71, 0, {[0x00] = 2, [0x01] = 2, [0x02] = 2, [0x03] = 4, [0x10] = 4, [0x11] = 4, [0x12] = 6, [0x13] = 4, [0x20] = 16,
                 [0x21] = 2, [0x30] = 4, [0x31] = 4, [0x32] = 6, [0x40] = 4, [0x41] = 8, [0x50] = 4, [0x51] = 2, [0x52] = 4,
                 [0x53] = 2, [0x54] = 10, [0x55] = 4})
    by(0x72, 6, {[0x00] = 10, [0x01] = 4})
    by(0x75, 6, {[0x00] = 4, [0x01] = 2, [0x02] = 8})
    by(0x79, 10, {[0x01] = 12})
    by(0x7A, 0, {[0x00] = 6, [0x01] = 7, [0x02] = 6, [0x03] = 2, [0x04] = 8, [0x05] = 6})
    by(0x7E, 6, {[0x03] = 16, [0x06] = 18, [0x07] = 8})
    by(0x8C, 0, {[0x00] = 8, [0x01] = 2, [0x02] = 12, [0x03] = 10, [0x04] = 10, [0x05] = 14})
    by(0x9D, 0, {[0x00] = 8, [0x01] = 8, [0x02] = 6, [0x03] = 8, [0x04] = 8, [0x05] = 9, [0x06] = 9, [0x07] = 9, [0x08] = 9,
                 [0x09] = 9, [0x0a] = 10, [0x0b] = 10, [0x0c] = 6, [0x0d] = 8, [0x0e] = 10})
    by(0xA6, 2, {[0x02] = 4})
    by(0xA7, 2, {[0x01] = 4})
    by(0xAB, 2, {[0x11] = 4, [0x14] = 4, [0x15] = 4, [0x16] = 4, [0x17] = 4, [0x18] = 4, [0x1b] = 6, [0x1c] = 6})
    by(0xAC, 0, {[0x00] = 4, [0x01] = 4, [0x02] = 6, [0x03] = 6, [0x04] = 8})
    by(0xAE, 0, {[0x00] = 6, [0x01] = 8, [0x02] = 8, [0x03] = 8, [0x04] = 8, [0x05] = 10, [0x06] = 6, [0x07] = 10, [0x08] = 10})
    by(0xB2, 2, {[0x01] = 4})
    by(0xB3, 2, {[0x00] = 4, [0x01] = 14, [0x03] = 4, [0x04] = 4, [0x05] = 18, [0x06] = 4, [0x07] = 4, [0x09] = 4})
    by(0xB4, 0, {[0x00] = 20, [0x01] = 6, [0x02] = 6, [0x03] = 2, [0x04] = 6, [0x05] = 3, [0x06] = 3, [0x07] = 4, [0x08] = 2,
                 [0x09] = 4, [0x0a] = 4, [0x0b] = 2, [0x0c] = 4, [0x0d] = 2, [0x0e] = 2, [0x0f] = 6, [0x10] = 6, [0x11] = 6,
                 [0x12] = 6, [0x13] = 20, [0x14] = 12, [0x15] = 2})
    by(0xB6, 4, {[0x0b] = 20, [0x0d] = 14, [0x0e] = 16, [0x10] = 2, [0x12] = 2, [0x13] = 2, [0x14] = 6, [0x15] = 6})
    by(0xB7, 8, {[0x00] = 10})
    by(0xBF, 10, {[0x00] = 8, [0x20] = 8, [0x40] = 8, [0x60] = 8})
    by(0xC2, 2, {[0x01] = 4, [0x02] = 6})
    by(0xCC, 0, {[0x00] = 10, [0x01] = 10, [0x02] = 14, [0x03] = 10, [0x10] = 6, [0x11] = 4, [0x20] = 4})
    by(0xD4, 8, {[0x03] = 6, [0x04] = 12, [0x05] = 12})
    by(0xD8, 6, {[0x01] = 8, [0x02] = 8, [0x03] = 8, [0x04] = 12})
end

-- Where the dialog number sits in the instructions that show text. 0x24 asks a question.
local SAYS = {[0x1D] = 1, [0x24] = 1, [0x2B] = 5, [0x48] = 1, [0x49] = 5, [0xB0] = 10}
-- The player's own part, in the block numbered 0x7FFFFFF0, and "this actor".
local PLAYER = {[0x7FFFFFC0] = true, [0x7FFFFFF0] = true, [0x7FFFFFF9] = true}
local PLAYER_BLOCK, SELF = 0x7FFFFFF0, 0x7FFFFFF8

-- The little-endian number at an offset (from 0); an error past the end, which ends that path.
local function number(data, at, size)
    local a, b, c, d = data:byte(at + 1, at + size)
    assert(at + size <= #data and a, 'cut off')
    if size == 1 then return a end
    if size == 2 then return a + b * 256 end
    return a + b * 256 + c * 65536 + d * 16777216
end

-- {actor = where its block starts} of one zone's script file.
local function read_blocks(data)
    local blocks = {}
    local count = number(data, 0, 4)
    local at = 4 + 4 * count
    for index = 1, count do
        blocks[number(data, at, 4)] = at
        at = at + number(data, 4 * index, 4)
    end
    return blocks
end

-- One actor's events: ids, starts, where its constants and code are. Read when first needed.
local function block(zone, actor)
    local found = zone.read[actor]
    if found or not zone.blocks[actor] then return found end
    local data, at = zone.scripts, zone.blocks[actor]
    local tags = number(data, at + 4, 4)
    found = {starts = {}, ids = {}}
    for tag = 0, tags - 1 do
        found.starts[tag + 1] = number(data, at + 8 + 2 * tag, 2)
        found.ids[tag + 1] = number(data, at + 8 + 2 * tags + 2 * tag, 2)
    end
    local table_at = at + 8 + 4 * tags
    local amount = number(data, table_at, 4)
    found.constants, found.amount = table_at + 4, amount
    local length = number(data, table_at + 4 + 4 * amount, 4)
    local code_at = table_at + 8 + 4 * amount
    found.code = data:sub(code_at + 1, code_at + length)
    zone.read[actor] = found
    return found
end

-- The zone's dialog by number (from 0), nil when there is no such line.
local function line(zone, index)
    local data = zone.texts
    local function word(at)         -- the file's body is XOR 0x80, after a length word
        local a, b, c, d = data:byte(at + 5, at + 8)
        return (a + 128) % 256 + (b + 128) % 256 * 256 + (c + 128) % 256 * 65536 + (d + 128) % 256 * 16777216
    end
    local count = math.floor(word(0) / 4)
    if index >= count then return nil end
    local from, to = word(4 * index), index + 1 < count and word(4 * index + 4) or #data - 4
    return (data:sub(from + 5, to + 4):gsub('.', function(byte) return string.char((byte:byte() + 128) % 256) end))
end

local SKIP = {[0x34] = 3, [0x35] = 3, [0x36] = 3, [0x38] = 4, [0x80] = 3, [0x84] = 3, [0x86] = 3, [0x8c] = 3, [0x92] = 3}

local function count_words(text)
    -- A control code and what belongs to it.
    local kept, at = {}, 1
    while true do
        local found = text:find('\127', at, true)
        if not found or found == #text then break end
        local last = math.min(found + 3, #text)     -- the code and up to two bytes after it, as in the app
        kept[#kept + 1] = text:sub(at, found - 1) .. ' ' .. text:sub(found + (SKIP[text:byte(found + 1)] or 2), last)
        at = last + 1
    end
    kept[#kept + 1] = text:sub(at)
    text = table.concat(kept):gsub('%[([^/%]]*)/[^%]]*%]', '%1')     -- [he/she]: one of them is shown
    text = text:gsub('\8', ' name ')                                 -- the player's name
    local count = 0
    for _ in text:gsub("'([A-Za-z])", '%1'):gmatch('[A-Za-z0-9]+') do count = count + 1 end
    return count
end

-- Numbers of the dialog the event can show, and the seconds it stands still on the way.
local function said(zone, event)
    local todo, seen, found, variables, asked = {}, {}, {}, {}, {}
    local waits = {}                -- actor -> ticks of its pauses, each instruction once
    local function follow(actor, at) todo[#todo + 1] = {actor, at} end
    for actor in pairs(zone.blocks) do
        budget.pause()
        local part = block(zone, actor)
        for index, id in ipairs(part.ids) do
            if id == event then follow(actor, part.starts[index]) end
        end
    end
    while #todo > 0 do
        local actor, at = unpack(table.remove(todo))
        local key = actor .. ':' .. at
        if not seen[key] then
            seen[key] = true
            budget.pause()
            local part = block(zone, actor)
            local code = part.code
            -- A constant, or nil for one of the script's variables.
            local function value(offset)
                local word = number(code, offset, 2)
                if word >= 32768 and word - 32768 < part.amount then
                    return number(zone.scripts, part.constants + 4 * (word - 32768), 4)
                end
            end
            pcall(function()        -- an error: ran off the end of the script
                local op = number(code, at, 1)
                local length = LENGTHS[op]
                if op == 0x1C then waits[actor] = (waits[actor] or 0) + (value(at + 1) or 0) end
                if type(length) == 'table' then length = length[number(code, at + 1, 1)] or length[-1] end
                if SAYS[op] and (op ~= 0xB0 or number(code, at + 1, 1) == 0) then
                    local text = value(at + SAYS[op])
                    if text then found[text] = true else asked[number(code, at + SAYS[op], 2)] = true end
                elseif op == 0x03 and value(at + 3) then        -- a variable is set: it may be printed later
                    local name = number(code, at + 1, 2)
                    variables[name] = variables[name] or {}
                    variables[name][value(at + 3)] = true
                elseif op == 0x27 or op == 0x28 or op == 0x29 then      -- another actor's part is started
                    local other, tag = number(code, at + 2, 4), number(code, at + 6, 1)
                    if other == SELF then other = actor elseif PLAYER[other] then other = PLAYER_BLOCK end
                    local theirs = block(zone, other)
                    if theirs and theirs.starts[tag + 1] then follow(other, theirs.starts[tag + 1]) end
                end
                if op == 0x01 then follow(actor, number(code, at + 1, 2)) return end
                if op == 0x02 then follow(actor, number(code, at + 6, 2))
                elseif op == 0x1A then follow(actor, number(code, at + 1, 2))
                elseif op == 0x3E then follow(actor, number(code, at + 5, 2))
                elseif op == 0x44 then follow(actor, number(code, at + 3, 2))
                end
                if op ~= 0x00 and op ~= 0x1B and length and length > 0 then follow(actor, at + length) end
            end)
        end
    end
    for name in pairs(asked) do
        for text in pairs(variables[name] or {}) do found[text] = true end
    end
    -- The actors wait side by side, so the one that waits longest, mostly the scene's director.
    local ticks = 0
    for _, waited in pairs(waits) do ticks = math.max(ticks, waited) end
    return found, ticks / TICKS
end

local current               -- the zone read last: {id, scripts, texts, blocks, read}
local known = {}            -- 'zone:event' -> {words, seconds of pauses}, false when the game's files don't say

local function open(id)
    if current and current.id == id then return current end
    local function read(base)
        local relative = map.file(base[id < 256 and 1 or 2] + id)
        local file = assert(relative and io.open(windower.ffxi_path .. relative, 'rb'), 'no file for this zone')
        local data = file:read('*a')
        file:close()
        return data
    end
    local scripts = read(EVENTS)
    budget.pause()
    local texts = read(TEXTS)
    budget.pause()
    current = {id = id, scripts = scripts, texts = texts, blocks = read_blocks(scripts), read = {}}
    return current
end

-- The words and pauses of an event ('zone:number'), nil when it shows no words. An error when the game's files
-- don't say. It pauses on the way, so nothing here may be inside a pcall: Lua 5.1 can't yield across one.
local function words(key)
    local id, event = key:match('^(%d+):(%d+)$')
    local zone = open(tonumber(id))
    local total = 0
    local texts, pause = said(zone, tonumber(event))
    for index in pairs(texts) do
        budget.pause()
        local text = line(zone, index)
        if text then total = total + count_words(text) end
    end
    if total > 0 then return {total, pause} end
end

local wanted                -- the event to count next
local job, job_key

-- A slice of the counting, once a frame: true when an event is done and the page can be drawn again.
function cutscenes.work(slice)
    if not job then
        if not wanted then return end
        job_key, wanted = wanted, nil
        job = coroutine.create(words)
    end
    budget.job, budget.since, budget.slice = job, os.clock(), slice
    local ok, count = coroutine.resume(job, job_key)
    if coroutine.status(job) ~= 'dead' then return end
    known[job_key], job = ok and count or false, nil
    return true
end

-- Reading at your own speed once lib/pace.lua knows it, else at 200 words a minute, and the pauses.
local function minutes_of(words, pause) return words / (cutscenes.speed or 200) + pause / 60 end

-- The line about a step's cutscene. A stub's one step has the whole quest.
local function reading(minutes, stub)
    local length = minutes < 0.75 and 'Under a minute' or ('About %d min'):format(math.max(1, math.floor(minutes + 0.5)))
    if cutscenes.speed then
        return length .. (stub and ' in one of the cutscenes of this quest,' or ' of cutscene') .. ' at your speed.'
    end
    return length .. (stub and ' in one of the cutscenes of this quest.' or ' of cutscene.')
end

-- Words of dialog of an event and the seconds of its pauses: false when there is none to tell, nil while it is
-- being counted.
function cutscenes.count(key)
    local found = known[key]
    if found == nil then wanted = key end
    if found then return found[1], found[2] end
    return found
end

-- Minutes of a step's cutscene: nil while it is being counted, or when the game's files don't say.
-- Any of the step's cutscenes may be the one that plays, so the longest. A list in `cutscene` is scenes that
-- play one after the other: those count together.
local function longest(step)
    local runs, most = {}, 0
    for _, test in ipairs(step.done or {}) do
        if test.event then runs[#runs + 1] = {test.event} end
    end
    if step.cutscene then
        runs[#runs + 1] = type(step.cutscene) == 'table' and step.cutscene or {step.cutscene}
    end
    for _, run in ipairs(runs) do
        local total = 0
        for _, key in ipairs(run) do
            local words, pause = cutscenes.count(key)
            if words == nil then return nil end
            if words then total = total + minutes_of(words, pause) end
        end
        most = math.max(most, total)
    end
    if most > 0 then return most end
end

-- The line about a step's cutscene.
function cutscenes.length(step, stub)
    local minutes = longest(step)
    if minutes then return reading(minutes, stub) end
end

-- The same as a few characters, beside a clock: '2 min', or '<1 min'.
function cutscenes.short(step)
    local minutes = longest(step)
    if not minutes then return end
    return minutes < 0.75 and '<1 min' or ('%d min'):format(math.max(1, math.floor(minutes + 0.5)))
end

return cutscenes
