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

-- How fast you get through cutscenes: each is timed from its start to your last answer, its scripted pauses are
-- taken off, and the median words a minute of the rest, over the last 50, says how fast you read. The add-on's own, not in quest-compass.
local cutscenes = require('lib/cutscenes')
local store = require('lib/store')

local pace = {}

local KEPT, LEAST = 50, 5       -- cutscenes counted, and how many are needed before they say anything
local SHORT = 50                -- words: an event with less is a menu or a few lines, not a cutscene
-- Words a minute nobody reads: the scene was skipped, or it was a menu whose many lines are mostly never shown.
local MOST = 400
local EVENT = 4                 -- the player's status in a cutscene or menu

local path, samples             -- {words, seconds without pauses, true} of the latest cutscenes, oldest first
local on = false
local status, start             -- as last seen, and when this cutscene began
local pending = {}              -- timed, its words not counted yet

local function readable(sample) return sample[2] > 0 and sample[1] / sample[2] * 60 <= MOST end

local function speed()
    if #samples < LEAST then return nil end
    local speeds = {}
    for index, sample in ipairs(samples) do speeds[index] = sample[1] / sample[2] * 60 end
    table.sort(speeds)
    local middle = (#speeds + 1) / 2
    return (speeds[math.floor(middle)] + speeds[math.ceil(middle)]) / 2
end

local function apply() cutscenes.speed = on and speed() or nil end

-- One file for every character: it is you who reads.
function pace.init(file)
    path, samples = file, {}
    for _, sample in ipairs(store.load(file)) do
        -- Earlier versions counted the pauses as reading (no third value), and kept impossible times too.
        if sample[3] and readable(sample) then samples[#samples + 1] = sample end
    end
end

function pace.set(value)
    if not value then start, pending = nil, {} end
    on = value
    apply()
end

-- Words a minute (nil until enough are timed), how many are timed, and how many are needed.
function pace.measured() return speed(), #samples, LEAST end

-- Throws away what was timed, also what still waits for its words.
function pace.reset()
    samples, pending = {}, {}
    store.save(path, samples)
    apply()
end

-- The player's status, several times a second. nil while zoning.
function pace.watch(now_status, now)
    if not now_status or now_status == status then return end
    status = now_status
    start = on and status == EVENT and now or nil
end

-- Your answer that ends an event. Another may follow without you getting up, so the next is timed from here.
function pace.answered(key, now)
    if not start then return end
    pending[#pending + 1] = {key = key, seconds = now - start}
    start = status == EVENT and now or nil
end

-- Once a frame, before cutscenes.work: true when a cutscene was added.
function pace.work()
    local next_one = pending[1]
    if not next_one then return end
    local words, pause = cutscenes.count(next_one.key)
    if words == nil then return end         -- still being counted
    table.remove(pending, 1)
    if not words or words < SHORT then return end
    local sample = {words, next_one.seconds - pause, true}
    if not readable(sample) then return end
    samples[#samples + 1] = sample
    while #samples > KEPT do table.remove(samples, 1) end
    store.save(path, samples)
    apply()
    return true
end

function pace.forget()
    status, start, pending = nil, nil, {}
end

return pace
