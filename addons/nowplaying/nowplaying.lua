--[[
Copyright © 2026, DutchProcrastinator
All rights reserved.

Redistribution and use in source and binary forms, with or without
modification, are permitted provided that the following conditions are met:

    * Redistributions of source code must retain the above copyright
      notice, this list of conditions and the following disclaimer.
    * Redistributions in binary form must reproduce the above copyright
      notice, this list of conditions and the following disclaimer in the
      documentation and/or other materials provided with the distribution.
    * Neither the name of NowPlaying nor the
      names of its contributors may be used to endorse or promote products
      derived from this software without specific prior written permission.

THIS SOFTWARE IS PROVIDED BY THE COPYRIGHT HOLDERS AND CONTRIBUTORS "AS IS" AND
ANY EXPRESS OR IMPLIED WARRANTIES, INCLUDING, BUT NOT LIMITED TO, THE IMPLIED
WARRANTIES OF MERCHANTABILITY AND FITNESS FOR A PARTICULAR PURPOSE ARE
DISCLAIMED. IN NO EVENT SHALL Windower BE LIABLE FOR ANY
DIRECT, INDIRECT, INCIDENTAL, SPECIAL, EXEMPLARY, OR CONSEQUENTIAL DAMAGES
(INCLUDING, BUT NOT LIMITED TO, PROCUREMENT OF SUBSTITUTE GOODS OR SERVICES;
LOSS OF USE, DATA, OR PROFITS; OR BUSINESS INTERRUPTION) HOWEVER CAUSED AND
ON ANY THEORY OF LIABILITY, WHETHER IN CONTRACT, STRICT LIABILITY, OR TORT
(INCLUDING NEGLIGENCE OR OTHERWISE) ARISING IN ANY WAY OUT OF THE USE OF THIS
SOFTWARE, EVEN IF ADVISED OF THE POSSIBILITY OF SUCH DAMAGE.
]]
-- Made using AI (Claude). Inspired by the now-playing display of the Orchestrion plug-in for Final Fantasy XIV.

_addon.name = 'NowPlaying'
_addon.author = 'DutchProcrastinator'
_addon.version = '1.11'
_addon.commands = {'nowplaying', 'np'}

local config = require('config')
local texts = require('texts')
local packets = require('packets')
local res = require('resources')

local settings = config.load({
    show = true,
    mountmuzzle = true,   -- follow MountMuzzle's setting; false if you don't load it
    center = {x = 200, y = 300},  -- where the middle of the text goes
    display = {
        bg = {alpha = 0, visible = false},
        padding = 4,
        -- The look of the BarFiller XP bar.
        text = {font = 'sans-serif', size = 12, red = 253, green = 252, blue = 250,
                stroke = {width = 1, alpha = 127, red = 136, green = 97, blue = 18}},
    },
})
local box = texts.new('Music: ${title|}', settings.display, settings)

local function half_size()
    local width, height = box:extents()
    return math.floor((width or 0) / 2), math.floor((height or 0) / 2)
end

-- The text library places the top left corner, so it is moved whenever the size changes.
local function center()
    local half_width, half_height = half_size()
    if half_width == 0 then return end  -- not drawn yet
    local x, y = settings.center.x - half_width, settings.center.y - half_height
    local old_x, old_y = box:pos()
    if x ~= old_x or y ~= old_y then box:pos(x, y) end
end

-- The library saves the settings when the mouse is released.
box:register_event('drag', function(_, x, y)
    local half_width, half_height = half_size()
    settings.center.x, settings.center.y = x + half_width, y + half_height
end)

-- Music types, as numbered in packet 0x05F.
local DAY, NIGHT, SOLO, PARTY, MOUNT, DEAD, MOG, FISHING = 0, 1, 2, 3, 4, 5, 6, 7
local zone_fields = {
    [DAY] = 'Day Music', [NIGHT] = 'Night Music', [SOLO] = 'Solo Combat Music',
    [PARTY] = 'Party Combat Music', [MOUNT] = 'Mount Music',
}
local songs = {}      -- music type -> song ID, for the current zone
local zoning = false
local visit           -- identifies this zone-in
local last_change     -- the last 0x05F the server sent, in hex
local last_check = 0
local event           -- the last cutscene or menu the server started in this zone

-- A cutscene starts its music from a script in the zone's event file, not with a packet.
local EVENT_PACKETS = {0x032, 0x033, 0x034}
local ZONE_ACTOR = 0x7FFFFFF0  -- owns the events that belong to no NPC

local function start_event(zone, id, npc)
    event = {zone = zone, id = id, npc = npc}
end

local function zone_in(data)
    local packet = packets.parse('incoming', data)
    songs = {}
    for type, field in pairs(zone_fields) do
        songs[type] = packet[field]
    end
    visit = ('%s %s %s %s'):format(tostring(packet['Player']), tostring(packet['Zone']),
        tostring(packet['Timestamp 1']), tostring(packet['Timestamp 2']))
    zoning = false
    -- A cutscene that plays on arrival comes with the zone packet.
    event = nil
    if (packet['Menu Zone'] or 0) ~= 0 then start_event(packet['Menu Zone'], packet['Menu ID']) end
end

local function event_start(data)
    local packet = packets.parse('incoming', data)
    start_event(packet['Zone'], packet['Menu ID'], packet['NPC'])
end

local function hex(data)
    return (data:gsub('.', function(c) return ('%02x'):format(c:byte()) end))
end

local function music_change(data)
    local packet = packets.parse('incoming', data)
    songs[packet['BGM Type']] = packet['Song ID']
end

-- A reload loses the music changes of this zone, and the game only keeps the last 0x05F, which
-- may be from an earlier zone. So the songs are written down on unload, in a file per character:
-- other clients use the same folder.
local function state_path()
    return windower.addon_path .. 'data/state_' .. visit:match('^%S+') .. '.txt'
end

local function save_state()
    if not visit then return end
    local file = io.open(state_path(), 'w')
    if not file then return end
    file:write(visit, '\n', last_change or '-', '\n')
    for type, song in pairs(songs) do
        file:write(type, ' ', song, '\n')
    end
    file:close()
end

local function read_state()
    if not visit then return nil end
    local file = io.open(state_path(), 'r')
    if not file then return nil end
    local text = file:read('*a')
    file:close()
    local saved_visit, change, rest = text:match('^([^\n]*)\n([^\n]*)\n(.*)$')
    if not saved_visit then return nil end
    local saved = {visit = saved_visit, change = change, songs = {}}
    for type, song in rest:gmatch('(%d+) (%d+)') do
        saved.songs[tonumber(type)] = tonumber(song)
    end
    return saved
end

local function read_at(path, offset, length)
    local file = io.open(path, 'rb')
    if not file then return nil end
    if offset then file:seek('set', offset) end
    local data = file:read(length or '*a')
    file:close()
    return data
end

-- Little-endian number of `size` bytes at position `at`, counted from 1.
local function number(data, at, size)
    local value = 0
    for i = at + size - 1, at, -1 do
        value = value * 256 + (data:byte(i) or 0)
    end
    return value
end

-- The game's file tables say where a file is: VTABLE which ROM folder, FTABLE where in it.
local function event_file(zone)
    local id = zone < 256 and 5820 + zone or 84735 + zone
    local root = windower.ffxi_path
    if not root then return nil end
    if not root:match('[\\/]$') then root = root .. '/' end
    for _, n in ipairs({'', '2', '3', '4', '5', '6', '7', '8', '9'}) do
        local base = n == '' and root or root .. 'ROM' .. n .. '/'
        local rom = read_at(base .. 'VTABLE' .. n .. '.DAT', id, 1)
        if rom and #rom == 1 and rom:byte() > 0 then
            local entry = read_at(base .. 'FTABLE' .. n .. '.DAT', id * 2, 2)
            if not entry or #entry < 2 then return nil end
            local value = number(entry, 1, 2)
            local folder = rom:byte() == 1 and 'ROM' or 'ROM' .. rom:byte()
            return ('%s%s/%d/%d.DAT'):format(root, folder, math.floor(value / 128), value % 128)
        end
    end
    return nil
end

-- The scripts in an event file with this event ID, per actor, each with its block's constants.
local function scripts(data, id)
    local found = {}
    local blocks = number(data, 1, 4)
    if blocks > 4096 then return found end
    local at = 5 + blocks * 4
    for i = 1, blocks do
        local actor, events = number(data, at, 4), number(data, at + 4, 4)
        local starts, ids = at + 8, at + 8 + events * 2
        local constants = ids + events * 2
        local count = number(data, constants, 4)
        local size_at = constants + 4 + count * 4
        local size, code = number(data, size_at, 4), size_at + 4
        for e = 0, events - 1 do
            if number(data, ids + e * 2, 2) == id then
                local first, stop = number(data, starts + e * 2, 2), size
                for other = 0, events - 1 do
                    local start = number(data, starts + other * 2, 2)
                    if start > first and start < stop then stop = start end
                end
                found[#found + 1] = {actor = actor, code = data:sub(code + first, code + stop - 1),
                                     constants = constants + 4, count = count}
                break
            end
        end
        at = at + number(data, 5 + (i - 1) * 4, 4)
    end
    return found
end

-- Opcode 0x5C sets the song of a music slot: 0x5C, slot, then 0x8000 + the song's constant.
-- Slots 0 and 1 are day and night, which is what plays during a cutscene. The script is searched,
-- not run, so this can't tell which of its songs is playing now.
local function script_songs(data, script)
    local list, seen = {}, {}
    local code = script.code
    local at = code:find('\92', 1, true)
    while at do
        local mode, operand = code:byte(at + 1), number(code, at + 2, 2)
        -- The slot is exactly 0 or 1: `5C 80` is a reference to the script's constant 92, not the opcode.
        if mode and mode <= 1 and operand >= 0x8000 and operand - 0x8000 < script.count then
            local song = number(data, script.constants + (operand - 0x8000) * 4, 4)
            if res.music[song] and not seen[song] then
                seen[song] = true
                list[#list + 1] = song
            end
        end
        at = code:find('\92', at + 1, true)
    end
    return list
end

local function event_songs()
    local path = event_file(event.zone)
    local data = path and read_at(path)
    if not data then return {} end
    local found = scripts(data, event.id)
    local script
    for _, actor in ipairs({event.npc or ZONE_ACTOR, ZONE_ACTOR}) do
        for _, candidate in ipairs(found) do
            if not script and candidate.actor == actor then script = candidate end
        end
    end
    local songs_found = script and script_songs(data, script) or {}
    -- Every actor in a scene has a script under the event's ID, and the music can be in any of
    -- them. So if the one the server named has none (or it named none), take the others'.
    if #songs_found == 0 then
        local seen = {}
        for _, candidate in ipairs(found) do
            for _, song in ipairs(script_songs(data, candidate)) do
                if not seen[song] then
                    seen[song] = true
                    songs_found[#songs_found + 1] = song
                end
            end
        end
    end
    return songs_found
end

-- The titles the running cutscene can play, or nil if its script names none.
local function cutscene_title()
    local player = windower.ffxi.get_player()
    if not event or not player or player.status ~= 4 then return nil end
    if not event.titles then
        event.titles = {}
        local own, silent = {}, false
        -- Scripts end by putting the zone's music back, which is not the cutscene's own.
        for _, song in ipairs(event_songs()) do
            if song == 0 then
                silent = true
            else
                event.titles[#event.titles + 1] = res.music[song].en
                if song ~= songs[DAY] and song ~= songs[NIGHT] then own[#own + 1] = res.music[song].en end
            end
        end
        if #own > 0 then event.titles = own end
        if #event.titles == 0 and silent then event.titles = {'None'} end
    end
    if #event.titles == 0 then return nil end
    return table.concat(event.titles, ' / ')
end

-- MountMuzzle replaces the mount music, so what the server sends isn't what plays.
-- A character's own choice is in a section under their name, the default one under <global>.
local function read_muzzle(name)
    local file = io.open(windower.windower_path .. 'addons/MountMuzzle/data/settings.xml', 'r')
    if not file then return nil end
    local text = file:read('*a')
    file:close()
    local function muzzle_in(section)
        local body = text:match('<' .. section .. '>(.-)</' .. section .. '>')
        return body and body:match('<muzzle>(%a+)</muzzle>')
    end
    return muzzle_in((name or ''):lower()) or muzzle_in('global')
end

local SILENCE = 9999  -- the track MountMuzzle plays for silence
local muzzle_songs = {silent = SILENCE, zone = 0, mount = 84, chocobo = 212}

local function current_song()
    local player = windower.ffxi.get_player()
    local info = windower.ffxi.get_info()
    if not player or not info.logged_in then return nil end
    local status = player.status

    local mounted = status == 5 or status == 85

    local day = info.time >= 6 * 60 and info.time < 18 * 60
    local idle = songs[day and DAY or NIGHT]
    if info.mog_house and songs[MOG] then idle = songs[MOG] end

    if mounted then
        local song = songs[MOUNT]
        if status == 85 and settings.mountmuzzle then
            song = muzzle_songs[read_muzzle(player.name)] or song
        end
        if song == 0 then return idle end  -- "no mount music": the zone's keeps playing
        return song
    end
    if status == 1 then
        local party = windower.ffxi.get_party()
        return songs[(party and party.party1_count or 1) > 1 and PARTY or SOLO] or idle
    end
    if status == 2 or status == 3 then return songs[DEAD] or idle end
    if (status >= 38 and status <= 43) or (status >= 50 and status <= 62) then return songs[FISHING] or idle end
    return idle
end

local function refresh()
    -- While zoning the old title stays up, so it doesn't blink at every zone change.
    if settings.show and (zoning or not windower.ffxi.get_player() or not windower.ffxi.get_info().logged_in) then
        return
    end
    local title = settings.show and cutscene_title()
    if title then
        box.title = title
        box:show()
        return
    end
    local id = settings.show and current_song()
    if not id then  -- hidden, or the zone's music isn't known
        box:hide()
        return
    end
    if id == 0 or id == SILENCE then
        box.title = 'None'
    else
        local song = res.music[id]
        box.title = song and song.en or ('Track #' .. id)
    end
    box:show()
end

-- The packet counter is 16 bits and starts over, so "newer" means less than half a round ahead.
local function newer(a, b)
    return (a - b) % 0x10000 < 0x8000
end

windower.register_event('load', function()
    -- Loaded while already in a zone: use the last packets the game received.
    local zone = windower.packets.last_incoming(0x00A)
    if zone then zone_in(zone) end
    local change = windower.packets.last_incoming(0x05F)
    local saved = read_state()
    if saved and saved.visit == visit then
        songs = saved.songs
        -- A change that arrived while the add-on was not loaded.
        if change and hex(change) ~= saved.change then music_change(change) end
    end
    if change then last_change = hex(change) end
    -- Loaded during a cutscene: take the latest event the game received since the zone packet,
    -- by sequence number. An older one is from an earlier visit.
    local player = windower.ffxi.get_player()
    if player and player.status == 4 then
        local latest, sequence
        local arrival = zone and number(zone, 3, 2)
        for _, id in ipairs(EVENT_PACKETS) do
            local data = windower.packets.last_incoming(id)
            if data and packets.parse('incoming', data)['Zone'] == windower.ffxi.get_info().zone then
                local number_of = number(data, 3, 2)
                if (not arrival or newer(number_of, arrival)) and (not sequence or newer(number_of, sequence)) then
                    latest, sequence = data, number_of
                end
            end
        end
        if latest then event_start(latest) end
    end
    refresh()
end)

windower.register_event('incoming chunk', function(id, original, modified, injected)
    if id == 0x00A then
        zone_in(modified)
    elseif id == 0x05F then
        music_change(modified)
        -- A reload compares this with the game's last one, which has no add-on's changes.
        if not injected then last_change = hex(original) end
    elseif id == 0x032 or id == 0x033 or id == 0x034 then
        event_start(modified)
    elseif id == 0x00B then
        zoning = true
        event = nil
    end
end)

windower.register_event('prerender', function()
    center()
    local now = os.clock()
    if now - last_check < 0.5 then return end
    last_check = now
    refresh()
end)

windower.register_event('logout', function()
    songs = {}
    visit = nil
    event = nil
    box:hide()
end)

windower.register_event('unload', save_state)

windower.register_event('addon command', function(command)
    command = command and command:lower()
    if command == 'show' or command == 'hide' then
        settings.show = command == 'show'
        settings:save()
        refresh()
    else
        windower.add_to_chat(207, 'NowPlaying: drag the text to move it. //np hide, //np show')
    end
end)
