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

-- What the game tells about the teleporters and the ways to travel you have, as quest-compass's add-on reads it.
-- Read-only: it only looks at what the game sends and what you send it.
local travel = require('lib/travel')

local character = {}
local STATUS, MENU, MENU_UPDATE, CHARACTER, DIALOG_CHOICE = 0x063, 0x034, 0x05C, 0x061, 0x05B
local JOB_INFO = 0x01B
local ARBITERS = {['80:458'] = true, ['87:458'] = true, ['94:458'] = true}    -- these send their list after a choice
local ARBITER_TELEPORT = 50
local SPELLS = {81, 82, 83, 120, 121, 122, 123, 124, 139, 241, 261}           -- teleport, recall, retrace, warp
local WARDROBES = {8, 10, 11, 12, 13, 14, 15, 16}
local GAME_EPOCH = 1009810800               -- 2002-01-01 in Japan: item times count from here
character.incoming = {STATUS, MENU, MENU_UPDATE, CHARACTER, JOB_INFO}

local seen = {menus = {}}                   -- what the game sent since you logged in
local asked                                 -- the arbiter's menu that is about to answer
local belongings, next_look = nil, 0        -- spells, teleport rings and warp items, looked at now and then

local function u16(data, at)
    local low, high = data:byte(at, at + 1)
    return low + high * 256
end

local function hex(data)
    return (data:gsub('.', function(c) return ('%02x'):format(c:byte()) end))
end

local function menu_of(key)
    for _, menu in pairs(travel.load().menus) do
        for _, known in ipairs(menu.keys) do
            if known == key then return true end
        end
    end
    return false
end

-- A packet from the game. Returns whether it told something.
function character.read(id, data)
    if id == STATUS and #data >= 72 and u16(data, 5) == 6 then
        seen.teleports = hex(data:sub(9, 72))
    elseif id == MENU and #data >= 46 then
        local key = u16(data, 43) .. ':' .. u16(data, 45)
        if ARBITERS[key] or not menu_of(key) then return false end
        seen.menus[key] = hex(data:sub(9, 40))
    elseif id == MENU_UPDATE and asked and #data >= 36 then
        seen.menus[asked], asked = hex(data:sub(5, 36)), nil
    elseif id == CHARACTER and #data >= 92 then
        seen.unity = data:byte(89) % 32 > 0
        if #data >= 112 then seen.master = data:byte(102) end      -- the master level of your job
    elseif id == JOB_INFO and #data >= 131 then
        local masters = {}
        for job = 1, 22 do masters[job] = data:byte(109 + job) end     -- one byte each from the first job on
        seen.masters = table.concat(masters, ',')
    else
        return false
    end
    return true
end

-- What you send the game: which arbiter you ask.
function character.sent(id, data)
    if id ~= DIALOG_CHOICE or #data < 20 then return end
    local key = ('%d:%d'):format(u16(data, 17), u16(data, 19))
    asked = ARBITERS[key] and u16(data, 9) == ARBITER_TELEPORT and key or nil
end

-- Puts what was sent into what is kept of the character. Returns whether that changed.
function character.keep(memory)
    local changed = false
    memory.menus = memory.menus or {}
    for _, key in ipairs({'teleports', 'unity', 'master', 'masters'}) do
        if seen[key] ~= nil and memory[key] ~= seen[key] then memory[key], changed = seen[key], true end
    end
    for key, value in pairs(seen.menus) do
        if memory.menus[key] ~= value then memory.menus[key], changed = value, true end
    end
    return changed
end

function character.forget()
    seen, asked, belongings = {menus = {}}, nil, nil
end

-- An enchanted item holds its charges in byte 2 and the time of its next use in bytes 5 to 8.
local function read_warp(warps, item)
    local data = item.extdata
    if not data or #data < 8 or data:byte(1) ~= 1 or data:byte(2) == 0 then return end
    for _, w in ipairs(travel.load().warp_items) do
        if w.item == item.id then
            local ready = u16(data, 5) + u16(data, 7) * 65536 + GAME_EPOCH
            if not warps[item.id] or ready < warps[item.id] then warps[item.id] = ready end
        end
    end
end

local function look()
    local found = {gear = {}, warps = {}}
    local known = windower.ffxi.get_spells and windower.ffxi.get_spells()
    if known then
        found.spells = {}
        for _, id in ipairs(SPELLS) do
            if known[id] then found.spells[id] = true end
        end
    end
    for _, bag in ipairs(WARDROBES) do
        for _, item in pairs(windower.ffxi.get_items(bag) or {}) do
            if type(item) == 'table' and item.id then
                found.gear[item.id] = true
                read_warp(found.warps, item)
            end
        end
    end
    for _, item in pairs(windower.ffxi.get_items(0) or {}) do
        if type(item) == 'table' and item.id then read_warp(found.warps, item) end
    end
    return found
end

-- Adds to progress what travel needs: teleporters, menus, spells, jobs, teleport rings and warp items.
function character.add(progress, memory)
    progress.teleports, progress.menus, progress.unity = memory.teleports, memory.menus or {}, memory.unity
    local player = windower.ffxi.get_player()
    local jobs = {}
    if player and player.main_job_id then
        jobs[player.main_job_id] = player.main_job_level or 0
        if player.sub_job_id and player.sub_job_id ~= player.main_job_id then jobs[player.sub_job_id] = player.sub_job_level or 0 end
    end
    progress.jobs = jobs
    if not belongings or os.time() >= next_look then belongings, next_look = look(), os.time() + 10 end
    progress.spells, progress.gear, progress.warps = belongings.spells, belongings.gear, belongings.warps
end
return character
