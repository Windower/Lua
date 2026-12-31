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

-- The three looks of the window. use(name) sets the colours and how boxes, buttons and steps are drawn.
local ui = require('lib/ui')

local skin = {}
local folder = windower.addon_path .. 'icons/skin/'

skin.list = {{'mythril', 'Mythril'}, {'crystal', 'Crystal'}, {'cartographer', 'Cartographer'}}

local styles = {
    mythril = {
        bg = {18, 22, 28}, panel = {26, 32, 41}, raise = {38, 47, 59}, line = {42, 50, 61}, ink = {233, 230, 221},
        mute = {139, 150, 163}, go = {255, 122, 92}, me = {109, 182, 255}, ok = {140, 207, 155}, claim = {255, 194, 77},
    },
    crystal = {
        bg = {13, 18, 51}, panel = {30, 38, 82}, raise = {70, 84, 160}, line = {106, 114, 168}, ink = {244, 244, 240},
        mute = {185, 190, 219}, go = {255, 233, 168}, me = {159, 208, 255}, ok = {127, 209, 142}, claim = {255, 200, 110},
    },
    cartographer = {
        bg = {11, 13, 16}, panel = {24, 27, 32}, raise = {38, 42, 48}, line = {48, 54, 62}, ink = {243, 241, 234},
        mute = {152, 160, 168}, go = {255, 194, 77}, me = {109, 182, 255}, ok = {140, 207, 155}, claim = {255, 160, 80},
    },
}

-- A box with rounded corners, from the corner images of that name.
-- how: radius, color, below (the colour of the lower edge), border, width of it, gradient, alpha, square_top.
function skin.round(x, y, width, height, name, how)
    local r, alpha = how.radius, how.alpha or 255
    local top = how.square_top and 0 or r
    local edge = how.border and (how.width or 1) or 0
    local color, below = how.color, how.below or how.color
    if how.gradient then
        ui.image(x + edge, y + top, width - 2 * edge, height - top - r, folder .. how.gradient .. '.png', alpha)
    else
        ui.rect(x + edge, y + top, width - 2 * edge, height - top - r, color, alpha)
    end
    if top > 0 then ui.rect(x + r, y, width - 2 * r, r, color, alpha) end
    ui.rect(x + r, y + height - r, width - 2 * r, r, below, alpha)
    if how.border then
        ui.rect(x, y + top, edge, height - top - r, how.border, alpha)
        ui.rect(x + width - edge, y + top, edge, height - top - r, how.border, alpha)
        ui.rect(x + r, y, width - 2 * r, edge, how.border, alpha)
        ui.rect(x + r, y + height - edge, width - 2 * r, edge, how.border, alpha)
    end
    if top > 0 then
        ui.image(x, y, r, r, folder .. name .. '-tl.png', alpha)
        ui.image(x + width - r, y, r, r, folder .. name .. '-tr.png', alpha)
    end
    ui.image(x, y + height - r, r, r, folder .. name .. '-bl.png', alpha)
    ui.image(x + width - r, y + height - r, r, r, folder .. name .. '-br.png', alpha)
end

-- A framed window of the game's kind.
function skin.box(x, y, width, height)
    skin.round(x, y, width, height, 'crystal-box', {radius = 6, color = {32, 42, 92}, below = {13, 18, 51},
               border = {174, 180, 200}, width = 2, gradient = 'crystal-fill', alpha = 238})
end

-- The window's background. The other look is made of boxes, drawn where they are needed.
function skin.window(width, height, minimized, under_map)
    if skin.name == 'crystal' then
        if minimized then skin.box(0, 0, width, height) end
    elseif skin.name == 'cartographer' then
        skin.round(0, 0, width, height, 'cartographer-window',
                   {radius = 12, color = ui.colors.bg, alpha = 235, square_top = under_map and not minimized})
    else
        skin.round(0, 0, width, height, 'mythril-window', {radius = 10, color = ui.colors.bg, border = ui.colors.line, alpha = 245})
    end
end

function skin.button(x, y, width, height, on)
    if skin.name == 'crystal' then
        if on then
            skin.round(x, y, width, height, 'crystal-on', {radius = 4, color = {85, 102, 184}, below = {51, 63, 134},
                       border = {143, 156, 224}, gradient = 'crystal-on-fill'})
        end
        return on and 'ink' or 'go'
    end
    skin.round(x, y, width, height, skin.name .. (on and '-primary' or '-button'), {radius = 6, color = ui.colors[on and 'go' or 'raise']})
    return on and 'bg' or 'ink'
end

-- The rounded corners over a picture.
function skin.mask(x, y, width, height)
    if skin.name ~= 'mythril' then return end
    ui.image(x, y, 8, 8, folder .. 'mythril-mask-tl.png')
    ui.image(x + width - 8, y, 8, 8, folder .. 'mythril-mask-tr.png')
    ui.image(x, y + height - 8, 8, 8, folder .. 'mythril-mask-bl.png')
    ui.image(x + width - 8, y + height - 8, 8, 8, folder .. 'mythril-mask-br.png')
end

function skin.shade(x, y, width, height) ui.image(x, y, width, height, folder .. 'cartographer-shade.png') end

-- Makes a row of the step list: state is 'done', 'now' or 'todo'.
function skin.step(row, state, number)
    row.tight, row.step = true, {state = state, number = number}
    row.color = state == 'now' and 'ink' or 'mute'
    row.bold = state == 'now'
    if skin.name == 'mythril' then
        row.indent, row.back = 26, row.back or 'panel'
    elseif skin.name == 'crystal' then
        row.indent = 16
        if state == 'done' then row.color = 'ok' end
    else
        row.text = number .. '. ' .. row.text
        row.rule = true
    end
end

-- The marker in front of a step, on its first line.
function skin.mark(step, x, y)
    if skin.name == 'mythril' then
        ui.image(x + 6, y + 1, 18, 18, folder .. 'mythril-' .. step.state .. '.png')
        if step.state ~= 'done' then
            local label = tostring(step.number)
            ui.text(x + 15 - ui.width(label, 8) / 2, y + 3, label, step.state == 'now' and 'bg' or 'mute', 8)
        end
    elseif skin.name == 'crystal' and step.state ~= 'todo' then
        ui.image(x + 4, y + 4, 12, 12, folder .. (step.state == 'done' and 'crystal-done' or 'crystal-arrow') .. '.png')
    end
end

-- The highlight under the step you are on.
function skin.under(step, x, y, width, height)
    if skin.name == 'crystal' and step.state == 'now' then ui.image(x, y, width, height, folder .. 'crystal-now.png', 220) end
end

function skin.use(name)
    skin.name = styles[name] and name or 'mythril'
    for key, value in pairs(styles[skin.name]) do ui.colors[key] = value end
    ui.skin, ui.stroke = skin, skin.name == 'crystal'
    return skin.name
end

skin.use()
return skin
