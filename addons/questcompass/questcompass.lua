--[[
Copyright © 2026, quest-compass
All rights reserved.

Redistribution and use in source and binary forms, with or without
modification, are permitted provided that the following conditions are met:

    * Redistributions of source code must retain the above copyright
      notice, this list of conditions and the following disclaimer.
    * Redistributions in binary form must reproduce the above copyright
      notice, this list of conditions and the following disclaimer in the
      documentation and/or other materials provided with the distribution.
    * Neither the name of QuestCompass nor the
      names of its contributors may be used to endorse or promote products
      derived from this software without specific prior written permission.

THIS SOFTWARE IS PROVIDED BY THE COPYRIGHT HOLDERS AND CONTRIBUTORS "AS IS" AND
ANY EXPRESS OR IMPLIED WARRANTIES, INCLUDING, BUT NOT LIMITED TO, THE IMPLIED
WARRANTIES OF MERCHANTABILITY AND FITNESS FOR A PARTICULAR PURPOSE ARE
DISCLAIMED. IN NO EVENT SHALL quest-compass BE LIABLE FOR ANY
DIRECT, INDIRECT, INCIDENTAL, SPECIAL, EXEMPLARY, OR CONSEQUENTIAL DAMAGES
(INCLUDING, BUT NOT LIMITED TO, PROCUREMENT OF SUBSTITUTE GOODS OR SERVICES;
LOSS OF USE, DATA, OR PROFITS; OR BUSINESS INTERRUPTION) HOWEVER CAUSED AND
ON ANY THEORY OF LIABILITY, WHETHER IN CONTRACT, STRICT LIABILITY, OR TORT
(INCLUDING NEGLIGENCE OR OTHERWISE) ARISING IN ANY WAY OUT OF THE USE OF THIS
SOFTWARE, EVEN IF ADVISED OF THE POSSIBILITY OF SUCH DAMAGE.
]]

-- Quest Compass: tells the desktop app where you are and how far your quests are.
-- Read-only: it sends nothing to the game or the server, only writes files in its data folder.
_addon.name = 'QuestCompass'
_addon.author = 'quest-compass'
_addon.version = '0.12'
_addon.commands = {'questcompass', 'qc'}

local POSITION_DELAY, HEARTBEAT, PROGRESS_DELAY = 0.2, 2, 1
local QUEST_LOG, DIALOG_CHOICE, STATUS_DATA, TELEPORTS = 0x056, 0x05B, 0x063, 6
local MENU, MENU_UPDATE, CHARACTER = 0x034, 0x05C, 0x061
local BELONGINGS_DELAY = 10
local CURRENCIES = {[0x113] = 1, [0x118] = 2}                                          -- the game's two Currencies menus
local ZONE_IN, JOB_INFO, EMINENCE_LOG, MERITS = 0x00A, 0x01B, 0x112, 2
local ZONE_OUT, BAGS_DONE = 0x00B, 0x01D
local LOADING_LIMIT = 60                                                                -- seconds, in case the game never says the bags are in
local BAGS = {'inventory', 'safe', 'safe2', 'storage', 'locker', 'satchel', 'sack', 'case', 'wardrobe', 'wardrobe2',
              'wardrobe3', 'wardrobe4', 'wardrobe5', 'wardrobe6', 'wardrobe7', 'wardrobe8', 'temporary'}
local SLOTS = {'main', 'sub', 'range', 'ammo', 'head', 'neck', 'left_ear', 'right_ear', 'body', 'hands', 'left_ring',
               'right_ring', 'back', 'waist', 'legs', 'feet'}
local BONUSES = {[249] = true, [579] = true}                                          -- Dedication (EXP), Commitment (capacity points)
local FIRST_TRUST = 896                                                                 -- the spell ids of alter egos start here

-- Teleporters that show what is open only in their menu, as zone:menu. The player opens it, the add-on reads along.
local MENUS = {
    ['50:101'] = true,                                                                  -- Runic Portal
    ['231:716'] = true, ['234:581'] = true, ['240:552'] = true,                         -- outposts
    ['230:3529'] = true, ['235:598'] = true, ['239:879'] = true, ['241:879'] = true, ['256:5149'] = true,   -- Unity
}
local ARBITERS = {['80:458'] = true, ['87:458'] = true, ['94:458'] = true}              -- these send it after a choice
local ARBITER_TELEPORT = 50
local SPELLS = {81, 82, 83, 120, 121, 122, 123, 124, 139, 241, 261}                     -- teleport, recall, retrace, warp
local RINGS = {[14661] = true, [14662] = true, [14663] = true, [14664] = true, [14665] = true, [14666] = true,
               [15841] = true, [15842] = true, [15843] = true, [26176] = true, [26177] = true, [26178] = true}
local WARPS = {[28540] = true, [17040] = true}                                           -- Warp Ring, Warp Cudgel
local GAME_EPOCH = 1009810800                                                           -- 2002-01-01 in Japan: item times count from here
local WARDROBES = {8, 10, 11, 12, 13, 14, 15, 16}

local folder = windower.addon_path .. 'data/'
local quests, events = {}, {}       -- quest log type -> hex flags; finished cutscenes in order
local teleports = ''                -- which home points and survival guides are open, as hex
local teleports_kept                -- character and hex as they are in the file
local unity                         -- in a Unity? nil when not known yet
local menus, menus_of = {}, nil     -- zone:menu -> what it showed, as hex; and of which character
local asked                         -- the arbiter's menu that is about to answer
local money, money_of = {}, nil     -- Currencies menu -> {when seen, packet as hex}; and of which character
local spells, gear = nil, {}
local gil, bag                      -- gil, and {used, size} of the inventory
local experience                    -- {job, EXP, EXP needed for the next level}
local warps = {}                    -- warp item -> when it can be used again, in Unix time
local last_position, last_progress
local loading                       -- while zoning: until when progress and bags are held back
local zoned                         -- a zone change since the add-on was loaded or you logged out: the game then sent everything
local kept_of, kept_text, restored  -- whose quest logs are in the file, what it holds, and whether some still come from it
local status, masters, merits, eminence, played = {}, nil, nil, nil, nil   -- what only packets tell, for the profile
local last_profile, last_items
local next_position, next_beat, next_progress, next_belongings = 0, 0, 0, 0

local function write(name, text)
    local file = io.open(folder .. name, 'w')
    if file then
        file:write(text)
        file:close()
    end
    return file ~= nil
end

local function u16(data, at)
    local low, high = data:byte(at, at + 1)
    return low + high * 256
end

local function u32(data, at)
    return u16(data, at) + u16(data, at + 2) * 65536
end

-- Keys are sorted, so the same facts give the same text. An empty table is {}: the app takes that for an empty list too.
local function json(value)
    local kind = type(value)
    if kind == 'number' then return ('%.0f'):format(value) end
    if kind == 'boolean' then return tostring(value) end
    if kind == 'string' then
        return '"' .. value:gsub('[%c"\\]', function(c) return ('\\u%04x'):format(c:byte()) end) .. '"'
    end
    local parts = {}
    if #value > 0 then
        for i = 1, #value do parts[i] = json(value[i]) end
        return '[' .. table.concat(parts, ',') .. ']'
    end
    for key, item in pairs(value) do
        if type(item) ~= 'function' and type(item) ~= 'userdata' then parts[#parts + 1] = json(tostring(key)) .. ':' .. json(item) end
    end
    table.sort(parts)
    return '{' .. table.concat(parts, ',') .. '}'
end

-- What a menu showed is kept for the next session, one file per character.
local function load_menus()
    local player = windower.ffxi.get_player()
    if not player or menus_of == player.id then return player ~= nil end
    menus, menus_of = {}, player.id
    local file = io.open(folder .. 'menus-' .. player.id .. '.txt', 'r')
    if file then
        for line in file:lines() do
            local key, value = line:match('^(%d+:%d+) (%x+)')
            if key and (MENUS[key] or ARBITERS[key]) and #value == 64 then menus[key] = value end
        end
        file:close()
    end
    return true
end

local function save_menu(key, value)
    if #value ~= 64 or not load_menus() or menus[key] == value then return end
    menus[key] = value
    local lines = {}
    for name, text in pairs(menus) do lines[#lines + 1] = name .. ' ' .. text .. '\n' end
    table.sort(lines)
    write('menus-' .. menus_of .. '.txt', table.concat(lines))
end

-- The game may not send the teleporters again for a while (after a reload of the add-on), so they are kept per character too.
local function keep_teleports(id)
    local name = 'teleports-' .. id .. '.txt'
    if teleports == '' then
        local file = io.open(folder .. name, 'r')
        if not file then return end
        local text = file:read('*a'):match('^%x+')
        file:close()
        if not text or #text ~= 128 then return end
        teleports, teleports_kept = text, id .. ':' .. text
    elseif teleports_kept ~= id .. ':' .. teleports and write(name, teleports) then
        teleports_kept = id .. ':' .. teleports
    end
end

-- The game sends the quest logs only when you change zones, and the Records of Eminence and merit points now and then. A reload
-- of the add-on would lose them, so they are kept per character. What the game sends again replaces what comes from the file.
local function keep_logs(id)
    local name = 'logs-' .. id .. '.txt'
    if kept_of ~= id then
        kept_of, kept_text = id, nil
        local file = io.open(folder .. name, 'r')
        if file then
            for line in file:lines() do
                local kind, flags = line:match('^q (%d+) (%x+)')
                local done = line:match('^e (%x+)')
                local limit, points, max = line:match('^m (%d+) (%d+) (%d+)')
                kind = tonumber(kind)
                if kind and not quests[kind] then quests[kind], restored = flags, not zoned end
                if done then eminence = eminence or done end
                if limit then merits = merits or {limit = tonumber(limit), points = tonumber(points), max = tonumber(max)} end
            end
            file:close()
        end
    end
    local lines = {}
    for kind, flags in pairs(quests) do lines[#lines + 1] = ('q %d %s\n'):format(kind, flags) end
    if eminence then lines[#lines + 1] = 'e ' .. eminence .. '\n' end
    if merits then lines[#lines + 1] = ('m %d %d %d\n'):format(merits.limit, merits.points, merits.max) end
    table.sort(lines)
    local text = table.concat(lines)
    if text ~= '' and text ~= kept_text and write(name, text) then kept_text = text end
end

-- The game sends currencies only when their menu is opened, so what it showed is kept like the teleporter menus.
local function load_money()
    local player = windower.ffxi.get_player()
    if not player or money_of == player.id then return player ~= nil end
    money, money_of = {}, player.id
    local file = io.open(folder .. 'currencies-' .. player.id .. '.txt', 'r')
    if file then
        for line in file:lines() do
            local menu, at, packet = line:match('^([12]) (%d+) (%x+)')
            if menu then money[tonumber(menu)] = {tonumber(at), packet} end
        end
        file:close()
    end
    return true
end

local function save_money(menu, packet)
    if not load_money() then return end
    money[menu] = {os.time(), packet}
    local lines = {}
    for number = 1, 2 do
        if money[number] then lines[#lines + 1] = ('%d %d %s\n'):format(number, money[number][1], money[number][2]) end
    end
    write('currencies-' .. money_of .. '.txt', table.concat(lines))
end

-- An enchanted item holds its charges in byte 2 and the time of its next use in bytes 5 to 8.
local function read_warp(item)
    local data = item.extdata
    if not WARPS[item.id] or not data or #data < 8 or data:byte(1) ~= 1 or data:byte(2) == 0 then return end
    local ready = u16(data, 5) + u16(data, 7) * 65536 + GAME_EPOCH
    if not warps[item.id] or ready < warps[item.id] then warps[item.id] = ready end
end

-- Teleport spells, and teleport rings in the wardrobes. The inventory is written whole.
local function read_belongings()
    local known = windower.ffxi.get_spells()
    spells, gear, warps = known and {} or nil, {}, {}
    for _, id in ipairs(known and SPELLS or {}) do
        if known[id] then spells[#spells + 1] = id end
    end
    for _, bag in ipairs(WARDROBES) do
        for _, item in pairs(windower.ffxi.get_items(bag) or {}) do
            if type(item) == 'table' and RINGS[item.id] then gear[#gear + 1] = item.id end
            if type(item) == 'table' then read_warp(item) end
        end
    end
    for _, item in pairs(windower.ffxi.get_items(0) or {}) do
        if type(item) == 'table' then read_warp(item) end
    end
    table.sort(gear)
    gil = (windower.ffxi.get_items() or {}).gil
    local info = windower.ffxi.get_bag_info(0)
    bag = info and {info.count, info.max}
end

local function position()
    local info = windower.ffxi.get_info()
    local me = info.logged_in and windower.ffxi.get_mob_by_target('me')
    if not me then
        return ('"logged_in":%s,"zone":%d'):format(tostring(info.logged_in == true), info.zone or 0)
    end
    local clock = info.time and (',"time":%d'):format(math.floor(info.time)) or ''       -- minutes into the game day
    return ('"logged_in":true,"zone":%d,"x":%.2f,"y":%.2f,"z":%.2f,"facing":%.3f%s')
        :format(info.zone, me.x, me.y, me.z, me.facing or 0, clock)
end

local function progress()
    local player = windower.ffxi.get_player()
    if not player then return end
    keep_teleports(player.id)
    keep_logs(player.id)

    local key_items = {}
    for _, id in ipairs(windower.ffxi.get_key_items() or {}) do key_items[#key_items + 1] = id end
    table.sort(key_items)

    local counts, ids, items = {}, {}, {}
    for _, item in pairs(windower.ffxi.get_items(0) or {}) do
        if type(item) == 'table' and item.id and item.id > 0 then
            if not counts[item.id] then ids[#ids + 1] = item.id end
            counts[item.id] = (counts[item.id] or 0) + item.count
        end
    end
    table.sort(ids)
    for _, id in ipairs(ids) do items[#items + 1] = ('"%d":%d'):format(id, counts[id]) end

    local types, logs = {}, {}
    for kind in pairs(quests) do types[#types + 1] = kind end
    table.sort(types)
    for _, kind in ipairs(types) do logs[#logs + 1] = ('"%d":"%s"'):format(kind, quests[kind]) end

    local seen = {}
    for _, event in ipairs(events) do seen[#seen + 1] = '"' .. event .. '"' end

    load_menus()
    local keys, shown = {}, {}
    for key in pairs(menus) do keys[#keys + 1] = key end
    table.sort(keys)
    for _, key in ipairs(keys) do shown[#shown + 1] = ('"%s":"%s"'):format(key, menus[key]) end

    local jobs = {}
    if player.main_job_id then jobs[1] = ('"%d":%d'):format(player.main_job_id, player.main_job_level or 0) end
    if player.sub_job_id and player.sub_job_id ~= player.main_job_id then
        jobs[#jobs + 1] = ('"%d":%d'):format(player.sub_job_id, player.sub_job_level or 0)
    end

    local ready = {}
    for id, time in pairs(warps) do ready[#ready + 1] = ('"%d":%d'):format(id, time) end
    table.sort(ready)

    local bonus = {}
    for _, id in ipairs(player.buffs or {}) do
        if BONUSES[id] then bonus[#bonus + 1] = id end
    end
    table.sort(bonus)

    local more = (',"warps":{%s},"bonus":[%s]'):format(table.concat(ready, ','), table.concat(bonus, ','))
    if spells then more = more .. (',"spells":[%s]'):format(table.concat(spells, ',')) end
    if gil then more = more .. (',"gil":%d'):format(gil) end
    if bag then more = more .. (',"bag":[%d,%d]'):format(bag[1], bag[2]) end
    -- Only while it is about the job you have now: the game sends it again after a job change.
    if experience and experience[1] == player.main_job_id then
        more = more .. (',"exp":[%d,%d]'):format(experience[2], experience[3])
    end
    load_money()
    local held = {}
    for number = 1, 2 do
        if money[number] then held[#held + 1] = ('"%d":[%d,"%s"]'):format(number, money[number][1], money[number][2]) end
    end
    if #held > 0 then more = more .. (',"currencies":{%s}'):format(table.concat(held, ',')) end
    if restored and not zoned then more = more .. ',"kept":true' end
    if unity ~= nil then more = more .. ',"unity":' .. tostring(unity) end

    return ('{"character":%d,"key_items":[%s],"items":{%s},"quests":{%s},"events":[%s],"teleports":"%s","menus":{%s},"jobs":{%s},"gear":[%s]%s}'):format(
        player.id, table.concat(key_items, ','), table.concat(items, ','),
        table.concat(logs, ','), table.concat(seen, ','), teleports,
        table.concat(shown, ','), table.concat(jobs, ','), table.concat(gear, ','), more)
end

local function hex(data)
    return (data:gsub('.', function(c) return ('%02x'):format(c:byte()) end))
end

-- Everything about the character. What a packet tells is left out until the game has sent it.
local function profile()
    local player = windower.ffxi.get_player()
    if not player then return end
    local trusts = {}
    for id, known in pairs(windower.ffxi.get_spells() or {}) do
        if known and id >= FIRST_TRUST then trusts[#trusts + 1] = id end
    end
    table.sort(trusts)
    return json({character = player.id, name = player.name, main_job = player.main_job_id, sub_job = player.sub_job_id,
                 jobs = player.jobs, job_points = player.job_points, merits = player.merits, skills = player.skills,
                 status = status, masters = masters, merit_points = merits, eminence = eminence, played = played,
                 trusts = trusts})
end

-- What is in every bag, and what is worn.
local function belongings()
    local all = windower.ffxi.get_items()
    if not all or not all.inventory or (all.inventory.max or all.max_inventory or 0) == 0 then return end   -- while zoning
    local player = windower.ffxi.get_player()
    local bags = {}
    for _, name in ipairs(BAGS) do
        local bag = all[name]
        local size = bag and (bag.max or all['max_' .. name]) or 0
        if size > 0 and all['enabled_' .. name] ~= false then
            local held = {}
            for slot = 1, size do
                local item = bag[slot]
                if type(item) == 'table' and item.id and item.id > 0 then held[#held + 1] = {item.id, item.count} end
            end
            bags[name] = {size = size, items = held}
        end
    end
    local worn, equipment = {}, all.equipment or {}
    for _, slot in ipairs(SLOTS) do
        local index, bag = equipment[slot], equipment[slot .. '_bag']
        if index and index > 0 then
            local item = windower.ffxi.get_items(bag or 0, index)
            if item and item.id and item.id > 0 then worn[slot] = item.id end
        end
    end
    return json({character = player.id, bags = bags, equipment = worn})
end

local function read_quest_log(data)
    if #data < 38 then return end
    quests[u16(data, 37)] = hex(data:sub(5, 36))
end

-- 16 bytes each for home points, survival guides and waypoints, then 4 smaller masks.
local function read_teleports(data)
    if #data >= 13 and u16(data, 5) == MERITS then
        merits = {limit = u16(data, 9), points = data:byte(11) % 128, max = data:byte(13)}
    end
    if #data < 72 or u16(data, 5) ~= TELEPORTS then return end
    teleports = hex(data:sub(9, 72))
end

local function read_menu(data)
    if #data < 46 then return end
    local key = u16(data, 43) .. ':' .. u16(data, 45)
    if MENUS[key] then save_menu(key, hex(data:sub(9, 40))) end
end

local function read_menu_update(data)
    if asked and #data >= 36 then save_menu(asked, hex(data:sub(5, 36))) end
    asked = nil
end

local function read_character(data)
    if #data >= 20 then experience = {data:byte(13), u16(data, 17), u16(data, 19)} end
    if #data >= 92 then unity = data:byte(89) % 32 > 0 end
    if #data >= 112 then
        local points = u32(data, 89)                                                    -- Unity: 5 bits which, 5 bits rank, 17 bits points
        status = {title = u16(data, 69), rank = u16(data, 71), rank_points = u16(data, 73), home = u16(data, 75),
                  nation = data:byte(81), item_level = data:byte(85), unity = points % 32,
                  unity_rank = math.floor(points / 32) % 32, unity_points = math.floor(points / 1024) % 131072,
                  master = data:byte(102), exemplar = u32(data, 105), exemplar_needed = u32(data, 109)}
    end
end

-- Master levels of all jobs, one byte each from the first job on.
local function read_job_info(data)
    if #data < 131 then return end
    masters = {}
    for job = 1, 22 do
        local level = data:byte(109 + job)
        if level > 0 then masters[tostring(job)] = level end
    end
end

-- Which Records of Eminence are done: 1024 per packet. Only the part with Trust Ascension (1024 to 2047) is kept.
local function read_eminence(data)
    if #data >= 136 and u32(data, 133) == 1 then eminence = hex(data:sub(5, 132)) end
end

-- The zone-in packet holds the play time in seconds.
local function read_zone_in(data)
    if #data >= 164 then played = u32(data, 161) end
end

windower.register_event('load', function()
    if not windower.dir_exists(folder) then windower.create_dir(folder) end
    local data = windower.packets.last_incoming(QUEST_LOG)
    if data then read_quest_log(data) end
    data = windower.packets.last_incoming(STATUS_DATA)
    if data then read_teleports(data) end
    data = windower.packets.last_incoming(CHARACTER)
    if data then read_character(data) end
    data = windower.packets.last_incoming(JOB_INFO)
    if data then read_job_info(data) end
    data = windower.packets.last_incoming(EMINENCE_LOG)
    if data then read_eminence(data) end
    data = windower.packets.last_incoming(ZONE_IN)
    if data then read_zone_in(data) end
end)

windower.register_event('incoming chunk', function(id, data)
    if id == QUEST_LOG then read_quest_log(data)
    elseif id == STATUS_DATA then read_teleports(data)
    elseif id == MENU then read_menu(data)
    elseif id == MENU_UPDATE then read_menu_update(data)
    elseif id == CHARACTER then read_character(data)
    elseif id == JOB_INFO then read_job_info(data)
    elseif id == EMINENCE_LOG then read_eminence(data)
    elseif id == ZONE_IN then read_zone_in(data); zoned = true
    elseif id == ZONE_OUT then loading = os.clock() + LOADING_LIMIT
    elseif id == BAGS_DONE and #data >= 5 and data:byte(5) == 1 then loading, next_belongings = nil, 0
    elseif CURRENCIES[id] then save_money(CURRENCIES[id], hex(data)) end
end)

-- The game answers a cutscene or menu when it ends. Automated answers come halfway.
windower.register_event('outgoing chunk', function(id, data)
    if id ~= DIALOG_CHOICE or #data < 20 then return end
    local key = ('%d:%d'):format(u16(data, 17), u16(data, 19))
    asked = ARBITERS[key] and u16(data, 9) == ARBITER_TELEPORT and key or nil
    if data:byte(15) ~= 0 then return end
    events[#events + 1] = key
    if #events > 50 then table.remove(events, 1) end
end)

windower.register_event('logout', function()
    quests, events, teleports, last_progress = {}, {}, '', nil
    unity, menus, menus_of, asked, spells, gear, warps, next_belongings = nil, {}, nil, nil, nil, {}, {}, 0
    gil, bag, experience = nil, nil, nil
    money, money_of = {}, nil
    status, masters, merits, eminence, played, last_profile, last_items = {}, nil, nil, nil, nil, nil, nil
    loading, zoned, kept_of, kept_text, restored = nil, nil, nil, nil, nil
end)

windower.register_event('prerender', function()
    local now = os.clock()
    if now >= next_position then
        next_position = now + POSITION_DELAY
        local text = position()
        if text ~= last_position or now >= next_beat then
            last_position, next_beat = text, now + HEARTBEAT
            write('position.json', '{' .. text .. '}')
        end
    end
    -- While zoning the bags can read as empty, which would look like items you no longer have.
    local bags = windower.ffxi.get_bag_info(0)
    if loading and now >= loading then loading = nil end
    if now >= next_progress and not loading and bags and bags.max > 0 then
        next_progress = now + PROGRESS_DELAY
        if now >= next_belongings and windower.ffxi.get_player() then
            next_belongings = now + BELONGINGS_DELAY
            read_belongings()
            local about, held = profile(), belongings()
            if about and about ~= last_profile and write('profile.json', about) then last_profile = about end
            if held and held ~= last_items and write('items.json', held) then last_items = held end
        end
        local text = progress()
        if text and text ~= last_progress and write('progress.json', text) then last_progress = text end
    end
end)

windower.register_event('addon command', function()
    windower.add_to_chat(207, 'Quest Compass: ' .. (last_position and 'sending your position to the app.' or 'nothing sent yet.'))
end)
