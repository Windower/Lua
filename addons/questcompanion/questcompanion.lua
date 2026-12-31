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

-- Quest Companion: Quest Compass's window inside the game.
-- Read-only towards the game, and writes only in its own data folder. It types a Superwarp command in chat, or unloads and loads
-- FastCS, only when you click the button for it. Windower blocks the keyboard while you type in the search field (lib/field.lua).
_addon.name = 'QuestCompanion'
_addon.author = 'quest-companion'
_addon.version = '1.0'
_addon.commands = {'questcompanion', 'qcm'}

local ui = require('lib/ui')
local zoom = require('lib/zoom')
local skin = require('lib/skin')
local map = require('lib/map')
local clock = require('lib/clock')
local story = require('lib/story')
local store = require('lib/store')
local pages = require('lib/pages')
local budget = require('lib/budget')
local travel = require('lib/travel')
local route = require('lib/route')
local tour = require('lib/tour')
local character = require('lib/character')
local cutscenes = require('lib/cutscenes')
local links = require('lib/links')
local side = require('lib/side')
local records = require('lib/records')
local waits = require('lib/waits')
local search = require('lib/search')
local ring = require('lib/ring')
local field = require('lib/field')
local model = require('lib/model')
local pace = require('lib/pace')
local scan = require('lib/scan')
local floors = require('lib/floors')

local TITLE, CONTROL = 30, 22            -- height of the title bar, width of its buttons
local SIDE, TABS, FOOT = 46, 30, 44      -- the sidebar (Mythril), the tabs below (Crystal), the icons below (Cartographer)
local GRIP = 14
local SMALLEST_WIDTH, SMALLEST_HEIGHT, MINIMIZED_WIDTH = 340, 420, 256
local BUTTONS = {{'close', 'X'}, {'max', 'O'}, {'min', '_'}}       -- from the right
local ICONS = {'find', 'log', 'tour', 'ports', 'upgrades', 'settings'}

local folder = windower.addon_path .. 'data/'
local icons = windower.addon_path .. 'icons/'
local memory, memory_of          -- what is kept, and for which character
local app = {view = {page = 'quest', scroll = {}, open = {}}, res = nil, zone = 0}
local width, height = 440, 720
local left, top                  -- nil until first shown
local shown, minimized, restore = false, false, nil
local drag                       -- {what = 'move' or 'size', x, y}: the mouse's offset
local held = false               -- a press on the window: its release is not for the game
local dirty = false              -- draw again at the next frame
local live = {}                  -- what changes while the window stands: the arrow and the way, or the frame
local opening = false            -- the window opens by itself, as soon as a character is in a zone
local next_dot, next_second, next_watch = 0, 0, 0
local list                       -- the list under the rest, as last drawn: what scrolling draws again
local done_this_frame = {}       -- scroll, move: whether that was drawn in this frame already
local waiting = {}               -- and what is to be drawn at the next

local QUEST_LOG, DIALOG_CHOICE = 0x056, 0x05B
local logs = {}                  -- the quest logs the game sent since you logged in: log -> hex flags
local stale = true               -- the quest to show has to be worked out again
local signature                  -- what the quest page showed of your progress
local job, job_for               -- the route being planned (a coroutine), and for what
local next_plan = 0
local touring                    -- the teleports route being planned (a coroutine)
local next_tour = 0
local failed                     -- the last error of planning, said once
-- The way on the map is a cream line with red stripes, as in quest-compass. Windower draws no slanted lines,
-- so it is made of small squares: at most so many for the line and for its stripes.
local LINE, STRIPES = 260, 220

travel.zone_name = function(id) return pages.zone_name(app, id) end

local draw, show

local function say(text)
    windower.add_to_chat(207, 'Quest Companion: ' .. text)
end

-- What is kept, of the character who is logged in.
local function load_memory()
    local player = windower.ffxi.get_player()
    local id = player and player.id or nil
    -- While zoning there may be no player for a moment: what is loaded stays. A logout clears it.
    if memory and (not id or memory_of == id) then return end
    memory, memory_of = id and store.load(folder .. 'memory-' .. id .. '.lua') or {}, id
    memory.ticks, memory.marks, memory.logs, memory.events = memory.ticks or {}, memory.marks or {}, memory.logs or {}, memory.events or {}
    memory.currencies = nil
    -- An expansion or quest looked at lasts until logout: the window opens where the story is in the game.
    memory.expansion, memory.quest, memory.running = nil, nil, nil
    for log, flags in pairs(logs) do memory.logs[log] = flags end
    local told = records.keep(memory)
    if character.keep(memory) or told or next(logs) then
        if id then store.save(folder .. 'memory-' .. id .. '.lua', memory) end
    end
    app.memory, stale = memory, true
    pace.set(memory.timing ~= false)
    ui.scale = memory.scale or 1
    local window = memory.window
    if window then left, top, width, height = window[1], window[2], window[3], window[4] end
end

local function keep()
    if memory_of then store.save(folder .. 'memory-' .. memory_of .. '.lua', memory) end
end

local EVENT = 4                  -- the player's status in a cutscene or menu
local waiting_for_scene          -- progress was left as it was, for a cutscene to end

local function copy(source)
    local out = {}
    for key, value in pairs(source) do out[key] = value end
    return out
end

-- What the game says about your progress, as far as it has sent it.
-- The game can send what finishes a step when its cutscene starts, and the step may say what to pick in it. So
-- during a cutscene, and while zoning, progress stays as it was before.
local function read_progress()
    local player = windower.ffxi.get_player()
    if app.progress and (not player or player.status == EVENT) then
        waiting_for_scene = true
        return
    end
    if waiting_for_scene then waiting_for_scene, stale, dirty = false, true, shown end
    local key_items, items = {}, {}
    for _, id in ipairs(windower.ffxi.get_key_items() or {}) do key_items[id] = true end
    for _, item in pairs(windower.ffxi.get_items(0) or {}) do
        if type(item) == 'table' and item.id and item.id > 0 then items[item.id] = (items[item.id] or 0) + item.count end
    end
    app.progress = {quests = copy(memory.logs), events = copy(memory.events), key_items = key_items, items = items}
    character.add(app.progress, memory)
end

local function choose_quest()
    if not stale then return end
    stale = false
    if story.follow(memory, app.progress) then keep() end
    app.quest = story.current(memory, app.progress)
    -- A step read ahead belongs to its quest.
    if app.view.peek_of ~= app.quest.id then app.view.peek = nil end
end

-- The game's bags by number; the recycle bin (17) is left out.
local STORES = {[0] = 'inventory', 'Mog Safe', 'Storage', 'Temporary', 'Mog Locker', 'Mog Satchel', 'Mog Sack', 'Mog Case',
                'Wardrobe', 'Mog Safe 2', 'Wardrobe 2', 'Wardrobe 3', 'Wardrobe 4', 'Wardrobe 5', 'Wardrobe 6',
                'Wardrobe 7', 'Wardrobe 8'}

-- What is where, over all bags: {item = {{bag, count}, ...}}, the inventory first. With wanted, only those items.
function app.holdings(wanted)
    local found = {}
    for bag = 0, #STORES do
        local count = {}
        for _, item in pairs(windower.ffxi.get_items(bag) or {}) do
            if type(item) == 'table' and item.id and item.id > 0 and (not wanted or wanted[item.id]) then
                count[item.id] = (count[item.id] or 0) + item.count
            end
        end
        for id, number in pairs(count) do
            found[id] = found[id] or {}
            table.insert(found[id], {STORES[bag], number})
        end
    end
    return found
end

-- Where the items of a quest's Bring lines are.
local function find_items(bring)
    local wanted = {}
    if #bring == 0 then return wanted end
    for _, entry in ipairs(bring) do wanted[entry.item] = true end
    local found = app.holdings(wanted)
    for id in pairs(wanted) do found[id] = found[id] or {} end
    return found
end

-- Redraw also when a later step ticks or a conversation changes the words of the step in view.
local function progress_signature()
    local quest = app.quest
    local current, done = story.step(quest, memory, app.progress)
    if app.view.peek == current then app.view.peek = nil end
    local shown = app.view.peek or current
    local details = story.details(quest)
    local parts = {quest.id, current, story.extras_ticked(quest, memory)}
    for index = current + 2, #details.steps do
        if done[index] then parts[#parts + 1] = 'done' .. index end
    end
    local step = details.steps[shown + 1]
    if step and step.after and app.progress.events[step.after.event] then parts[#parts + 1] = step.after.event end
    local bring = details.bring
    app.stored = find_items(bring)
    for _, entry in ipairs(bring) do
        for _, place in ipairs(app.stored[entry.item]) do parts[#parts + 1] = entry.item .. ':' .. place[1] .. ':' .. place[2] end
    end
    -- A wait counts down and ends on its own.
    local head, more = waits.warning(quest, shown, memory, os.time())
    parts[#parts + 1] = head
    parts[#parts + 1] = more
    return table.concat(parts, ' ')
end

local function keep_window()
    if restore or not memory then return end
    memory.window = {left, top, width, height}
    keep()
end

-- The step in view: the one you read ahead to, else the one you are on.
local function step_in_view()
    local quest = app.quest
    local number = app.view.peek or story.step(quest, memory, app.progress)
    return story.step_at(quest, memory, app.progress, number), number
end

-- Where a route leads instead of the step's: the one you asked for, else the next stop of the teleports route.
function app.destination()
    if app.view.destination then return app.view.destination end
    if memory and memory.tour and memory.tour.on and not app.view.peek then return tour.stop().to end
end

local function plan_key()
    local to = app.destination()
    return table.concat({app.quest.id, select(2, step_in_view()), app.zone, to and (to.zone or to.item) or '', to and to.spot or ''}, ' ')
end

-- The last route planned, when it is still about what is in view.
function app.current_plan()
    if app.plan and app.quest and app.plan.key == plan_key() then return app.plan end
end

function app.redraw() draw() end
function app.changed() stale, next_plan, next_tour = true, 0, 0 keep() draw() side.draw() end
-- Where you were when you clicked a name, for the Go back button. It lasts until you go elsewhere yourself.
local function remember()
    local view = app.view
    view.back = view.back or {}
    table.insert(view.back, {page = view.page, quest = memory.quest, running = memory.running, peek = view.peek, peek_of = view.peek_of,
                             destination = view.destination, option = view.option, scroll = view.scroll[view.page],
                             link = view.link, tour = memory.tour and memory.tour.on})
end

-- A route of your own, instead of the step's: {zone, spot}, or nil to follow the quest again.
function app.go_to(destination)
    app.view.destination, app.view.option, app.view.routes, app.view.peek, app.view.floor = destination, nil, nil, nil, nil
    app.view.scroll.quest, next_plan = 0, 0
    if not destination then app.view.back = nil end
    app.go('quest')
end
function app.choose_way(id)
    app.view.option, app.view.routes, app.view.scroll.quest, next_plan = id, nil, 0, 0
    draw()
end
function app.go(page)
    app.view.page = page
    if page == 'tour' then
        next_tour = 0
        if not (memory.tour and memory.tour.on) then tour.again() end     -- from where you are now
    end
    if page == 'choose' then app.view.scroll.choose = nil      -- the list opens at the quest shown
    elseif page ~= 'quest' then app.view.scroll[page] = 0 end
    draw()
end
function app.open(id)
    if app.view.page ~= 'link' then app.view.back = nil end
    memory.quest, memory.running, app.view.peek, app.view.scroll.quest, stale = id, nil, nil, 0, true
    app.view.destination, app.view.option, next_plan = nil, nil, 0
    tour.stop_route(memory)
    keep()
    app.go('quest')
end
function app.back()
    local view = app.view
    local was = view.back and table.remove(view.back)
    if not was then return app.go('quest') end
    memory.quest, memory.running, stale = was.quest, was.running, true
    if memory.tour then memory.tour.on = was.tour end
    view.page, view.peek, view.destination, view.option, view.link = was.page, was.peek, was.destination, was.option, was.link
    view.peek_of = was.peek_of
    view.scroll[was.page], view.routes, view.floor, next_plan = was.scroll, nil, nil, 0
    keep()
    draw()
end
-- Types the command in chat and sends it, as if you did: only ever on a click.
function app.superwarp(command)
    windower.send_command('input ' .. command)
end
-- Unloads FastCS, or loads it again: only ever on a click. Windower does not tell which add-ons run, so only what
-- this button did is known.
function app.fastcs(off)
    windower.send_command('lua ' .. (off and 'unload' or 'load') .. ' fastcs')
    app.fastcs_off = off
    draw()
end
function app.has_addon(name)
    local file = io.open(windower.windower_path .. 'addons/' .. name .. '/' .. name .. '.lua', 'r')
    if file then file:close() end
    return file ~= nil
end
function app.open_url(url)
    windower.open_url(url)
    say('opened in your browser.')
end
-- What a click on a name does (openMenu, openSpawns and anchor in quest-compass's ui/app.js). as_quest: the
-- name means the quest here, so it can be opened; nil to leave it to the words.
function app.follow(name, as_quest)
    if as_quest and #links.quests(name, app.quest.id) > 0 then
        remember()
        app.view.link = {name = name, as_quest = true, step = (step_in_view())}
        return app.go('link')
    end
    local sellers = links.sellers(app.res, name)
    if sellers then       -- an item a shop sells: straight to the one that is quickest to reach
        remember()
        return app.go_to({item = name, places = sellers})
    end
    local places = links.spawns(app.res, name)
    if places[1] then return app.show_map(name, places, true) end
    if not links.routes(app.res, name)[1] then return app.open_url(links.address(name)) end
    remember()
    app.view.link = {name = name, step = (step_in_view())}
    app.go('link')
end

-- The way to whichever of these places is quickest to reach for an item, with a Go back button.
function app.find_item(name, places)
    remember()
    app.go_to({item = name, places = places})
end

-- The mark behind a name that means a quest or mission.
local function state_of(name, as_quest)
    return as_quest and links.state(name, app.quest.id, app.progress) or nil
end

-- The text with its names as links, and what they do, for a row of a list.
function app.linked(text)
    local found = links.find(app.res, text)
    local calls = {}
    for index, at in ipairs(found) do
        at.state = state_of(at.name, at.as_quest)
        calls[index] = function() app.follow(at.name, at.as_quest) end
    end
    return ui.linked(text, found), calls
end

-- The same for a text that is a name and nothing else.
function app.named(name, as_quest)
    links.routes(app.res, name)
    return ui.linked(name, {{1, #name, state = state_of(name, as_quest)}}), {function() app.follow(name, as_quest) end}
end

function app.show_map(name, places, monster)
    side.open(name, links.address(name), places, {left, minimized and MINIMIZED_WIDTH or width, top}, monster)
end

-- The maps behind a link; step: the one it stood in.
function app.view_map(name, step)
    local me = app.current_plan()
    local places = links.maps(app.res, name, step, app.zone, me and me.floor or 1)
    if places[1] then app.show_map(name, places) else say('no map of that.') end
end

-- A name picked in the search: its places in one zone, in the map window.
function app.show_found(row, zone)
    local places = search.maps(row.kind, row.name, zone)
    if places[1] then
        side.open(row.name, search.url(row.name), places, {left, minimized and MINIMIZED_WIDTH or width, top}, row.kind == 'monster')
    else
        say('no map of that.')
    end
end

-- A click in the search field: what you type from now on is searched for.
function app.type_search()
    field.focus(app.view.find, function(text)
        -- Also called when the typing ends: what you scrolled to stays.
        if text ~= app.view.find then app.view.find, app.view.found, app.view.scroll.find = text, nil, 0 end
        dirty = shown
    end)
end

-- The field of the records, on the log.
function app.type_record()
    field.focus(app.view.record, function(text)
        if text ~= app.view.record then app.view.record, app.view.scroll.log = text, 0 end
        dirty = shown
    end)
end

-- From the map window: the guide comes back if it was closed or folded away.
function app.route_to(destination)
    if not shown then show() end
    minimized = false
    remember()
    app.go_to(destination)
end

app.keep = keep

-- The size of all of the window and its text. The top left corners stay where they are on the screen.
function app.set_scale(scale)
    scale = math.max(ui.sizes[1], math.min(scale, ui.sizes[#ui.sizes]))
    local ratio = ui.scale / scale
    local function moved(place)
        if place then place[1], place[2] = place[1] * ratio, place[2] * ratio end
    end
    if left then left, top = left * ratio, top * ratio end
    moved(restore)
    moved(memory.window)
    side.rescale(ratio)
    ui.scale, memory.scale = scale, scale
    app.changed()
end

local function screen()
    local settings = windower.get_windower_settings()
    return settings.ui_x_res / ui.scale, settings.ui_y_res / ui.scale
end

local function hide()
    field.blur()
    if shown then keep_window() end
    ui.clear()
    shown, drag, dirty, live, list, waiting = false, nil, false, {}, nil, {}
end

local function press(button)
    if button == 'close' then return hide()
    elseif button == 'min' then minimized = not minimized
    elseif restore and not minimized then
        left, top, width, height, restore = restore[1], restore[2], restore[3], restore[4], nil
    else
        if not restore then restore = {left, top, width, height} end
        local screen_width, screen_height = screen()
        minimized, width, height = false, math.min(720, screen_width), screen_height
        left, top = math.floor((screen_width - width) / 2), 0
    end
    draw()
end

-- Where the goal's name goes, as quest-compass places its tag: of the places around the goal, the one that covers
-- the least of the goal, you and the way. {right, down} of the goal to the text's baseline; 0 is centred on it.
local NAME_AT = {{10, -12}, {-10, -12}, {10, 18}, {-10, 18}, {0, -15}, {0, 21}, {0, -34}, {0, 40}}

local function place_name(on)
    local goal = live.goal
    if not goal then return end
    local size, wide = live.map_size, ui.width(goal.label, 9) + 6
    local keep = {{goal.x, goal.y, 6, 1000}}
    local me = windower.ffxi.get_mob_by_target('me')
    if me then
        local x, y = map.to_map(live.entry, me.x, me.y)
        x, y = zoom.point(live.zoom, x, y, size)
        keep[2] = {x, y, 9, 100}
    end
    for index = 2, #on do
        local a, b = on[index - 1], on[index]
        local steps = math.max(1, math.ceil(b.length / 4))
        for step = 0, steps do
            local t = step / steps
            keep[#keep + 1] = {a[1] + (b[1] - a[1]) * t, a[2] + (b[2] - a[2]) * t, 2, 1}
        end
    end
    local best_x, best_y, least
    for _, at in ipairs(NAME_AT) do
        local beside = at[1] > 0 and goal.x + at[1] or at[1] < 0 and goal.x + at[1] - wide or goal.x - wide / 2
        local x = math.max(0, math.min(size - wide - 4, beside))
        local y = math.max(14, math.min(size - 7, goal.y + at[2]))
        local cost = 0
        for _, point in ipairs(keep) do
            local px, py, r = point[1], point[2], point[3]
            if px > x - r and px < x + wide + r and py > y - 11 - r and py < y + 5 + r then cost = cost + point[4] end
        end
        if not least or cost < least then best_x, best_y, least = x, y, cost end
    end
    ui.place(goal.item, live.map_x + best_x, live.map_y + best_y - 11)
end

-- The way's points that are on this map: to the target on it, or up to where it leaves your floor.
local function way_on(plan, floor)
    if not (plan and plan.target and plan.walk) then return {} end
    if plan.target.map == floor then return plan.walk end
    return plan.floor == floor and plan.part or {}
end

-- The way along the map drawn now: to the target on this map, or up to where it leaves your floor.
-- A straight guess, where the ground isn't known, gets longer stripes.
local function place_route()
    if not live.line then return end
    local plan = app.current_plan()
    local points = way_on(plan, live.floor)
    local on = {}       -- the way in pixels of the map as drawn
    for index, point in ipairs(points) do
        local x, y = map.to_map(live.entry, point[1], point[2])
        on[index] = {zoom.point(live.zoom, x, y, live.map_size)}
    end
    local total = 0
    for index = 2, #on do
        on[index].length = math.sqrt((on[index][1] - on[index - 1][1]) ^ 2 + (on[index][2] - on[index - 1][2]) ^ 2)
        total = total + on[index].length
    end

    -- Puts squares of a pool along the way, at the distances next_at gives.
    local function stamp(pool, size, next_at)
        local used, along, at = 0, next_at(), 0
        for index = 2, #on do
            local a, b = on[index - 1], on[index]
            while along <= at + b.length and used < #pool do
                local t = b.length > 0 and (along - at) / b.length or 0
                local x, y = a[1] + (b[1] - a[1]) * t, a[2] + (b[2] - a[2]) * t
                if x >= 0 and y >= 0 and x <= live.map_size and y <= live.map_size then
                    used = used + 1
                    ui.place(pool[used], live.map_x + x - size / 2, live.map_y + y - size / 2)
                    ui.show(pool[used], true)
                end
                along = next_at()
            end
            at = at + b.length
        end
        for index = used + 1, #pool do ui.show(pool[index], false) end
    end

    local stretch = math.max(1, total / 750)        -- a very long way is drawn coarser, so the squares last
    local along = -3 * stretch
    stamp(live.line, 6, function() along = along + 3 * stretch return along end)
    -- A stripe is a few squares close together.
    local long, period = 3, 11
    if plan and plan.guess then long, period = 10, 22 end
    local start, into = 2, -2
    stamp(live.stripes, 4, function()
        into = into + 2
        if into > long then start, into = start + period, 0 end
        return (start + into) * stretch
    end)
    place_name(on)
end

-- The arrow that points the way you face.
local function arrow(me)
    return ('%sme%d.png'):format(icons, math.floor(((math.deg(me and me.facing or 0) + 90) % 360) / 22.5 + 0.5) % 16)
end

local dangers, dangers_of        -- the marks of the map drawn last

-- The circle around you in which gathering points are loaded.
local SCAN_RANGE, RING = 50, 48       -- yalms, and the squares the circle is made of

local function place_ring(me)
    if not live.ring then return end
    for index, square in ipairs(live.ring) do
        local seen = false
        if me then
            local turn = 2 * math.pi * index / #live.ring
            local x, y = map.to_map(live.entry, me.x + SCAN_RANGE * math.cos(turn), me.y + SCAN_RANGE * math.sin(turn))
            x, y, seen = zoom.point(live.zoom, x, y, live.map_size)
            ui.place(square, live.map_x + x - 1, live.map_y + y - 1)
        end
        ui.show(square, seen)
    end
end

local function place_me()
    if not live.me then return end
    local me = windower.ffxi.get_mob_by_target('me')
    place_ring(me)
    if not me then return ui.show(live.me, false) end
    local x, y = map.to_map(live.entry, me.x, me.y)
    local at_x, at_y, seen = zoom.point(live.zoom, x, y, live.map_size)
    ui.set_image(live.me, arrow(me))
    ui.place(live.me, live.map_x + at_x - 10, live.map_y + at_y - 10)
    ui.show(live.me, seen)
end

local LABELS = {find = 'Search', log = 'Log', tour = 'Route', ports = 'Teleports', upgrades = 'Upgrades', settings = 'Settings'}

-- The buttons to the pages: {page, the icon's name or a label, whether it is shown}.
local function pages_shown()
    local page = app.view.page
    local short = 'All'
    for _, expansion in ipairs(story.ports().expansions) do
        if expansion.id == app.quest.exp then short = expansion.short end
    end
    -- On the quest and on an expansion's list it opens the expansions; from any other page it goes back to the quest.
    local quest = {page = (page == 'quest' or page == 'choose') and 'expansions' or 'quest', label = short,
                   on = page == 'expansions' or page == 'quest' or page == 'choose' or page == 'link'}
    local out = {}
    for _, name in ipairs(ICONS) do
        out[#out + 1] = {page = name, icon = name, label = LABELS[name], on = page == name or name == 'ports' and page == 'warp'}
    end
    -- The quest comes first, but after the search in Mythril's sidebar.
    table.insert(out, skin.name == 'mythril' and 2 or 1, quest)
    return out
end

local function icon(x, y, button)
    ui.image(x, y, 22, 22, ('%s%s-%s%s.png'):format(icons, button.icon, skin.name, button.on and '-on' or ''))
end

local function go(button)
    return function()
        app.view.back = nil
        app.go(button.page)
    end
end

-- Mythril's sidebar.
local function draw_side()
    ui.rect(SIDE - 1, TITLE, 1, height - TITLE - 4, 'line')
    local y = TITLE + 8
    for _, button in ipairs(pages_shown()) do
        if button.on then skin.round(6, y, 34, 34, 'mythril-nav', {radius = 8, color = {58, 39, 42}}) end
        if button.icon then icon(12, y + 6, button)
        else ui.text((SIDE - ui.width(button.label, 9, true)) / 2, y + 9, button.label, button.on and 'go' or 'mute', 9, true) end
        ui.hit(6, y, 34, 34, go(button))
        y = y + 40
    end
end

-- Crystal's row of tabs at the bottom, left of the corner that resizes.
local function draw_tabs()
    local y = height - TABS
    skin.box(0, y, width, TABS)
    local all, total, size = pages_shown(), 0, 10
    repeat          -- smaller letters when the window is too narrow for them
        size, total = size - 1, 0
        for _, button in ipairs(all) do total = total + ui.width(button.label, size) end
    until total + 2 * #all <= width - 6 - GRIP or size <= 7
    local pad = math.max(2, math.floor((width - 6 - GRIP - total) / #all))
    local x = 6
    for _, button in ipairs(all) do
        local wide = math.floor(ui.width(button.label, size)) + pad
        if button.on then skin.button(x, y + 4, wide, TABS - 8, true) end
        ui.text(x + pad / 2, y + 7, button.label, button.on and 'ink' or 'mute', size)
        ui.hit(x, y + 4, wide, TABS - 8, go(button))
        x = x + wide
    end
end

-- Cartographer's row of icons at the bottom.
local function draw_foot()
    local all = pages_shown()
    local y, each = height - FOOT, (width - GRIP) / #all
    ui.rect(12, y, width - 24, 1, 'line')
    for index, button in ipairs(all) do
        local middle = math.floor(each * (index - 0.5))
        if button.icon then icon(middle - 11, y + 11, button)
        else ui.text(middle - ui.width(button.label, 10, true) / 2, y + 13, button.label, button.on and 'go' or 'mute', 10, true) end
        ui.hit(middle - 18, y + 4, 36, 36, go(button))
    end
end

-- The map of the zone you are in, with the step's place and you on it. Returns how tall it came out.
local MARKS = 200        -- so many dangers on the map at most
local rideable           -- the zones where a mount can be called, from db/mounts.lua
local map_zoom = zoom.new()

-- Notorious Monsters and the monsters that can be above your level, as quest-compass marks them.
local function draw_dangers(zone, floor)
    if not memory or memory.dangers == false then return end
    if memory.dangers_on_foot then
        rideable = rideable or dofile(windower.addon_path .. 'db/mounts.lua')
        if rideable[zone] then return end
    end
    local player = windower.ffxi.get_player()
    local level = player and player.main_job_level
    local key = ('%d %d %s'):format(zone, floor, tostring(level))
    if dangers_of ~= key then dangers_of, dangers = key, search.dangers(zone, level, floor) end
    local drawn, nm, high = {}, false, false
    for _, danger in ipairs(dangers) do
        local x, y = map.to_map(live.entry, danger.at[1], danger.at[2])
        local seen
        x, y, seen = zoom.point(live.zoom, x, y, live.map_size)
        seen = not seen
        -- Where marks would cover each other one is enough.
        for _, other in ipairs(drawn) do
            seen = seen or not danger.nm and math.abs(other.x - x) < 4 and math.abs(other.y - y) < 4
        end
        if not seen and #drawn < MARKS then
            drawn[#drawn + 1] = {x = x, y = y, label = danger.nm and 'Notorious Monster: ' .. danger.label or danger.label}
            local side_of = danger.nm and 8 or 4
            ui.rect(live.map_x + x - side_of / 2 - 1, live.map_y + y - side_of / 2 - 1, side_of + 2, side_of + 2, {20, 24, 29})
            ui.rect(live.map_x + x - side_of / 2, live.map_y + y - side_of / 2, side_of, side_of, danger.nm and {190, 90, 255} or {255, 150, 30})
            nm, high = nm or danger.nm, high or not danger.nm
        end
    end
    if drawn[1] then
        live.dangers = drawn
        local at = live.map_y + live.map_size - 18
        local from = live.map_x + 4
        if nm then
            ui.text(from, at, 'Notorious', {210, 140, 255}, 9, false, true)
            from = from + ui.width('Notorious', 9) + 10
        end
        if high then ui.text(from, at, 'Above your level', {255, 170, 70}, 9, false, true) end
    end
end

-- What the step in view has you scan for, when you are in its zone.
local function scanning()
    local step = app.quest and step_in_view()
    return step and step.scan and step.scan[app.zone]
end

-- The map you are on, for a step that gathers and leads to no one place.
local function gathering_floor()
    if not scanning() then return end
    local me = windower.ffxi.get_mob_by_target('me')
    return me and floors.mine(app.zone, me.x, me.y, me.z)
end

-- The gathering points found: bright when loaded now, faint when only remembered.
local function draw_scan()
    local name = scanning()
    if not name then return end
    scan.look(app.zone, name)
    live.ring = {}
    for index = 1, RING do live.ring[index] = ui.rect(live.map_x, live.map_y, 3, 3, {60, 235, 90}, 200) end
    for _, point in pairs(scan.points()) do
        local x, y = map.to_map(live.entry, point.x, point.y)
        local seen
        x, y, seen = zoom.point(live.zoom, x, y, live.map_size)
        if seen and (not point.floor or point.floor == live.floor) then
            local alpha = point.live and 255 or 110
            ui.rect(live.map_x + x - 6, live.map_y + y - 6, 12, 12, {20, 24, 29}, alpha)
            ui.rect(live.map_x + x - 5, live.map_y + y - 5, 10, 10, {60, 235, 90}, alpha)
        end
    end
end

-- The mouse at x, y: the name of the mark under it.
local function point_at(x, y)
    if not (live.dangers and live.tip) then return end
    local px, py = x - left - live.map_x, y - top - live.map_y
    local best, near = nil, 36
    for _, mark in ipairs(live.dangers) do
        local away = (mark.x - px) ^ 2 + (mark.y - py) ^ 2
        if away <= near then best, near = mark, away end
    end
    if best then
        ui.set_text(live.tip, best.label)
        ui.place(live.tip, live.map_x + math.max(0, math.min(best.x + 8, live.map_size - ui.width(best.label, 9) - 6)),
                 live.map_y + math.max(0, best.y - 20))
    end
    ui.show(live.tip, best ~= nil)
end

-- With the setting on, zooms to you, the goal and the way between. goal: {x, y} on the map, or nil; square: the one
-- highlighted when there is no goal. The whole map when there is nowhere to go. True when what is shown changes.
local function frame_way(entry, floor, goal, square)
    if not memory or not memory.zoom_route then return zoom.unframe(map_zoom) end
    local points = {}
    for _, point in ipairs(way_on(app.current_plan(), floor)) do points[#points + 1] = {map.to_map(entry, point[1], point[2])} end
    if goal then points[#points + 1] = goal
    elseif square then
        points[#points + 1] = {16 + 32 * square[1], 16 + 32 * square[2]}
        points[#points + 1] = {48 + 32 * square[1], 48 + 32 * square[2]}
    end
    if #points == 0 then return zoom.unframe(map_zoom) end
    local me = windower.ffxi.get_mob_by_target('me')
    local plan = app.current_plan()
    if me and (not app.view.floor or plan and plan.floor == floor) then points[#points + 1] = {map.to_map(entry, me.x, me.y)} end
    local key = goal and ('%d %d'):format(goal[1], goal[2]) or square and ('%d,%d'):format(square[1], square[2]) or 'way'
    return zoom.frame(map_zoom, key, points, memory.zoom_close)
end

local function draw_map(x, y, room, size)
    local view, zone = app.view, app.zone
    local maps = map.zone(zone)
    local function none(why)
        ui.rect(x, y, size, 40, 'panel')
        ui.text(x + 10, y + 11, why, 'mute')
        return 40
    end
    if not maps then return none('No map table: is the game folder right?') end
    if #maps == 0 then return none('No map of this zone.') end

    local plan = app.current_plan()
    local step = step_in_view()
    local spot
    if plan then spot = plan.target
    elseif not app.destination() and step and step.zone == zone then spot = route.spot(zone, step.spot) end
    local floor = view.floor or plan and plan.floor or spot and spot.map or gathering_floor() or 1
    if not maps[floor] then floor = 1 end
    local entry = maps[floor]
    local path, why = map.image(zone, floor, folder)
    if not path then return none(why) end

    local view_of = map_zoom
    zoom.on(view_of, zone .. ' ' .. floor)
    live.zoom = view_of
    local goal_x, goal_y, square
    if spot and spot.map == floor then
        goal_x, goal_y = map.to_map(entry, spot.world[1], spot.world[2])
        square = {math.floor((goal_x - 16) / 32), math.floor((goal_y - 16) / 32)}
    end
    square = view.square or square
    local goal = goal_x and {goal_x, goal_y}
    live.frame_way = function()
        local moved = frame_way(entry, floor, goal, square)
        -- With nowhere to go on this map, a zoomed one follows you. Not one of another floor that you picked.
        if goal or square or #way_on(app.current_plan(), floor) > 0 then return moved end
        local me = windower.ffxi.get_mob_by_target('me')
        if not me or view.floor and #maps > 1 and floors.mine(zone, me.x, me.y, me.z) ~= floor then return moved end
        return zoom.follow(view_of, map.to_map(entry, me.x, me.y)) or moved
    end
    live.frame_way()
    ui.image(x, y, size, size, zoom.image(view_of, path))
    ui.wheel(x, y, size, size, function(by, at_x, at_y)
        if zoom.turn(view_of, by < 0, (at_x - left - x) / size, (at_y - top - y) / size) then dirty = true end
    end)
    if skin.name == 'cartographer' then skin.shade(x, y, size, 70) end
    if square then
        local at_x, at_y, wide, high = zoom.square(view_of, 16 + 32 * square[1], 16 + 32 * square[2], 32, size)
        if at_x then ui.rect(x + at_x, y + at_y, wide, high, {255, 40, 40}, 90) end
    end
    -- All of the line comes before the stripes, so these are drawn on top.
    local area = {x = x, y = y, width = size, height = size}       -- where the squares and your arrow can be
    local function squares(count, side, color)
        local pool = {}
        for index = 1, count do pool[index] = ui.rect(x, y, side, side, color, 255, area) end
        return pool
    end
    live.line = squares(LINE, 6, {255, 248, 230})
    live.stripes = squares(STRIPES, 4, {194, 42, 20})
    for _, claim in ipairs(plan and plan.claims or {}) do
        if claim.spot and claim.spot.map == floor then
            local at_x, at_y = map.to_map(entry, claim.spot.world[1], claim.spot.world[2])
            local seen
            at_x, at_y, seen = zoom.point(view_of, at_x, at_y, size)
            if seen then ui.rect(x + at_x - 4, y + at_y - 4, 8, 8, 'claim') end
        end
    end
    live.entry, live.map_x, live.map_y, live.map_size, live.floor = entry, x, y, size, floor
    draw_dangers(zone, floor)
    place_route()
    draw_scan()
    local seen
    if goal_x then goal_x, goal_y, seen = zoom.point(view_of, goal_x, goal_y, size) end
    if seen then
        ui.image(x + goal_x - 7, y + goal_y - 7, 14, 14, icons .. 'goal.png')
        live.goal = {x = goal_x, y = goal_y, label = spot.label,
                     item = ui.text(x, y, spot.label, {255, 255, 255}, 9, false, true)}
        place_route()       -- again, for the name's place
    end
    live.me = ui.image(x, y, 20, 20, arrow(windower.ffxi.get_mob_by_target('me')), 255, area)
    place_me()
    if #maps > 1 then
        local label = ('Map %d/%d'):format(floor, #maps)
        local below = skin.name == 'cartographer' and size - ui.button_height - 6 or 4
        ui.button(x + size - ui.button_width(label) - 6, y + below, label, function()
            view.floor = floor % #maps + 1
            draw()
        end)
    end
    skin.mask(x, y, size, size)
    if live.dangers then        -- the name of the mark the mouse is on
        live.tip = ui.text(x + 4, y + 4, ' ', {255, 255, 255}, 9, false, true)
        ui.show(live.tip, false)
    end
    return size
end

-- The quickest way in a few words, over the map: a click shows the others.
local function draw_way(x, y, room)
    local plan = app.current_plan()
    local t = plan and plan.travel
    local way = t and t.options[t.chosen]
    if not way then return false end
    local cost = way.cost
    local name = ui.fit(way.name, room - ui.width(cost, 9, true) - 34, 9)
    local wide = math.floor(ui.width(cost, 9, true) + ui.width(name, 9) + 34)
    if skin.name == 'mythril' then
        skin.button(x, y, wide, 26, false)
    else
        skin.round(x, y, wide, 26, 'cartographer-chip', {radius = 12, color = ui.colors.bg, alpha = 225})
    end
    ui.text(x + 12, y + 5, cost, 'go', 9, true)
    ui.text(x + 22 + ui.width(cost, 9, true), y + 5, name, 'ink', 9)
    ui.hit(x, y, wide, 26, function()
        app.view.routes, app.view.scroll.quest = not app.view.routes, 0
        draw()
    end)
    return true
end

-- What the quest page says above and around the map. Returns where the list starts and how wide it is.
local function draw_quest(x, y, room, bottom)
    local plan, step, quest = app.current_plan(), step_in_view(), app.quest
    local head = plan and plan.head or step and story.words_of(step, app.progress).head or quest.name
    local eyebrow = quest.label .. ' - ' .. quest.name
    local marked, calls = app.linked(head)
    local function heading(at, wide)
        local lines = ui.wrap(marked, wide, 12, true)
        local each = ui.share(lines, calls)
        for index = 1, math.min(#lines, 2) do
            ui.text(x, at, lines[index], 'ink', 12, true, false, each[index])
            at = at + 21
        end
        return at
    end

    if skin.name == 'cartographer' then
        local size = math.floor(math.min(width, height - FOOT - 230))       -- the whole width when there is room
        local left = math.floor((width - size) / 2)
        local tall = draw_map(left, 0, size, size)
        ui.text(10, 5, ui.fit(eyebrow, width - 3 * CONTROL - 20, 9), 'ink', 9)
        local zone = app.res and app.res.zones[app.zone] and app.res.zones[app.zone].en
        if zone then
            local name, does = app.linked(zone)
            ui.text(10, 21, ui.fit(name, width - 20, 10, true), 'ink', 10, true, false, does)
        end
        draw_way(left + 10, tall - 34, size - 90)
        y = heading(tall + 8, room) + 2
        local details = story.details(quest)
        if details and #details.steps > 1 then
            local _, done = story.step(quest, app.memory, app.progress)
            local current = story.step(quest, app.memory, app.progress)
            local each = (room + 3) / #details.steps
            for index = 1, #details.steps do
                ui.rect(x + math.floor((index - 1) * each), y, math.max(1, math.floor(each) - 3), 3,
                        done[index] and 'ok' or index == current + 1 and 'go' or 'line')
            end
            y = y + 10
        end
        return y, room
    end

    if skin.name == 'crystal' then
        local lines = math.max(1, math.min(#ui.wrap(marked, room, 12, true), 2))
        local tall = 30 + 21 * lines
        skin.box(0, y, width, tall)
        ui.text(x, y + 6, ui.fit(eyebrow, room, 9), 'me', 9)
        heading(y + 23, room)
        y = y + tall + 6
        local size = math.floor(math.min(width - 10, (bottom - y) * 0.6))
        skin.box(0, y, width, size + 10)
        draw_map(math.floor((width - size) / 2), y + 5, width - 10, size)
        y = y + size + 16
        skin.box(0, y, width, bottom + 6 - y)
        return y + 8, room
    end

    ui.text(x, y, ui.fit(eyebrow, room, 9), 'mute', 9)
    y = heading(y + 16, room) + 4
    local size = math.floor(math.min(room, (bottom - y) * 0.6))
    y = y + draw_map(x + math.floor((room - size) / 2), y, room, size) + 8
    if draw_way(x, y, room) then y = y + 34 end
    return y, room
end

local function draw_content()
    local view = app.view
    local x, y, room, bottom
    if skin.name == 'crystal' then
        x, y, room, bottom = 10, TITLE + 6, width - 20, height - TABS - 12
        draw_tabs()
    elseif skin.name == 'cartographer' then
        x, y, room, bottom = 16, TITLE + 6, width - 28, height - FOOT - 4
    else
        x, y, room, bottom = SIDE + 12, TITLE + 8, width - SIDE - 20, height - GRIP - 2
    end
    local rows, title, pinned = pages[view.page](app)
    if view.back and view.back[1] then table.insert(rows, 1, {buttons = {{'Go back', app.back}}}) end
    local function warn(text, dismiss)
        table.insert(rows, 1, {text = text, color = 'claim', back = 'panel', buttons = {{'OK', function()
            dismiss()
            app.changed()
        end}}})
    end
    local ran_out = memory and memory.rings ~= false and ring.warning(memory)
    if ran_out then warn(ran_out, function() memory.lost = {} end) end
    local worn = memory and memory.warp_ring ~= false and ring.warp_warning()
    if worn then warn(worn, ring.dismiss) end
    if view.page == 'quest' then
        y = draw_quest(x, y, room, bottom)
    else
        if skin.name == 'crystal' then
            skin.box(0, y, width, bottom + 6 - y)
            y = y + 8
        end
        ui.text(x + 4, y + 1, ui.fit(title, room - 4, 12, true), 'ink', 12, true)
        y = y + 32
    end
    if pinned then          -- it does not scroll away with the rows below
        local lines, tall = ui.layout(room, {pinned}), 0
        for _, line in ipairs(lines) do tall = tall + line.height end
        ui.list(x, y, room, tall, lines, 0, function() end)
        y = y + tall
    end
    if skin.name == 'cartographer' then draw_foot() elseif skin.name == 'mythril' then draw_side() end
    list = {page = view.page, x = x, y = y, width = room, height = bottom - y, lines = ui.layout(room, rows)}
end

local draw_list

local function scrolled(to)
    app.view.scroll[list.page] = to
    -- The game waits for every mouse event: the first notch of a frame is drawn at once, the rest with the next one.
    if done_this_frame.scroll then waiting.scroll = true
    else
        done_this_frame.scroll = true
        ui.begin(list.mark)
        draw_list()
        ui.finish()
    end
end

draw_list = function()
    waiting.scroll = nil
    if not list then return end
    local scroll = app.view.scroll[list.page]
    if not scroll and list.page ~= 'choose' then scroll = 0 end
    list.mark = ui.mark()
    app.view.scroll[list.page] = ui.list(list.x, list.y, list.width, list.height, list.lines, scroll, scrolled)
end

draw = function()
    dirty = false
    if not shown then return end
    local typed = app.view.page == 'find' or (app.view.page == 'log' and app.view.log == 'records')
    if minimized or not typed then field.blur() end
    read_progress()
    choose_quest()
    signature = progress_signature()
    ui.begin()
    live, list = {}, nil
    app.style = skin.use(memory and memory.style)
    local screen_width, screen_height = screen()
    width = math.floor(math.max(SMALLEST_WIDTH, math.min(width, screen_width)))
    height = math.floor(math.max(SMALLEST_HEIGHT, math.min(height, screen_height)))
    local wide = minimized and MINIMIZED_WIDTH or width
    left = math.max(0, math.min(left or screen_width - wide - 20, screen_width - wide))
    top = math.max(0, math.min(top or 40, screen_height - (minimized and TITLE or height)))
    ui.x, ui.y = left, top

    -- While the corner is dragged the window is an empty frame: drawing it all again at every step stalls the game.
    local sizing = drag and drag.what == 'size'
    -- The window and its title bar as plain rectangles, seen only while resizing: the look is drawn over them.
    local back = not minimized and ui.rect(0, 0, width, height, 'bg', sizing and 220 or 0)
    local title = ui.rect(0, 0, wide, TITLE, 'raise', sizing and 230 or 0)
    local quest_page = app.view.page == 'quest'
    if not sizing then skin.window(wide, minimized and TITLE or height, minimized, quest_page) end
    local over_map = skin.name == 'cartographer' and quest_page and not minimized and not sizing
    if skin.name == 'crystal' and not minimized and not sizing then skin.box(0, 0, width, TITLE) end
    local function bar()
        if not over_map then
            local at = 10
            if skin.name == 'mythril' then
                ui.rect(10, 12, 6, 6, 'go')
                at = 22
                if not minimized and not sizing then ui.rect(1, TITLE - 1, width - 2, 1, 'line') end
            end
            ui.text(at, 7, 'Quest Companion', skin.name == 'crystal' and 'go' or 'ink', 10, true)
        end
        for index, button in ipairs(BUTTONS) do
            ui.text(wide - index * CONTROL + 7, 7, button[2], over_map and 'ink' or 'mute')
        end
    end
    if minimized or sizing then bar() end
    if not minimized then
        if not sizing then
            draw_content()
            bar()       -- after the content: the map may lie under it
        end
        local grip = ui.image(width - GRIP - 2, height - GRIP - 2, GRIP, GRIP, icons .. 'grip.png')
        if sizing then live.frame = {back = back, title = title, grip = grip} end
        draw_list()     -- last: scrolling draws from here on
    end
    ui.finish()
end

-- Notes when a wait for a new day began, and says when the day your step waits for has started.
local function watch_waits()
    if not (memory_of and app.progress and app.quest) then return end
    local now = os.time()
    local changed = waits.watch(memory, app.progress, now)
    local told, set = waits.notice(app.quest, memory, app.progress, now)
    if told then say(told) end
    if changed or set then
        keep()
        dirty = shown
    end
end

-- Warns when the bonus of an experience or capacity ring has run out, and of a Warp Ring left on.
local function watch_ring()
    local player = windower.ffxi.get_player()
    if not (memory_of and player and player.buffs) or windower.ffxi.get_info().zone == 0 then return ring.forget() end
    if ring.watch(memory, player.buffs, os.time()) then
        keep()
        dirty = shown
    end
    if memory.warp_ring == false then return end
    local changed, told = ring.watch_warp(os.time())
    if told then say(told) end
    if changed then dirty = shown end
end

-- What shows of a plan in the window: when this changes it is drawn again. The dots are moved without that.
local function looks(plan)
    if not plan then return '' end
    local parts = {plan.key, plan.head or '', plan.note or '', plan.floor or '', plan.target and plan.target.label or ''}
    local t = plan.travel
    if t then
        for _, part in ipairs({t.chosen, t.to, t.warp or '', t.wait or '', t.locked or ''}) do parts[#parts + 1] = part end
        for _, option in ipairs(t.options) do
            parts[#parts + 1] = option.id .. option.note .. option.cost .. (option.ask and option.ask.id or '')
            for _, leg in ipairs(option.legs) do parts[#parts + 1] = leg.text .. (leg.command or '') end
        end
    end
    for _, claim in ipairs(plan.claims) do parts[#parts + 1] = claim.name end
    return table.concat(parts, '|')
end

local function start_plan()
    local view, progress = app.view, app.progress
    local marks = tour.marks(memory)
    if view.destination and not route.to_claim(view.destination, progress, marks) then view.destination, view.option = nil, nil end
    local me = windower.ffxi.get_mob_by_target('me')
    local env = {zone = app.zone, x = me and me.x, north = me and me.y, height = me and me.z, progress = progress, marks = marks,
                 step = (step_in_view()), destination = app.destination(), option = view.option, superwarp = app.has_addon('superwarp')}
    job_for = plan_key()
    job = coroutine.create(function() return route.plan(env) end)
end

local function resume(work, slice)
    budget.job, budget.since, budget.slice = work, os.clock(), slice
    return coroutine.resume(work)
end

local function failure(what, result)
    if failed ~= result then failed = result say('could not work out ' .. what .. ': ' .. tostring(result)) end
end

-- The order of the teleports route, planned while its page is open or the route is on. It takes seconds, in the
-- frames the route to the step leaves free.
local function plan_tour(now)
    if not touring then
        if now < next_tour or minimized or drag or not app.progress then return end
        next_tour = now + 1
        if not (memory.tour and memory.tour.on or app.view.page == 'tour') then return end
        local me = windower.ffxi.get_mob_by_target('me')
        touring = tour.job(memory, app.progress, app.zone ~= 0 and {app.zone, me and me.x, me and me.y} or nil)
        if not touring then return end
    end
    local ok, result = resume(touring, 0.008)
    if coroutine.status(touring) ~= 'dead' then return end
    touring = nil
    if not ok then
        next_tour = now + 10
        failure('the teleports route', result)
    else
        next_plan, dirty = 0, true
    end
end

-- A slice of the work each frame: planning a route takes too long for one.
local function plan_route(now)
    if not job then
        if now < next_plan or minimized or drag or app.view.page ~= 'quest' or not (app.quest and app.progress) then
            return plan_tour(now)
        end
        start_plan()
    end
    -- With nothing to show yet you are waiting for it, so it may take more of the frame.
    local ok, result = resume(job, app.current_plan() and 0.004 or 0.012)
    if coroutine.status(job) ~= 'dead' then return end
    job = nil
    if not ok then
        next_plan = now + 10
        failure('the route', result)
        return
    end
    result.key = job_for
    if job_for ~= plan_key() then next_plan = 0 return end     -- something else is in view by now
    next_plan = now + 1
    local changed = looks(result) ~= looks(app.plan)
    app.plan = result
    if changed then dirty = true else place_route() end
end

show = function()
    load_memory()
    app.zone = windower.ffxi.get_info().zone
    local ok, res = pcall(require, 'resources')
    app.res = ok and res or nil
    shown, minimized, next_plan = true, false, 0
    draw()
end

-- A left press at x, y: true if it was on the window.
local function grab(x, y)
    local dx, dy = x - left, y - top
    local wide = minimized and MINIMIZED_WIDTH or width
    if dx < 0 or dy < 0 or dx >= wide or dy >= (minimized and TITLE or height) then return false end
    if dy < TITLE then
        local button = BUTTONS[math.floor((wide - dx - 1) / CONTROL) + 1]
        local link = ui.find(x, y, 'link')       -- the zone's name lies on the title bar in Cartographer
        if button then press(button[1]) elseif link then link() else drag = {what = 'move', x = dx, y = dy} end
    elseif dx >= width - GRIP and dy >= height - GRIP then
        drag = {what = 'size', x = width - dx, y = height - dy}
        draw()
    else
        local call = ui.find(x, y, 'call')
        if call then call() end
    end
    return true
end

local function drag_to(x, y)
    restore = nil
    local screen_width, screen_height = screen()
    if drag.what == 'move' then
        local wide = minimized and MINIMIZED_WIDTH or width
        left = math.max(0, math.min(x - drag.x, screen_width - wide))
        top = math.max(0, math.min(y - drag.y, screen_height - (minimized and TITLE or height)))
        if done_this_frame.move then waiting.move = true
        else
            done_this_frame.move = true
            ui.move(left, top)
        end
    else        -- the corner follows the mouse, the top left stays
        width = math.floor(math.max(SMALLEST_WIDTH, math.min(x - left + drag.x, screen_width - left)))
        height = math.floor(math.max(SMALLEST_HEIGHT, math.min(y - top + drag.y, screen_height - top)))
        -- A window that reaches past the screen at its smallest is moved back when it is drawn.
        ui.size(live.frame.back, width, height)
        ui.size(live.frame.title, width, TITLE)
        ui.place(live.frame.grip, width - GRIP - 2, height - GRIP - 2)
    end
end

-- The game sends the quest logs when you change zones: kept per character, so that a reload does not lose them.
local function read_quest_log(data)
    if #data < 38 then return end
    local log = tostring(data:byte(37) + data:byte(38) * 256)
    local flags = data:sub(5, 36):gsub('.', function(c) return ('%02x'):format(c:byte()) end)
    logs[log] = flags
    -- While zoning there may be no player for a moment: what is loaded stays the one to write to.
    if not memory_of then
        if windower.ffxi.get_player() then load_memory() end
    elseif memory.logs[log] ~= flags then
        memory.logs[log], stale, dirty = flags, true, shown
        keep()
    end
end

windower.register_event('load', function()
    if not windower.dir_exists(folder) then windower.create_dir(folder) end
    -- The quest log comes last: reading it loads what is kept, which then takes these along.
    for _, from in ipairs({character, records}) do
        for _, id in ipairs(from.incoming) do
            local data = windower.packets and windower.packets.last_incoming(id)
            if data then from.read(id, data) end
        end
    end
    local data = windower.packets and windower.packets.last_incoming(QUEST_LOG)
    if data then read_quest_log(data) end
    opening = true
    say('//qcm shows the window, //qcm find <name> searches quests, //qcm H-7 marks a square, //qcm off closes it.')
end)

windower.register_event('login', function() opening = true end)

windower.register_event('addon command', function(command, ...)
    opening = false
    local a, b = ...
    command = (command or ''):lower()
    local column, row = command:match('^([a-o])%-(%d+)$')
    if command == 'off' then side.close() return hide() end
    load_memory()
    local view = app.view
    view.back = nil
    if column and tonumber(row) >= 1 and tonumber(row) <= 15 then view.square, view.page = {column:byte() - 97, tonumber(row) - 1}, 'quest'
    elseif command == 'next' then
        -- From the map drawn now, and round to the first again.
        local count = #(map.zone(app.zone) or {})
        if count > 1 then view.floor = (live.floor or view.floor or 1) % count + 1 end
        view.page = 'quest'
    elseif command == 'times' then view.page = 'times'
    elseif command == 'quests' or command == 'records' then
        view.log, view.page, view.scroll.log = command, 'log', 0
        if command == 'records' then view.record = table.concat({...}, ' ') end
    elseif command == 'find' then view.find, view.found, view.page, view.scroll.find = table.concat({...}, ' '), nil, 'find', 0
    elseif command == 'go' then
        local words = table.concat({...}, ' ')
        if words == '' then view.destination, view.option, view.page, next_plan = nil, nil, 'quest', 0
        else
            show()
            local zones = pages.zones_like(app, words)
            if not zones[1] then return say('no zone with a way into it is called that.') end
            return app.go_to({zone = zones[1].id})
        end
    -- Given in pixels of the screen.
    elseif command == 'size' and tonumber(a) then
        width, height, restore = tonumber(a) / ui.scale, tonumber(b) and tonumber(b) / ui.scale or height, nil
    elseif command == 'pos' and tonumber(a) and tonumber(b) then left, top, restore = tonumber(a) / ui.scale, tonumber(b) / ui.scale, nil
    elseif command == 'scale' and tonumber(a) then
        show()
        return app.set_scale(tonumber(a) / 100)
    elseif command ~= '' then return say('unknown command.')
    end
    show()
end)

windower.register_event('prerender', function()
    if opening then
        local info = windower.ffxi.get_info()
        if info.zone and info.zone > 0 and windower.ffxi.get_player() then
            opening = false
            show()
        end
    end
    local now = os.clock()
    field.sync(now)
    if now >= next_dot then
        next_dot = now + 0.1
        -- Walking out of the framed part, or getting much closer, draws the map again.
        if shown and not (minimized or drag) and live.frame_way and live.frame_way() then dirty = true
        else place_me() end
        side.place_me()
        local player = windower.ffxi.get_player()
        pace.watch(player and player.status, now)
    end
    -- Also while the window is closed: a new day is worth telling then too.
    if now >= next_watch then
        next_watch = now + 1
        if not shown and memory_of and windower.ffxi.get_info().zone > 0 then
            read_progress()
            choose_quest()
        end
        watch_waits()
        watch_ring()
    end
    if pace.work() then dirty = shown end
    local drawn, why = model.work(0.006)
    if drawn then side.draw() end
    side.work()
    if why then failure('the picture', why) end
    if not shown then
        cutscenes.work(0.004)       -- a timed cutscene's words are counted also then
        return
    end
    done_this_frame = {}
    if waiting.move then waiting.move = nil ui.move(left, top) end
    if dirty then draw()
    elseif waiting.scroll and list then
        ui.begin(list.mark)
        draw_list()
        ui.finish()
    end
    plan_route(now)
    if not (minimized or drag) and cutscenes.work(0.004) then dirty = true end
    if now >= next_second then
        next_second = now + 1
        read_progress()
        if progress_signature() ~= signature and app.view.page == 'quest' and not minimized and not drag then
            dirty = true
        end
        local name = scanning()
        if name and app.view.page == 'quest' and not minimized and not drag and (scan.look(app.zone, name)
                or not app.view.floor and not app.current_plan() and (gathering_floor() or live.floor) ~= live.floor) then
            dirty = true
        end
        local info = windower.ffxi.get_info()
        clock.set(info.time and math.floor(info.time), os.time())
    end
end)

-- Mouse: 0 moved, 1 left pressed, 2 left released, 10 wheel. Returning true keeps it from the game.
windower.register_event('mouse', function(kind, x, y, delta, blocked)
    if kind == 2 and held then
        local was = drag and drag.what
        held, drag = false, nil
        if waiting.move then waiting.move = nil ui.move(left, top) end
        if was == 'size' then draw() end
        if was then keep_window() end
        return true
    end
    x, y = x / ui.scale, y / ui.scale
    -- A click anywhere ends the typing; one in the field takes the keyboard again.
    if kind == 1 then field.blur() end
    -- The map window comes first, unless the guide is being dragged.
    if not (drag or held) and side.mouse(kind, x, y, delta, blocked) then return true end
    if blocked or not shown then return end
    if kind == 0 and not drag and not minimized then point_at(x, y) end
    if kind == 0 and drag then
        drag_to(x, y)
        return true
    elseif kind == 1 then
        held = grab(x, y)
        field.sync(os.clock())
        return held
    elseif kind == 10 and not minimized then
        if x < left or y < top or x >= left + width or y >= top + height then return false end
        local turn = ui.find(x, y, 'wheel')
        if turn then turn(delta > 0 and -3 or 3, x, y) end
        return true
    end
end)

windower.register_event('keyboard', function(dik, pressed)
    local mine = field.key(dik, pressed)
    field.sync(os.clock())
    if mine then return true end
end)

windower.register_event('lose focus', function() field.release() end)

windower.register_event('incoming chunk', function(id, data)
    if id == 0x00A then ring.arrived(os.time()) end     -- in a zone, also the one you were in
    if id == QUEST_LOG then return read_quest_log(data) end
    -- Both read the packet about your character.
    local travels = character.read(id, data) and memory_of and character.keep(memory)
    local recorded = records.read(id, data) and memory_of and records.keep(memory)
    if travels then next_plan, dirty = 0, shown end
    -- Your counts go up as you fight: only the page that shows them is drawn again.
    if recorded and app.view.page == 'log' then dirty = shown end
    if travels or recorded then keep() end
end)

-- A cutscene or menu is answered when it ends, which tells that a step was done. Automated answers come halfway.
-- Only reads: returning nothing leaves the answer as it is.
windower.register_event('outgoing chunk', function(id, data, _, injected)
    character.sent(id, data)
    if id ~= DIALOG_CHOICE or #data < 20 or data:byte(15) ~= 0 or not windower.ffxi.get_player() then return end
    load_memory()
    local key = (data:byte(17) + data:byte(18) * 256) .. ':' .. (data:byte(19) + data:byte(20) * 256)
    if not memory.events[key] then
        memory.events[key] = true
        keep()
    end
    -- An add-on's answer says nothing about how fast you read.
    if not injected then pace.answered(key, os.clock()) end
end)

windower.register_event('zone change', function(zone)
    field.blur()
    app.view.floor, app.view.square, app.view.option, app.view.routes = nil, nil, nil, nil
    app.zone, next_plan = zone, 0
    pace.forget()
    scan.forget()
    dirty = shown
end)

windower.register_event('logout', function()
    side.close()
    side.forget()
    map_zoom = zoom.new()
    hide()
    field.release()
    memory, memory_of, app.memory, left, top, ui.scale = nil, nil, nil, nil, nil, 1
    logs, app.progress, app.quest, stale = {}, nil, nil, true
    job, touring, app.plan = nil, nil, nil
    tour.forget()
    character.forget()
    records.forget()
    pace.forget()
    pace.set(false)
    scan.forget()
    ring.forget()
    ring.leave()
    search.forget()
    dangers, dangers_of = nil, nil
    app.view = {page = 'quest', scroll = {}, open = {}}
end)
windower.register_event('unload', function()
    side.close()
    hide()
    field.release()
end)

search.init(windower.addon_path)
pace.init(folder .. 'reading.lua')
scan.init(folder .. 'points.lua')
side.init(app, folder, icons)
