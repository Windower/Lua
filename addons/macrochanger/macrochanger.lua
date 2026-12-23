--Copyright (c) 2013, Banggugyangu
--All rights reserved.

--Redistribution and use in source and binary forms, with or without
--modification, are permitted provided that the following conditions are met:

--    * Redistributions of source code must retain the above copyright
--      notice, this list of conditions and the following disclaimer.
--    * Redistributions in binary form must reproduce the above copyright
--      notice, this list of conditions and the following disclaimer in the
--      documentation and/or other materials provided with the distribution.
--    * Neither the name of <addon name> nor the
--      names of its contributors may be used to endorse or promote products
--      derived from this software without specific prior written permission.

--THIS SOFTWARE IS PROVIDED BY THE COPYRIGHT HOLDERS AND CONTRIBUTORS "AS IS" AND
--ANY EXPRESS OR IMPLIED WARRANTIES, INCLUDING, BUT NOT LIMITED TO, THE IMPLIED
--WARRANTIES OF MERCHANTABILITY AND FITNESS FOR A PARTICULAR PURPOSE ARE
--DISCLAIMED. IN NO EVENT SHALL <your name> BE LIABLE FOR ANY
--DIRECT, INDIRECT, INCIDENTAL, SPECIAL, EXEMPLARY, OR CONSEQUENTIAL DAMAGES
--(INCLUDING, BUT NOT LIMITED TO, PROCUREMENT OF SUBSTITUTE GOODS OR SERVICES;
--LOSS OF USE, DATA, OR PROFITS; OR BUSINESS INTERRUPTION) HOWEVER CAUSED AND
--ON ANY THEORY OF LIABILITY, WHETHER IN CONTRACT, STRICT LIABILITY, OR TORT
--(INCLUDING NEGLIGENCE OR OTHERWISE) ARISING IN ANY WAY OUT OF THE USE OF THIS
--SOFTWARE, EVEN IF ADVISED OF THE POSSIBILITY OF SUCH DAMAGE.

_addon.name = 'MacroChanger'
_addon.author = 'Banggugyangu'
_addon.version = '1.1.0.0'
_addon.commands = {'mc','macrochanger'}

require('logger')

-- Main job selects the book. Each column below is a set in that book.
-- Enter a subjob abbreviation between the quotes, leaving unused sets empty.
-- For example, BLM/WHM selects set 1 and BLM/RDM selects set 2.
-- Unassigned combinations and players without a subjob use the main job's Page.
-- For local overrides, append lines like BLM/WHM Page: 1 to data/settings.txt.
-- These settings take precedence over the table and survive Lua updates.
-- Keep gaps so the same subjob stays on the same set across different books.
-- 1 WHM/RUN/RNG, 2 RDM/BRD, 3 SCH, 4 BLM/SAM, 5 NIN,
-- 6 DRK/SMN, 7 DNC, 8 WAR/MNK, 9 THF/COR, 10 DRG/BLU.
-- Only PUP has both WHM and RUN, so PUP/RUN uses set 2.
local subjobs = {
    --      1      2      3      4      5      6      7      8      9      10
    WAR = {   '',    '',    '', 'SAM', 'NIN', 'DRK', 'DNC', 'MNK', 'THF', 'DRG'},
    MNK = {'RUN',    '',    '',    '', 'NIN', 'DRK', 'DNC', 'WAR',    '', 'DRG'},
    WHM = {   '', 'RDM', 'SCH', 'BLM', 'NIN', 'SMN', 'DNC',    '',    '',    ''},
    BLM = {'WHM', 'RDM', 'SCH',    '', 'NIN',    '',    '',    '',    '',    ''},
    RDM = {'WHM',    '', 'SCH', 'BLM', 'NIN', 'DRK', 'DNC', 'WAR', 'THF', 'BLU'},
    THF = {'RUN',    '',    '',    '', 'NIN', 'DRK', 'DNC', 'WAR',    '', 'DRG'},
    PLD = {'RUN',    '',    '',    '', 'NIN', 'DRK',    '', 'WAR',    '', 'BLU'},
    DRK = {'RUN', 'RDM', 'SCH', 'SAM', 'NIN',    '', 'DNC', 'WAR', 'THF', 'DRG'},
    BST = {'WHM', 'RDM', 'SCH', 'SAM', 'NIN', 'DRK', 'DNC', 'WAR', 'COR', 'DRG'},
    BRD = {'WHM',    '', 'SCH',    '', 'NIN',    '', 'DNC', 'WAR', 'COR',    ''},
    RNG = {   '',    '',    '', 'SAM', 'NIN', 'DRK',    '', 'WAR', 'COR', 'DRG'},
    SAM = {'RUN',    '',    '',    '', 'NIN', 'DRK', 'DNC', 'WAR',    '', 'DRG'},
    NIN = {'RUN',    '',    '',    '',    '', 'DRK', 'DNC', 'WAR', 'THF', 'DRG'},
    DRG = {   '',    '',    '', 'SAM', 'NIN',    '',    '', 'WAR',    '', 'BLU'},
    SMN = {'WHM', 'RDM', 'SCH', 'BLM',    '',    '',    '',    '',    '',    ''},
    BLU = {'RUN', 'RDM',    '',    '', 'NIN',    '', 'DNC', 'WAR', 'THF', 'DRG'},
    COR = {'RNG', 'BRD', 'SCH',    '', 'NIN', 'DRK', 'DNC', 'WAR',    '', 'DRG'},
    PUP = {'WHM', 'RUN', 'SCH',    '', 'NIN',    '', 'DNC', 'WAR', 'THF',    ''},
    DNC = {'RUN',    '',    '', 'SAM', 'NIN', 'DRK',    '', 'WAR', 'THF', 'DRG'},
    SCH = {'WHM', 'RDM',    '', 'BLM',    '', 'SMN',    '',    '',    '', 'BLU'},
    GEO = {'WHM', 'RDM', 'SCH', 'BLM', 'NIN',    '', 'DNC',    '',    '',    ''},
    RUN = {   '',    '',    '', 'SAM', 'NIN', 'DRK',    '', 'WAR',    '', 'BLU'},
}

-- In FFXI job ID order. These are also the default book numbers.
local jobs = {
    'WAR', 'MNK', 'WHM', 'BLM', 'RDM', 'THF', 'PLD', 'DRK', 'BST', 'BRD', 'RNG',
    'SAM', 'NIN', 'DRG', 'SMN', 'BLU', 'COR', 'PUP', 'DNC', 'SCH', 'GEO', 'RUN',
}
local macros = {}
local disabled = false
local revision = 0
local settings = windower.addon_path .. 'data/settings.txt'

local function set_page(main, sub, value)
    local page = tonumber(value)
    if not macros[main] or not macros[sub] or not page or page % 1 ~= 0 or page < 1 or page > 10 then
        notice('Invalid subjob assignment: ' .. main .. '/' .. sub .. ' Page: ' .. tostring(value))
        return
    end
    macros[main].pages[sub] = page
end

local function read_setting(line)
    -- Keep the original single spaces and colon. Do not rewrite existing files.
    local key, field, value = line:upper():match('^([A-Z/]+) ([A-Z]+):? (%S+)%s*$')
    if not key then return end
    if key == 'DISABLE' and field == 'ALL' then
        disabled = value == '1'
        return
    end
    local main, sub = key:match('^(%u%u%u)/(%u%u%u)$')
    if main and field == 'PAGE' then
        set_page(main, sub, value)
    elseif macros[key] and (field == 'BOOK' or field == 'PAGE') then
        local n = tonumber(value)
        if value == 'DISABLED' or (n and n > 0 and n % 1 == 0 and (field == 'BOOK' or n <= 10)) then
            macros[key][field] = value
        else
            notice('Invalid MacroChanger setting: ' .. line)
        end
    end
end

windower.register_event('load', function()
    for id, job in ipairs(jobs) do
        macros[job] = {BOOK = tostring(id), PAGE = '1', pages = {}}
    end
    for main, row in pairs(subjobs) do
        for page, sub in ipairs(row) do
            if sub ~= '' then set_page(main, sub:upper(), page) end
        end
    end

    local f = io.open(settings, 'r')
    if not f then
        local g = io.open(settings, 'w')
        if not g then
            notice('Cannot create data/settings.txt. Using built-in defaults.')
            return
        end
        g:write('Release Date: 9:00 PM, 4-01-13\46\n')
        g:write('Author Comment: This document is whitespace sensitive, which means that you need the same number of spaces between things as exist in this initial settings file\46\n')
        g:write('Author Comment: It looks at the first two words separated by spaces and then takes anything as the value in question if the first two words are relevant\46\n')
        g:write('Author Comment: If you ever mess it up so that it does not work, you can just delete it and MacroChanger will regenerate it upon reload\46\n')
        g:write('Author Comment: Book selects the main job book. Page is the fallback set.\n')
        g:write('Author Comment: Optional example only: BLM/WHM Page: 1\n')
        g:write('Author Comment: Use disabled instead of the main job book or page to disable switching.\n')
        g:write('Author Comment: Settings file design credited to Byrthnoth.\n\n')
        g:write('File Settings: Fill in below\nDisable All: 0\n')
        for id, job in ipairs(jobs) do
            g:write(job .. ' Book: ' .. id .. '\n' .. job .. ' Page: 1\n')
        end
        g:close()
        notice('Default MacroChanger settings created.')
        return
    end
    for line in f:lines() do read_setting(line) end
    f:close()

    -- The live repository ships a sample with three swapped/shared books.
    -- Only normalize known stock layouts, never write back to the user's file.
    local sample = macros.BLM.BOOK == '20' and macros.SCH.BOOK == '20' and (
        (macros.GEO.BOOK == '5' and macros.RUN.BOOK == '4') or
        (macros.GEO.BOOK == '21' and macros.RUN.BOOK == '22'))
    local legacy = macros.BLM.BOOK == '4' and macros.GEO.BOOK == '20' and macros.RUN.BOOK == '20'
    for id, job in ipairs(jobs) do
        if job ~= 'BLM' and job ~= 'GEO' and job ~= 'RUN' and macros[job].BOOK ~= tostring(id) then
            sample, legacy = false, false
            break
        end
    end
    if sample or legacy then
        macros.BLM.BOOK, macros.GEO.BOOK, macros.RUN.BOOK = '4', '21', '22'
        notice('Using personal book defaults for BLM (4), GEO (21) and RUN (22).')
    end
end)

local function switch(main, sub)
    revision = revision + 1
    local current = revision
    local config = macros[main]
    if not config or disabled or config.BOOK == 'DISABLED' or config.PAGE == 'DISABLED' then return end
    local page = config.pages[sub] or config.PAGE
    windower.chat.input('/macro book ' .. config.BOOK)
    coroutine.sleep(1.2)
    -- A second job change may have superseded this one during the book switch.
    if current ~= revision or disabled then return end
    windower.chat.input('/macro set ' .. page)
    log(main .. '/' .. (sub or '---') .. ' - Book: ' .. config.BOOK .. ' Page: ' .. page)
end

windower.register_event('job change', function(main_id, _, sub_id)
    local player = windower.ffxi.get_player()
    local main = jobs[main_id] or (player and player.main_job)
    local sub = jobs[sub_id]
    if sub_id == nil and player then sub = player.sub_job end
    switch(main, sub)
end)

windower.register_event('addon command', function(command, option)
    command = (command or 'help'):lower()
    if command == 'disableall' and (option == 'on' or option == 'off') then
        disabled = option == 'on'
        revision = revision + 1
        notice(disabled and 'All automated macro switching disabled.' or 'Automated macro switching enabled.')
    elseif command == 'apply' then
        local player = windower.ffxi.get_player()
        if player then switch(player.main_job, player.sub_job) end
    else
        log('MacroChanger: //mc apply | //mc disableall on | //mc disableall off')
        log('Optional data/settings.txt format: BLM/WHM Page: 1 (sets 1-10). Reload after editing.')
    end
end)
