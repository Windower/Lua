--[[
Copyright © 2024, Windower
All rights reserved.

Redistribution and use in source and binary forms, with or without
modification, are permitted provided that the following conditions are met:

    * Redistributions of source code must retain the above copyright
      notice, this list of conditions and the following disclaimer.
    * Redistributions in binary form must reproduce the above copyright
      notice, this list of conditions and the following disclaimer in the
      documentation and/or other materials provided with the distribution.
    * Neither the name of hovershot nor the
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

_addon.name = 'hovershot'
_addon.author = 'Rubenator'
_addon.version = '1.2'
_addon.language = 'english'
_addon.commands = {'hovershot'}

require('chat')
require('functions')
require('logger')
require('sets')
require('vectors')
local config = require('config')
local texts = require('texts')
local packets = require('packets')
local res = require('resources')

local hovershotJAID = res.job_abilities:with('en','Hover Shot').id
local hovershotBuffID = res.buffs:with('en','Hover Shot').id
local rangedSkills = S{25, 26}-- archery, marksmanship
local rangedWeaponskills = res.weapon_skills:filter(function(ws) return rangedSkills:contains(ws.skill) end)

local MAX_STACKS = 25
local SHOT_TIMEOUT = 0.5    -- seconds to wait for a shot's hov1 particle before judging it by distance
local LATE_PARTICLE = 1.5   -- a particle this long after a shot was resolved still belongs to it

local now = require('socket').gettime

local defaults = {}
defaults.pos = {}
defaults.pos.x = 0
defaults.pos.y = 0
defaults.text = {}
defaults.text.size = 10
defaults.text.alpha = 200
defaults.text.red = 200
defaults.text.green = 200
defaults.text.blue = 200
defaults.text.stroke = {}
defaults.text.stroke.width = 2
defaults.text.stroke.alpha = 200
defaults.text.stroke.red = 20
defaults.text.stroke.green = 20
defaults.text.stroke.blue = 20
defaults.bg = {}
defaults.bg.alpha = 0
defaults.bg.red = 30
defaults.bg.green = 30
defaults.bg.blue = 30
defaults.flags = {}
defaults.flags.draggable = true
defaults.StrokeWidth = 2
-- OK: you're far enough, but don't shoot yet (your
-- position isn't sent yet, so the shot may not count)
defaults.WaitColor = {red = 200, green = 200, blue = 0, alpha = 255}
-- OK: far enough, and sent
defaults.GoodColor = {red = 0, green = 200, blue = 0, alpha = 255}

local settings = config.load(defaults)
local colors = {}
for _, key in ipairs({'WaitColor', 'GoodColor'}) do
    local color, default = type(settings[key]) == 'table' and settings[key] or {}, defaults[key]
    local values = {}
    for i, channel in ipairs({'red', 'green', 'blue', 'alpha'}) do
        values[i] = tonumber(color[channel]) or default[channel]
    end
    colors[key] = values
end
local good_text = ("OK!"):text_color(unpack(colors.GoodColor, 1, 3))
local wait_text = ("OK?"):text_color(unpack(colors.WaitColor, 1, 3))

if settings.text.stroke.width > 0 then
    settings.StrokeWidth = settings.text.stroke.width
end

local text = texts.new('hovershot ${stacks}: ${distance} ${ok}', settings)
text:hide()

local CUTSCENE = 4
local playerStatus = nil
local visible = false
local function refresh_visibility()
    if visible and playerStatus ~= CUTSCENE then
        text:show()
    else
        text:hide()
    end
end
local function show()
    visible = true
    refresh_visibility()
end
local function hide()
    visible = false
    refresh_visibility()
end

local shown = {}
local function set_text(key, value)
    if shown[key] == value then
        return
    end
    shown[key] = value
    text[key] = value
end

local function logged_in()
    local info = windower.ffxi.get_info()
    return info and info.logged_in
end

local function finite(value)
    local n = tonumber(value)
    return n and n == n and n ~= math.huge and n ~= -math.huge and n or nil
end

local commands = {}
commands.drag = function()
    text:draggable(not text:draggable())
    config.save(settings)
    log('text dragging ' .. (text:draggable() and 'on' or 'off'))
end
commands.draggable = commands.drag
commands.stroke = function(value)
    local width = finite(value)
    if value ~= nil and (not width or width < 0) then
        error('//hovershot stroke [width] (0: off)')
        return
    end
    if width and width > 0 then
        settings.StrokeWidth = width
    elseif not width then
        width = text:stroke_width() > 0 and 0 or (settings.StrokeWidth > 0 and settings.StrokeWidth or defaults.StrokeWidth)
    end
    text:stroke_width(width)
    config.save(settings)
    log(width > 0 and ('text stroke on (width %s)'):format(width) or 'text stroke off')
end
commands.position = function(value, value2)
    local x, y = finite(value), finite(value2)
    if not x or not y then
        error('//hovershot pos <x> <y>')
        return
    end
    text:pos(x, y)
    config.save(settings)
    log(('text moved to %s, %s'):format(x, y))
end
commands.pos = commands.position

windower.register_event('addon command', function(command, ...)
    local handler = commands[command and command:lower()]
    if not handler then
        warning('//hovershot drag (toggles dragging the text) | stroke [width] (toggles the text stroke, or sets its width; 0: off)'
            .. ' | pos <x> <y> (moves the text)')
        return
    end
    if not logged_in() then
        error('log in first: settings are saved per character')
        return
    end
    handler(...)
end)

local playerID = nil
local hovershotBuff = false
local stacks = 0

local lastReportedPosition = nil
local lastEndShotPosition = nil

local lastMobIDShot = -1

local scheduledTimeout = nil    -- the pending shot's timeout (closed when its particle, or the next shot, settles it)
local tempEndShotPosition = nil  -- where the pending shot ended (the last position sent)
local particle = false           -- a hov1 particle came before its shot's action
local particleAt = nil
local lastJudged = nil           -- {at, success, particle, before}: the last shot counted (its particle can come late)

local function calcDistance(finish, start)
    start = start or lastEndShotPosition
    finish = finish or lastReportedPosition
    return start and finish and (V{finish.x, finish.y} - V{start.x, start.y}):length()
end

local previousPosition = nil     -- your client position at the previous check (0.1 s ago)

local function samePosition(a, b)
    return a and b and a.x == b.x and a.y == b.y and a.z == b.z
end

-- pos: your client position now. OK! only once you've stopped there and that position has been sent (0x015).
local function update_pos(pos)
    if not pos then
        return
    end
    local stopped = samePosition(pos, previousPosition)
    previousPosition = {x = pos.x, y = pos.y, z = pos.z}
    local distance = calcDistance(pos)
    if not distance then
        return
    end
    if distance >= 9.9 then
        distance = 9.9
    end
    set_text('distance', ("%.1f'"):format(distance))
    if distance < 1 then
        set_text('ok', '')
    elseif stopped and samePosition(pos, lastReportedPosition) then
        set_text('ok', good_text)
    else
        set_text('ok', wait_text)
    end
end

local function show_stacks()
    set_text('stacks', stacks)
    show()
end

local function cancelTimeout()
    if scheduledTimeout then
        coroutine.close(scheduledTimeout)
        scheduledTimeout = nil
    end
end

-- Counts a shot: hoverSuccess (its particle came) or judged by how far you moved since the last shot.
local function handleShot(hoverSuccess)
    if not hovershotBuff then
        return
    end
    local pos = tempEndShotPosition or lastReportedPosition
    local distance = calcDistance(pos)
    local success = hoverSuccess or (distance ~= nil and distance >= 1)
    lastJudged = {at = now(), success = success, particle = hoverSuccess, before = stacks}
    stacks = success and math.min(stacks + 1, MAX_STACKS) or 1
    tempEndShotPosition = nil
    lastEndShotPosition = pos
    show_stacks()
end

local function timeout()
    scheduledTimeout = nil
    handleShot(false)
end

-- Your shot (or ranged weaponskill) at target ended.
local function shotEnded(target)
    if scheduledTimeout then
        -- (a second shot ended before the first one's particle or timeout)
        cancelTimeout()
        handleShot(false)
    end
    -- a new target starts the count over
    if target ~= lastMobIDShot then
        lastMobIDShot = target
        stacks = 0
    end
    tempEndShotPosition = lastReportedPosition
    if particle and now() - particleAt <= SHOT_TIMEOUT then
        particle = false
        handleShot(true)
        return
    end
    particle = false
    scheduledTimeout = coroutine.schedule(timeout, SHOT_TIMEOUT)
end

-- A hov1 particle on you.
local function onParticle()
    if scheduledTimeout then
        cancelTimeout()
        handleShot(true)
    elseif lastJudged and not lastJudged.particle and now() - lastJudged.at <= LATE_PARTICLE then
        -- Late: its shot was already judged by distance. If that reset the stacks, the particle says it counted.
        lastJudged.particle = true
        if not lastJudged.success then
            lastJudged.success = true
            stacks = math.min(lastJudged.before + 1, MAX_STACKS)
            show_stacks()
        end
    else
        -- (the next shot's: its action hasn't arrived yet)
        particle = true
        particleAt = now()
    end
end

-- Clears the tracking (stacks, positions, the pending shot).
local function reset()
    cancelTimeout()
    particle = false
    tempEndShotPosition = nil
    lastJudged = nil
    lastReportedPosition = nil
    lastEndShotPosition = nil
    previousPosition = nil
    lastMobIDShot = -1
    stacks = 0
    set_text('distance', '')
    set_text('ok', '')
    hide()
end

local function initialize()
    if not logged_in() then
        return
    end
    local player = windower.ffxi.get_player()
    if not player then
        return
    end
    playerID = player.id
    playerStatus = player.status
    hovershotBuff = S(player.buffs):contains(hovershotBuffID)
end
windower.register_event('login', initialize)
windower.register_event('logout', function()
    playerID = nil
    playerStatus = nil
    hovershotBuff = false
    reset()
end)
windower.register_event('gain buff', function(buff_id)
    if buff_id ~= hovershotBuffID then
        return
    end
    hovershotBuff = true
    reset()
    show_stacks()
end)
windower.register_event('lose buff', function(buff_id)
    if buff_id ~= hovershotBuffID then
        return
    end
    hovershotBuff = false
    reset()
end)
windower.register_event('zone change', function()
    reset()
end)
windower.register_event('status change', function(new_status)
    playerStatus = new_status
    refresh_visibility()
end)

-- in 0x028 Action: your shots end (category 2, or 3 with an archery / marksmanship weaponskill),
-- start (12), and Hover Shot uses (6).
local function on_action(data)
    if not hovershotBuff then
        return
    end
    local packet = packets.parse('incoming', data)
    local category, actor = packet['Category'], packet['Actor']
    if not playerID or actor ~= playerID then
        return
    end
    if category == 6 and packet['Param'] == hovershotJAID then
        -- Using hovershot ja resets stacks, even while effect already active
        reset()
        show_stacks()
        return
    end
    if category == 2 or (category == 3 and rangedWeaponskills[packet['Param']]) then
        shotEnded(packet['Target 1 ID'])
    elseif category == 12 then
        -- start shot (or interrupted): the previous shot is judged now
        if scheduledTimeout then
            cancelTimeout()
            handleShot(false)
        end
        particle = false
        tempEndShotPosition = nil
    end
end

-- in 0x063 type 9 (Status Icons): whether the buff is on (e.g. after a login, before or without a 'gain buff'). The
-- blank one sent after a Zone In has no buff ids at all and is skipped.
local function on_status_icons(data)
    local packet = packets.parse('incoming', data)
    if packet['Order'] ~= 9 then
        return
    end
    local found, any = false, false
    for i = 1, 32 do
        local id = packet['Buffs ' .. i]
        if id and id ~= 0 then
            any = true
        end
        if id == hovershotBuffID then
            found = true
        end
    end
    if any and found ~= hovershotBuff then
        hovershotBuff = found
        reset()
    end
end

windower.register_event('outgoing chunk', function(id,original,modified,injected,blocked)
    if id == 0x00C then
        local player = windower.ffxi.get_player()
        if player then
            playerID = player.id
        end
    elseif hovershotBuff and id == 0x015 and not blocked then
        local packet = packets.parse('outgoing', modified)
        lastReportedPosition = {x=packet.X, y=packet.Y, z=packet.Z}
    end
end)
windower.register_event('incoming chunk', function(id,original,modified,injected,blocked)
    if injected then
        return
    end
    if id == 0x028 then
        on_action(original)
    elseif id == 0x063 then
        on_status_icons(original)
    elseif id == 0x038 then
        if not hovershotBuff then
            return
        end
        local packet = packets.parse('incoming', original)
        if packet.Type == "hov1" and playerID and packet.Mob == playerID then
            onParticle()
        end
    elseif id == 0x00E then
        if lastMobIDShot == -1 or original:unpack('I', 0x05) ~= lastMobIDShot then
            return
        end
        local packet = packets.parse('incoming', original)
        -- Status is only current when the update carries vitals (Mask bit 2); 2 / 3: dead.
        if packet['Mask'] and packet['Mask'] % 8 >= 4
                and (packet['Status'] == 2 or packet['Status'] == 3) then
            reset()
        end
    end
end)
-- Your current position (the client's, not yet sent) every 0.1 s, while there's a shot to measure from.
local loop_error = nil
local function watch_position()
    if not hovershotBuff or not lastEndShotPosition then
        return
    end
    local ok, err = pcall(update_pos, windower.ffxi.get_mob_by_target('me'))
    if not ok and err ~= loop_error then
        error(err)
    end
    loop_error = not ok and err or nil
end
watch_position:loop(0.1)

initialize()
if hovershotBuff then
    show_stacks()
end
