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

-- A field you type in. Windower's keyboard event doesn't keep a key from the game, so while the field has the
-- keyboard, Windower is told to block all of it (keyboard_blockinput). The event still gets the keys then.
local field = {}

local LONGEST = 40
local QUIET = 60        -- seconds without a key before the keyboard is given back by itself
local SETTLE = 1        -- seconds to wait for held keys to come up before the block changes

-- DirectInput key codes of what names are written with, where a US keyboard has them.
local CHARS = {[0x39] = ' ', [0x0C] = '-', [0x28] = "'", [0x34] = '.', [0x27] = ':'}
for start, keys in pairs({[0x02] = '1234567890', [0x10] = 'qwertyuiop', [0x1E] = 'asdfghjkl', [0x2C] = 'zxcvbnm'}) do
    for index = 1, #keys do CHARS[start + index - 1] = keys:sub(index, index) end
end

local CLOSES = {[0x01] = true, [0x1C] = true, [0x9C] = true}        -- Esc, Enter, the number pad's Enter
local BACKSPACE = 0x0E
local CTRL_ALT = {0x1D, 0x9D, 0x38, 0xB8}

local text, changed             -- changed(text): there while the field has the keyboard
local blocking, waiting = false, nil
local down, taken = {}, {}      -- keys held, and those of them whose release is not for the game
local last = 0

local function block(on)
    blocking, waiting = on, nil
    windower.send_command('keyboard_blockinput ' .. (on and '1' or '0'))
end

-- Blocks or gives back once no key is held, so the game never sees half a press. now: os.clock().
function field.sync(now)
    if changed and os.time() - last >= QUIET then field.blur() end
    local want = changed ~= nil
    if want == blocking then waiting = nil return end
    if next(down) then
        waiting = waiting or now
        if now - waiting < SETTLE then return end
    end
    block(want)
end

function field.focused() return changed ~= nil end

function field.focus(start, on_change)
    text, changed, last = start or '', on_change, os.time()
    on_change(text)
end

function field.blur()
    local call = changed
    changed = nil
    if call then call(text) end
end

-- At once: the game window lost focus, or the add-on goes.
function field.release()
    field.blur()
    down, taken = {}, {}
    if blocking then block(false) end
end

-- A key went down or up. True when it is the field's.
function field.key(dik, pressed)
    down[dik] = pressed or nil
    if not pressed then
        local mine = taken[dik]
        taken[dik] = nil
        return mine or false
    end
    if not changed then return taken[dik] or false end
    taken[dik], last = true, os.time()
    if CLOSES[dik] then field.blur()
    elseif dik == BACKSPACE then
        text = text:sub(1, -2)
        changed(text)
    elseif CHARS[dik] and #text < LONGEST then
        for _, key in ipairs(CTRL_ALT) do
            if down[key] then return true end
        end
        text = text .. CHARS[dik]
        changed(text)
    end
    return true
end

return field
