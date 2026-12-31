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

-- A second window with a map, to leave open beside the guide: where a name in a text is, or where a monster appears,
-- with a picture of that monster.
local ui = require('lib/ui')
local skin = require('lib/skin')
local map = require('lib/map')
local floors = require('lib/floors')
local model = require('lib/model')
local zoom = require('lib/zoom')

local side = {}
local TITLE, EDGE, GRIP, BELOW = 30, 8, 14, 116     -- BELOW: the room for the words and buttons under the map
local SMALLEST, DOT = 240, 6
local surface = ui.surface('questcompanion_map_')
local app                       -- as in the add-on: res, zone, memory
local folder, icons
local shown                     -- {name, url, places, index, monster, big}
local x, y, size                -- the window's corner and the map's size; nil until first shown
local drag, held = nil, false
local live = {}
local map_zoom = zoom.new()
local zoomed = false              -- draw again at the next frame

function side.init(shared, data_folder, icon_folder)
    app, folder, icons = shared, data_folder, icon_folder
end

local function screen()
    local settings = windower.get_windower_settings()
    return settings.ui_x_res / ui.scale, settings.ui_y_res / ui.scale
end

local function width() return size + 2 * EDGE end
local function height() return TITLE + EDGE + size + BELOW end

local function arrow(me)
    return ('%sme%d.png'):format(icons, math.floor(((math.deg(me and me.facing or 0) + 90) % 360) / 22.5 + 0.5) % 16)
end

-- You, while the map in the window is the one you are on. It follows you.
function side.place_me()
    if not (shown and live.me) then return end
    local me = windower.ffxi.get_mob_by_target('me')
    local place = shown.places[shown.index]
    local on = me and app.zone == place.zone
    if on and #(map.zone(app.zone) or {}) > 1 then on = floors.mine(app.zone, me.x, me.y, me.z) == place.map end
    local at_x, at_y
    if on then at_x, at_y = map.to_map(live.entry, me.x, me.y) end
    local was = ui.use(surface)
    if on then on = at_x >= 0 and at_x <= 512 and at_y >= 0 and at_y <= 512 end
    if on then at_x, at_y, on = zoom.point(map_zoom, at_x, at_y, size) end
    if on then
        ui.set_image(live.me, arrow(me))
        ui.place(live.me, live.x + at_x - 10, live.y + at_y - 10)
        ui.show(live.me, true)
    else
        ui.show(live.me, false)
    end
    ui.use(was)
end

local function draw_map(at_x, at_y, place)
    local maps = map.zone(place.zone)
    local entry = maps and maps[place.map]
    local path, why
    if entry then path, why = map.image(place.zone, place.map, folder) end
    if not path then
        ui.rect(at_x, at_y, size, size, 'panel')
        ui.text(at_x + 10, at_y + 11, why or 'No map of this zone.', 'mute')
        return
    end
    zoom.on(map_zoom, place.zone .. ' ' .. place.map)
    ui.image(at_x, at_y, size, size, zoom.image(map_zoom, path))
    if not shown.big then
        ui.wheel(at_x, at_y, size, size, function(by, mouse_x, mouse_y)
            local across, down = (mouse_x - x - at_x) / size, (mouse_y - y - at_y) / size
            if zoom.turn(map_zoom, by < 0, across, down) then zoomed = true end
        end)
    end
    for _, box in ipairs(place.boxes) do
        local box_x, box_y, wide, high = zoom.square(map_zoom, box[1], box[2], 32, size)
        if box_x then ui.rect(at_x + box_x, at_y + box_y, wide, high, {255, 40, 40}, 90) end
    end
    -- A dark rim, so a dot shows on any map.
    for _, dot in ipairs(place.dots) do
        local dot_x, dot_y, seen = zoom.point(map_zoom, dot[1], dot[2], size)
        if seen then
            dot_x, dot_y = at_x + dot_x, at_y + dot_y
            ui.rect(dot_x - DOT / 2 - 1, dot_y - DOT / 2 - 1, DOT + 2, DOT + 2, {20, 24, 29})
            ui.rect(dot_x - DOT / 2, dot_y - DOT / 2, DOT, DOT, 'claim')
        end
    end
    live.entry, live.x, live.y = entry, at_x, at_y
    live.me = ui.image(at_x, at_y, 20, 20, arrow(nil), 255, {x = at_x - 10, y = at_y - 10, width = size + 20, height = size + 20})
    ui.show(live.me, false)
    skin.mask(at_x, at_y, size, size)
end

-- The monster's picture in the map's corner; a click makes it as large as the map, and small again.
local function draw_picture(at_x, at_y, place)
    local number = shown.monster and model.of(shown.name, place.zone)
    if not number then return end
    local path = model.image(number, folder)
    if path == false then return end
    local box = shown.big and size or math.floor(size * 0.4)
    local left = at_x + size - box
    if not path then
        ui.text(at_x + size - 70, at_y + 6, 'Drawing...', {255, 255, 255}, 9, false, true)
        return
    end
    ui.rect(left, at_y, box, box, {20, 24, 29}, 220)
    ui.image(left, at_y, box, box, path)
    ui.hit(left, at_y, box, box, function()
        shown.big = not shown.big
        side.draw()
    end)
end

function side.draw()
    if not shown then return end
    local screen_width, screen_height = screen()
    size = math.floor(math.max(SMALLEST, math.min(size, screen_width - 2 * EDGE, screen_height - TITLE - EDGE - BELOW)))
    local wide, tall = width(), height()
    x = math.max(0, math.min(x, screen_width - wide))
    y = math.max(0, math.min(y, screen_height - tall))
    local was = ui.use(surface)
    ui.begin()
    ui.x, ui.y = x, y
    live = {}
    local sizing = drag and drag.what == 'size'
    local back = ui.rect(0, 0, wide, tall, 'bg', sizing and 220 or 0)
    if not sizing then
        if skin.name == 'crystal' then skin.box(0, 0, wide, tall) else skin.window(wide, tall, false, false) end
    end
    ui.text(10, 7, ui.fit(shown.name, wide - 44, 10, true), skin.name == 'crystal' and 'go' or 'ink', 10, true)
    ui.text(wide - 15, 7, 'X', 'mute')
    if not sizing then
        local place = shown.places[shown.index]
        draw_map(EDGE, TITLE, place)
        draw_picture(EDGE, TITLE, place)
        local at = TITLE + size + 6
        local lines = ui.wrap(place.text, size, 9)
        for index = 1, math.min(#lines, 3) do
            ui.text(EDGE, at, lines[index], 'mute', 9)
            at = at + 17
        end
        at = TITLE + size + 60
        if place.go then
            ui.button(EDGE, at, ui.fit('Route to ' .. place.to, size - 18, 10), function() app.route_to(place.go) end, true)
        end
        at = at + 28
        local from = EDGE
        local function turn(by)
            return function()
                shown.index = (shown.index - 1 + by) % #shown.places + 1
                side.draw()
            end
        end
        if #shown.places > 1 then
            from = from + ui.button(from, at, '<', turn(-1)) + 6
            local number = ('%d / %d'):format(shown.index, #shown.places)
            ui.text(from, at + 3, number, 'ink')
            from = from + math.floor(ui.width(number)) + 8
            from = from + ui.button(from, at, '>', turn(1)) + 12
        end
        if shown.url then ui.button(from, at, 'Open BG Wiki', function() app.open_url(shown.url) end) end
    end
    local grip = ui.image(wide - GRIP - 2, tall - GRIP - 2, GRIP, GRIP, icons .. 'grip.png')
    if sizing then live.back, live.grip = back, grip end
    ui.finish()
    ui.use(was)
    side.place_me()
end

-- Each frame: the wheel turned over the map.
function side.work()
    if not zoomed then return end
    zoomed = false
    side.draw()
end

-- Before the scale changes by 1 / ratio: the window stays at its corner.
function side.rescale(ratio)
    if x then x, y = x * ratio, y * ratio end
    local kept = app.memory and app.memory.side
    if kept then kept[1], kept[2] = kept[1] * ratio, kept[2] * ratio end
end

local function keep()
    if app.memory then
        app.memory.side = {x, y, size}
        app.keep()
    end
end

function side.close()
    if not shown then return end
    keep()
    local was = ui.use(surface)
    ui.clear()
    ui.use(was)
    shown, drag, live = nil, nil, {}
end

-- At logout: the next character has a place of their own for the window.
function side.forget()
    x, y, size = nil, nil, nil
    map_zoom = zoom.new()
end

-- places: the maps to look through, each {zone, map, dots, boxes, text, go, to}. beside: the guide's left and width.
-- monster: the name is a monster's.
function side.open(name, url, places, beside, monster)
    if not x then
        local kept = app.memory and app.memory.side
        if kept then x, y, size = kept[1], kept[2], kept[3]
        else
            -- On whichever side of the guide there is room.
            local screen_width = screen()
            size = 384
            x = beside[1] - width() - 8
            if x < 0 then x = math.min(beside[1] + beside[2] + 8, screen_width - width()) end
            y = beside[3]
        end
    end
    -- The one you are in comes first.
    local index = 1
    for number, place in ipairs(places) do
        if place.zone == app.zone and places[1].zone ~= app.zone and not places[1].boxes[1] then index = number break end
    end
    shown, drag = {name = name, url = url, places = places, index = index, monster = monster}, nil
    side.draw()
end

-- As the add-on's mouse event; true when the event was for this window.
function side.mouse(kind, at_x, at_y, delta, blocked)
    if kind == 2 and held then
        local was = drag and drag.what
        held, drag = false, nil
        if was == 'size' then side.draw() end
        if was then keep() end
        return true
    end
    if blocked or not shown then return false end
    if kind == 0 and drag then
        local screen_width, screen_height = screen()
        if drag.what == 'move' then
            x = math.max(0, math.min(at_x - drag.x, screen_width - width()))
            y = math.max(0, math.min(at_y - drag.y, screen_height - height()))
            local was = ui.use(surface)
            ui.move(x, y)
            ui.use(was)
        else        -- the map stays square: the corner follows whichever way it was pulled further
            local wanted = math.max(at_x - x + drag.x - 2 * EDGE, at_y - y + drag.y - TITLE - EDGE - BELOW)
            size = math.floor(math.max(SMALLEST, math.min(wanted, screen_width - x - 2 * EDGE, screen_height - y - TITLE - EDGE - BELOW)))
            local was = ui.use(surface)
            ui.size(live.back, width(), height())
            ui.place(live.grip, width() - GRIP - 2, height() - GRIP - 2)
            ui.use(was)
        end
        return true
    end
    local dx, dy = at_x - x, at_y - y
    if dx < 0 or dy < 0 or dx >= width() or dy >= height() then return false end
    if kind == 10 then
        local was = ui.use(surface)
        local turn = ui.find(at_x, at_y, 'wheel')
        ui.use(was)
        if turn then turn(delta > 0 and -3 or 3, at_x, at_y) end
        return true
    end
    if kind ~= 1 then return false end
    held = true
    if dy < TITLE then
        if dx >= width() - 24 then side.close() else drag = {what = 'move', x = dx, y = dy} end
    elseif dx >= width() - GRIP and dy >= height() - GRIP then
        drag = {what = 'size', x = width() - dx, y = height() - dy}
        side.draw()
    else
        local was = ui.use(surface)
        local call = ui.find(at_x, at_y, 'call')
        ui.use(was)
        if call then call() end
    end
    return true
end

return side
