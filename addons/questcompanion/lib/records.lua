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

-- Records of Eminence: what the game sends of them. Their names and rewards are in Windower's own resources.
-- Read-only: it only looks at what the game sends. The game sends both packets when you change zones, and the
-- first one again as your counts go up. What a record waits for before the game offers it is in db/locks.lua.
local records = {}
local ACTIVE, DONE, BYTES, CHARACTER = 0x111, 0x112, 0x110, 0x061
records.incoming = {ACTIVE, DONE, BYTES, CHARACTER}

-- Of the 64 slots of the active ones, those the game lists: your own 30, one special and the limited-time one.
local OWN, SPECIAL, TIMED = 30, 42, 63
local QUARTER = 1024        -- records in each of the four packets that say which are done

local seen = {done = {}}    -- what the game sent since you logged in

local function hex(data)
    return (data:gsub('.', function(c) return ('%02x'):format(c:byte()) end))
end

local function byte(text, at)       -- at from 0, of a string of hex
    return tonumber(text:sub(at * 2 + 1, at * 2 + 2), 16)
end

-- A packet from the game. Returns whether it told something.
function records.read(id, data)
    if id == ACTIVE and #data >= 260 then
        seen.active = hex(data:sub(5, 260))
    elseif id == DONE and #data >= 136 and data:byte(133) < 4 then
        seen.done[data:byte(133)] = hex(data:sub(5, 132))
    elseif id == BYTES and #data >= 20 then
        seen.bytes = hex(data:sub(13, 20))
    elseif id == CHARACTER and #data >= 92 then
        seen.of_unity = data:byte(89) % 32
    else
        return false
    end
    return true
end

-- Puts what was sent into what is kept of the character. Returns whether that changed.
function records.keep(memory)
    local kept, changed = memory.records or {done = {}}, false
    if seen.active and kept.active ~= seen.active then kept.active, changed = seen.active, true end
    for _, key in ipairs({'bytes', 'of_unity'}) do
        if seen[key] ~= nil and kept[key] ~= seen[key] then kept[key], changed = seen[key], true end
    end
    for quarter, flags in pairs(seen.done) do
        if kept.done[quarter] ~= flags then kept.done[quarter], changed = flags, true end
    end
    if changed then memory.records = kept end
    return changed
end

function records.forget()
    seen = {done = {}}
end

-- The records you have set, the limited-time one first: {id, count, timed}. Nil while the game has not sent them.
function records.active(memory)
    local data = memory.records and memory.records.active
    if not data then return nil end
    local found = {}
    local function slot(index, timed)
        local at = index * 4
        local value = byte(data, at) + byte(data, at + 1) * 256 + byte(data, at + 2) * 65536 + byte(data, at + 3) * 16777216
        if value % 4096 > 0 then found[#found + 1] = {id = value % 4096, count = math.floor(value / 4096), timed = timed} end
    end
    slot(TIMED, true)
    slot(SPECIAL)
    for index = 0, OWN - 1 do slot(index) end
    return found
end

-- Whether a record was ever completed, nil while the game has not sent that part.
function records.done(memory, id)
    local flags = memory.records and memory.records.done[math.floor(id / QUARTER)]
    if not flags then return nil end
    local at = id % QUARTER
    local value = byte(flags, math.floor(at / 8))
    return math.floor(value / 2 ^ (at % 8)) % 2 == 1
end

-- What a record waits for, of its gates in db/locks.lua: {kind, value}, or nil when the game offers it. A gate
-- that can't be checked yet, as the game has not sent that part, locks nothing.
function records.locked(memory, gates)
    local kept = memory.records
    if not (gates and kept) then return nil end
    for _, gate in ipairs(gates) do
        local kind, value = math.floor(gate / 65536), gate % 65536
        local open = true
        if kind == 1 then
            open = records.done(memory, value) ~= false
        elseif kind == 6 and kept.bytes then
            open = byte(kept.bytes, math.floor(value / 256)) == value % 256
        elseif kind == 7 and kept.of_unity then
            open = kept.of_unity == value
        end
        if not open then return {kind = kind, value = value} end
    end
end

return records
