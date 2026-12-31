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

-- A small toolkit on Windower's primitives, texts and mouse: the add-on draws its whole window with it.
-- Everything is placed relative to the window, so the window can be moved without drawing it again.
-- Windower draws all text above all primitives, so nothing here pops up over text: it takes a page instead.
-- Sizes and places here are those at 100%: ui.scale is applied to what is sent to Windower.
local ui = {x = 0, y = 0, scale = 1}
ui.sizes = {0.8, 0.9, 1, 1.15, 1.3, 1.5}

-- A length or place in pixels of the screen.
local function px(value)
    if ui.scale == 1 then return value end
    return math.floor(value * ui.scale + 0.5)
end

local BUTTON, GAP = 22, 6    -- height of a button, space between the rows of a list
ui.button_height = BUTTON

-- Each window draws on a surface of its own; these are the current one's.
local items = {}        -- {kind = 'prim' or 'text', name, x, y, ...}, in the order they were asked for
local hits = {}         -- {x, y, width, height, call, wheel}
local spare = {}        -- key -> the objects of the last drawing that have not been taken again
local count, highest = 0, 0
local prefix = 'questcompanion_'
local current = {}

function ui.surface(name)
    return {x = 0, y = 0, items = {}, hits = {}, spare = {}, count = 0, highest = 0, prefix = name}
end

-- Draws on another surface from here on: returns the one before, to go back to.
function ui.use(surface)
    local was = current
    was.x, was.y, was.items, was.hits, was.spare, was.count, was.highest, was.prefix = ui.x, ui.y, items, hits, spare, count, highest, prefix
    current = surface
    ui.x, ui.y, items, hits = surface.x, surface.y, surface.items, surface.hits
    spare, count, highest, prefix = surface.spare, surface.count, surface.highest, surface.prefix
    return was
end

-- Drawing everything anew makes the window flash, and a new picture is white until it is loaded. So a drawing
-- takes over the objects of the last one, and only what differs is sent to Windower:
--     ui.begin()  ...draw...  ui.finish()
ui.colors = {
    bg = {20, 24, 29}, panel = {28, 34, 41}, raise = {38, 46, 55}, line = {53, 64, 75}, ink = {238, 233, 220},
    mute = {169, 176, 179}, go = {255, 122, 92}, me = {109, 182, 255}, ok = {140, 207, 155}, claim = {255, 194, 77},
}

-- Primitives lie in the order they were made. An old one can only be used again if it is not under one that
-- was asked for before it. What is moved after it is made has a reach: the part of the window it can be in.
local function above(old, x, y, width, height)
    if old.order > highest then return true end
    for _, item in ipairs(items) do
        if item.kind == 'prim' and item.order > old.order then
            local at = item.reach or item
            if at.x < x + width and x < at.x + at.width and at.y < y + height and y < at.y + at.height then return false end
        end
    end
    return true
end

-- The object for what is asked for, and whether it was made just now.
local function add(kind, key, x, y, width, height, reach)
    local list = spare[key]
    local item = list and list[list.next]
    local area = reach or {x = x, y = y, width = width, height = height}
    local fresh = not item or kind == 'prim' and not above(item, area.x, area.y, area.width, area.height)
    if fresh then
        count = count + 1
        item = {kind = kind, key = key, name = prefix .. count, order = count, shown = false}
        windower[kind].create(item.name)
    else
        list.next = list.next + 1
    end
    item.x, item.y, item.width, item.height, item.reach = x, y, width, height, reach
    if kind == 'prim' then highest = math.max(highest, item.order) end
    items[#items + 1] = item
    return item, fresh
end

local function delete(list, from)
    for index = from or 1, #list do windower[list[index].kind].delete(list[index].name) end
end

function ui.clear()
    delete(items)
    for _, list in pairs(spare) do delete(list, list.next) end
    items, hits, spare, count, highest = {}, {}, {}, 0, 0
end

-- Where the drawing is now. ui.begin(mark) keeps all that was drawn before that, and draws from there on.
function ui.mark() return {#items, #hits} end

function ui.begin(mark)
    local keep, kept_hits = mark and mark[1] or 0, mark and mark[2] or 0
    local old = items
    items, spare, highest = {}, {}, 0
    for index, item in ipairs(old) do
        if index <= keep then
            items[index] = item
            if item.kind == 'prim' then highest = math.max(highest, item.order) end
        else
            spare[item.key] = spare[item.key] or {next = 1}
            table.insert(spare[item.key], item)
        end
    end
    for index = #hits, kept_hits + 1, -1 do hits[index] = nil end
end

function ui.finish()
    for _, list in pairs(spare) do delete(list, list.next) end
    spare = {}
end

local function position(item)
    local x, y = px(ui.x) + px(item.x), px(ui.y) + px(item.y)
    if x == item.at_x and y == item.at_y then return end
    item.at_x, item.at_y = x, y
    local call = item.kind == 'prim' and windower.prim.set_position or windower.text.set_location
    call(item.name, x, y)
end

function ui.move(x, y)
    ui.x, ui.y = x, y
    for _, item in ipairs(items) do position(item) end
end

-- Sends a setting only when it differs from what the object has.
local function set(item, field, value, call, ...)
    if item[field] ~= value then
        item[field] = value
        call(item.name, ...)
    end
end

local function show(item, visible)
    set(item, 'shown', visible, windower[item.kind].set_visibility, visible)
end

-- From edge to edge, so what touches still touches when scaled, and a thin line stays.
local function span(from, length)
    local long = px(from + length) - px(from)
    return length > 0 and math.max(1, long) or long
end

local function sized(item, width, height)
    width, height = span(item.x, width), span(item.y, height)
    if item.sent_width ~= width or item.sent_height ~= height then
        item.sent_width, item.sent_height = width, height
        windower.prim.set_size(item.name, width, height)
    end
end

local function paint(item, color, alpha)
    set(item, 'color', ('%d %d %d %d'):format(alpha, color[1], color[2], color[3]), windower.prim.set_color,
        alpha, color[1], color[2], color[3])
end

-- pool: the reach of one of a pool that is shown and placed later. One that is used again is left as it is.
function ui.rect(x, y, width, height, color, alpha, pool)
    local item, fresh = add('prim', 'rect', x, y, width, height, pool)
    paint(item, ui.colors[color] or color, alpha or 255)
    sized(item, width, height)      -- also one of a pool: the scale may have changed
    if fresh or not pool then
        position(item)
        show(item, not pool)
    end
    return item
end

function ui.image(x, y, width, height, path, alpha, reach)
    local item, fresh = add('prim', 'image ' .. path, x, y, width, height, reach)
    paint(item, {255, 255, 255}, alpha or 255)
    if fresh then
        windower.prim.set_fit_to_texture(item.name, false)
        windower.prim.set_texture(item.name, path)
    end
    position(item)
    sized(item, width, height)
    show(item, true)
    return item
end

-- In a text, a name between OPEN and CLOSE is a link; JOIN stands for a space in it, so it is not wrapped apart.
local OPEN, CLOSE, JOIN = '\2', '\3', '\31'
local LINK = OPEN .. '([^' .. CLOSE .. ']*)' .. CLOSE .. '?'
-- Behind a quest you finished or are on, inside its link (markQuests in quest-compass's ui/app.js). Arial has no
-- U+2713 or U+25C6, so a root sign and the card diamond. DONE starts the check mark's own colour.
local DONE = '\4'
local CHECK = DONE .. '\226\136\154'
ui.done = CHECK -- the same mark for a text of its own
local MARKS = {done = JOIN .. CHECK, now = JOIN .. '\226\153\166'}

-- The text with the names at these places ({from, to}, in order) marked as links. state: 'done' or 'now', for a
-- mark behind the name.
function ui.linked(text, spans)
    local parts, at = {}, 1
    for _, span in ipairs(spans) do
        parts[#parts + 1] = text:sub(at, span[1] - 1)
        parts[#parts + 1] = OPEN .. text:sub(span[1], span[2]):gsub(' ', JOIN)
                            .. (MARKS[span.state] or '') .. CLOSE
        at = span[2] + 1
    end
    parts[#parts + 1] = text:sub(at)
    return table.concat(parts)
end

-- The calls of each line's links, out of all the text's calls in order.
function ui.share(lines, calls)
    local shared, at = {}, 0
    for index, line in ipairs(lines) do
        local own = {}
        for _ in line:gmatch(OPEN) do
            at = at + 1
            own[#own + 1] = calls and calls[at]
        end
        shared[index] = own
    end
    return shared
end

local function plain(text) return (text:gsub('[' .. OPEN .. CLOSE .. DONE .. ']', ''):gsub(JOIN, ' ')) end

-- backed: on a dark backing, so it reads on a light map. calls: what the links in the text do, in order.
function ui.text(x, y, text, color, size, bold, backed, calls)
    size, bold = size or 10, bold or false
    local stroke = ui.stroke and 1 or 0
    -- The font size is rounded down, so a text is never wider than the room it was wrapped for.
    local points = ui.scale == 1 and size or math.floor(size * ui.scale + 0.01)
    local item, fresh = add('text', ('text %s %s %s %s'):format(points, tostring(bold), stroke, tostring(backed or false)), x, y, 0, 0)
    color = ui.colors[color or 'ink'] or color
    local name = item.name
    if fresh then
        windower.text.set_font(name, 'Arial')
        windower.text.set_font_size(name, points)
        windower.text.set_bg_visibility(name, backed or false)
        if backed then windower.text.set_bg_color(name, 190, 20, 24, 29) end
        windower.text.set_bold(name, bold)
        windower.text.set_stroke_color(name, 220, 0, 0, 0)
        windower.text.set_stroke_width(name, stroke)
    end
    set(item, 'color', ('%d %d %d'):format(color[1], color[2], color[3]), windower.text.set_color, 255, color[1], color[2], color[3])
    local shown = text
    if text:find(OPEN, 1, true) or text:find(DONE, 1, true) then
        local c, ok = ui.colors.me, ui.colors.ok
        local check = ('\\cr\\cs(%d,%d,%d)'):format(ok[1], ok[2], ok[3])
        shown = text:gsub(LINK, function(name)
            return ('\\cs(%d,%d,%d)%s\\cr'):format(c[1], c[2], c[3], (name:gsub(DONE, check)))
        end)
        -- A mark outside a link.
        shown = plain((shown:gsub(CHECK, ('\\cs(%d,%d,%d)\226\136\154\\cr'):format(ok[1], ok[2], ok[3]))))
        local whole, number, from = ui.width(plain(text), size, bold), 0, 1
        while true do
            local at, to, name = text:find(LINK, from)
            if not at then break end
            number, from = number + 1, to + 1
            if calls and calls[number] then
                hits[#hits + 1] = {x = x, y = y - 2, width = ui.width(name, size, bold), height = math.floor(size * 1.8 + 2),
                                   before = ui.width(plain(text:sub(1, at - 1)), size, bold), whole = whole, item = item,
                                   link = calls[number]}
            end
        end
    end
    set(item, 'text', shown, windower.text.set_text, shown)
    position(item)
    show(item, true)
    return item
end

-- Changes what is drawn, without drawing the window again.
function ui.set_text(item, text) set(item, 'text', text, windower.text.set_text, text) end
function ui.set_image(item, path)
    if item.key == 'image ' .. path then return end
    item.key = 'image ' .. path
    windower.prim.set_texture(item.name, path)
end
function ui.size(item, width, height)
    item.width, item.height = width, height
    sized(item, width, height)
end
ui.show = show
function ui.place(item, x, y)
    item.x, item.y = x, y
    position(item)
end

-- How wide a text is, to wrap and cut it: Windower only knows after it has drawn it. These are Arial's advance
-- widths of the characters from space to ~, in 2048ths of an em. In the game text comes out a few percent wider
-- than they add up to (measured on a screenshot), so HINTED is added, with a little to spare.
local HINTED, OTHER = 1.04, 1139
local REGULAR = {
    569, 569, 727, 1139, 1139, 1821, 1366, 391, 682, 682, 797, 1196, 569, 682, 569, 569, 1139, 1139, 1139,
    1139, 1139, 1139, 1139, 1139, 1139, 1139, 569, 569, 1196, 1196, 1196, 1139, 2079, 1366, 1366, 1479, 1479, 1366,
    1251, 1593, 1479, 569, 1024, 1366, 1139, 1706, 1479, 1593, 1366, 1593, 1479, 1366, 1251, 1479, 1366, 1933, 1366,
    1366, 1251, 569, 569, 569, 961, 1139, 682, 1139, 1139, 1024, 1139, 1139, 569, 1139, 1139, 455, 455, 1024,
    455, 1706, 1139, 1139, 1139, 1139, 682, 1024, 569, 1139, 1024, 1479, 1024, 1024, 1024, 684, 532, 684, 1196,
}
local BOLD = {
    569, 682, 971, 1139, 1139, 1821, 1479, 487, 682, 682, 797, 1196, 569, 682, 569, 569, 1139, 1139, 1139,
    1139, 1139, 1139, 1139, 1139, 1139, 1139, 682, 682, 1196, 1196, 1196, 1251, 1997, 1479, 1479, 1479, 1479, 1366,
    1251, 1593, 1479, 569, 1139, 1479, 1251, 1706, 1479, 1593, 1366, 1593, 1479, 1366, 1251, 1479, 1366, 1933, 1366,
    1366, 1251, 682, 569, 682, 1196, 1139, 682, 1139, 1251, 1139, 1251, 1139, 682, 1251, 1251, 569, 569, 1139,
    569, 1821, 1251, 1251, 1251, 1251, 797, 1139, 682, 1251, 1139, 1593, 1139, 1139, 1024, 797, 573, 797, 1196,
}

function ui.width(text, size, bold)
    local widths, total = bold and BOLD or REGULAR, 0
    for char in text:gmatch('[%z\1-\127\194-\244][\128-\191]*') do
        if char == JOIN then char = ' ' end
        if char ~= OPEN and char ~= CLOSE and char ~= DONE then total = total + (widths[char:byte() - 31] or OTHER) end
    end
    return total / 2048 * (size or 10) * 4 / 3 * HINTED
end

-- The text in lines no wider than width. A line that starts with spaces keeps them on the lines after it.
function ui.wrap(text, width, size, bold)
    local lines = {}
    for paragraph in (text .. '\n'):gmatch('([^\n]*)\n') do
        local indent = paragraph:match('^ *')
        local line = nil
        for word in paragraph:gmatch('[^ ]+') do
            local longer = line and line .. ' ' .. word or indent .. word
            if line and ui.width(longer, size, bold) > width then
                lines[#lines + 1] = line
                line = indent .. word
            else
                line = longer
            end
        end
        lines[#lines + 1] = line or ''
    end
    return lines
end

-- The text, cut off with dots when it is wider than width.
function ui.fit(text, width, size, bold)
    if ui.width(text, size, bold) <= width then return text end
    local cut = ''
    for char in text:gmatch('[%z\1-\127\194-\244][\128-\191]*') do
        if ui.width(cut .. char .. '...', size, bold) > width then break end
        cut = cut .. char
    end
    return cut .. '...'
end

function ui.hit(x, y, width, height, call)
    hits[#hits + 1] = {x = x, y = y, width = width, height = height, call = call}
end

function ui.wheel(x, y, width, height, turn)
    hits[#hits + 1] = {x = x, y = y, width = width, height = height, wheel = turn}
end

local function button_width(label)
    return math.ceil(ui.width(label)) + 18
end
ui.button_width = button_width

function ui.button(x, y, label, call, on, width)
    width = width or button_width(label)
    local ink = ui.skin.button(x, y, width, BUTTON, on)
    ui.text(x + (width - ui.width(label)) / 2, y + 3, label, ink)
    ui.hit(x, y, width, BUTTON, call)
    return width
end

-- A checkbox in a row's buttons: {call, check = true, on = ticked, label = words after it}. It takes clicks a little
-- around its box, and on its label.
local CHECK_WIDTH, BOX = BUTTON, 14
local function check_width(button)
    return button.label and CHECK_WIDTH + ui.width(button.label, 10) + 4 or CHECK_WIDTH
end
local function checkbox(x, y, button)
    local width = check_width(button)
    ui.image(x + (CHECK_WIDTH - BOX) / 2, y + (BUTTON - BOX) / 2, BOX, BOX,
             windower.addon_path .. (button.on and 'icons/checked.png' or 'icons/check.png'))
    if button.label then ui.text(x + CHECK_WIDTH, y + 2, button.label, 'ink', 10) end
    ui.hit(x, y, width, BUTTON, button[1])
    return width
end

-- The topmost thing at a point of the screen that takes clicks or the wheel.
function ui.find(x, y, what)
    -- A link lies over the row it is in. Where it is comes from the estimated widths, set right by the width
    -- Windower drew the whole text with.
    -- what: 'call', 'wheel', or 'link' for links alone.
    if what == 'call' or what == 'link' then
        for index = #hits, 1, -1 do
            local hit = hits[index]
            if hit.link then
                local drawn = windower.text.get_extents(hit.item.name)
                local scale = drawn and drawn > 0 and hit.whole > 0 and drawn / ui.scale / hit.whole or 1
                local dx, dy = x - ui.x - hit.x - hit.before * scale, y - ui.y - hit.y
                if dx >= -2 and dy >= 0 and dx < hit.width * scale + 2 and dy < hit.height then return hit.link end
            end
        end
    end
    for index = #hits, 1, -1 do
        local hit = hits[index]
        local dx, dy = x - ui.x - hit.x, y - ui.y - hit.y
        if hit[what] and dx >= 0 and dy >= 0 and dx < hit.width and dy < hit.height then return hit[what] end
    end
end

-- The small signs of a row, in this order: {travel = true, fight = true, bag = 'bag' or 'bag-ready',
-- wait = 'game day', time = '2 min'}. An hourglass and a clock have their words beside them.
local SIGN = 14
local signs = windower.addon_path .. 'icons/'
local SIGNS = {{'travel', 'travel'}, {'fight', 'swords'}, {'bag'}, {'wait', 'hourglass', true}, {'time', 'clock', true}}

-- Draws them from x, y (not without y) and returns how wide they are.
local function draw_signs(x, y, signed)
    local from = x
    for _, sign in ipairs(signed and SIGNS or {}) do
        local value = signed[sign[1]]
        if value then
            if y then ui.image(x, y, SIGN, SIGN, signs .. (sign[2] or value) .. '.png') end
            if sign[3] then
                if y then ui.text(x + SIGN + 3, y - 1, value, 'mute', 9) end
                x = x + 3 + ui.width(value, 9)
            end
            x = x + SIGN + 6
        end
    end
    return x - from
end

-- A list that scrolls a row at a time, so nothing needs to be cut off at its edges.
-- rows: {text, color, size, right, right_color, indent, call, back, tight, wrap, buttons = {{label, call, on, width} or {call, check = true, on, label}}};
-- a long text wraps. wrap: it does so beside the buttons, instead of moving them to a line of their own.
-- ui.layout cuts them into lines once, so that scrolling only has to draw.
-- A tight row has no space below it. With scroll nil the list opens a little above the row that has focus.
function ui.layout(width, rows)
    local lines = {}
    for _, row in ipairs(rows) do
        if row.image then       -- a picture: {path, width, height}, shrunk to the room there is
            local shrink = math.min(1, (width - 16) / row.image.width, 30 / row.image.height)
            local gap = not row.tight and GAP or 0
            lines[#lines + 1] = {row = row, wide = math.floor(row.image.width * shrink), tall = math.floor(row.image.height * shrink),
                                 height = math.floor(row.image.height * shrink) + gap, gap = gap}
        else
        local size, indent = row.size or 10, row.indent or 0
        local taken = (row.right and ui.width(row.right, size) + 12 or 0) + draw_signs(0, nil, row.signs)
        local buttons = 0
        for _, button in ipairs(row.buttons or {}) do buttons = buttons + (button.check and check_width(button) or button[4] or button_width(button[1])) + 6 end
        local room = width - 14 - indent - taken
        -- Buttons sit beside a short text, else on a line of their own below it.
        local below = buttons > 0 and ui.width(row.text or '', size) > room - buttons
        if below and row.wrap and room - buttons >= 100 then below, room = false, room - buttons end
        local tall = math.floor(size * 1.8 + 2)
        local wrapped = (row.text or buttons == 0) and ui.wrap(row.text or '', room, size, row.bold) or {}
        local calls = ui.share(wrapped, row.links)
        for number, text in ipairs(wrapped) do
            local beside = number == 1 and buttons > 0 and not below
            lines[#lines + 1] = {row = row, text = text, calls = calls[number], first = number == 1, height = beside and math.max(tall, BUTTON + 4) or tall,
                                 buttons = beside and row.buttons, beside = buttons}
        end
        if below or #wrapped == 0 then lines[#lines + 1] = {row = row, height = BUTTON + 4, buttons = row.buttons, beside = buttons, left = true} end
        local ending = lines[#lines]
        ending.gap = not row.tight and row.text ~= '' and GAP or 0
        ending.height = ending.height + ending.gap
        end
    end

    return lines
end

function ui.list(x, y, width, height, lines, scroll, scrolled)
    -- The furthest it scrolls is where the last line is at the bottom.
    local last, used = #lines, 0
    while last > 0 and used + lines[last].height - (used == 0 and lines[last].gap or 0) <= height do used, last = used + lines[last].height - (used == 0 and lines[last].gap or 0), last - 1 end
    if not scroll then
        scroll = 0
        for index, line in ipairs(lines) do
            if line.row.focus then scroll = index - 3 break end
        end
    end
    scroll = math.max(0, math.min(scroll, last))

    local top = y
    for index = scroll + 1, #lines do
        local line = lines[index]
        local row, size = line.row, line.row.size or 10
        local tall = line.height - (line.gap or 0)
        if top + tall > y + height then break end
        local left = x + (row.indent or 0)
        if row.back then ui.rect(x, top, width - 8, tall, row.back) end
        if row.rule and line.first then ui.rect(x, top, width - 8, 1, 'line') end
        if row.step then ui.skin.under(row.step, x, top, width - 8, tall) end
        if row.step and line.first then ui.skin.mark(row.step, x, top) end
        if line.text and line.text ~= '' then ui.text(left + 4, top + 2, line.text, row.color, size, row.bold, false, line.calls) end
        if line.first and row.right then
            ui.text(x + width - 12 - ui.width(row.right, size) - (line.buttons and line.beside or 0), top + 2, row.right, row.right_color or 'mute', size)
        end
        if line.first and row.signs then
            draw_signs(x + width - 8 - draw_signs(0, nil, row.signs) - (line.buttons and line.beside or 0), top + 2, row.signs)
        end
        if row.image then ui.image(left + 4, top, line.wide, line.tall, row.image.path) end
        if row.call then ui.hit(x, top, width - 8, tall, row.call) end
        if line.buttons then
            local at = line.left and left + 4 or x + width - 8 - line.beside
            for _, button in ipairs(line.buttons) do
                if button.check then at = at + checkbox(at, top + 2, button) + 6
                else at = at + ui.button(at, top + 2, button[1], button[2], button[3], button[4]) + 6 end
            end
        end
        top = top + line.height
    end

    if last > 0 then
        local thumb = math.max(16, height * (#lines - last) / #lines)
        ui.rect(x + width - 5, y, 4, height, 'panel')
        ui.rect(x + width - 5, y + (height - thumb) * scroll / last, 4, thumb, 'line')
    end
    local to = scroll       -- notches may come faster than the list is drawn
    ui.wheel(x, y, width, height, function(by)
        to = math.max(0, math.min(to + by, last))
        scrolled(to)
    end)
    return scroll
end

return ui
