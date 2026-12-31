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

-- The expansions' title banners, from the game's own menu files (quest-compass's questcompass/banners.py).
-- The pictures are compressed as DDS files hold them, so their blocks are only cut and copied, not decoded.
local banners = {}

-- Expansion: the file, the picture in it, and which strip of the picture (nil: all of it). The Voracious Resurgence has
-- none that was found. Abyssea has three; this is Vision of Abyssea.
local BANNERS = {original = {'ROM/333/10.DAT', 'gf_logoeffxi'},
                 zilart = {'ROM/118/112.DAT', 'menu    ex1us', 0},
                 cop = {'ROM/118/112.DAT', 'menu    ex1us', 1},
                 toau = {'ROM/118/112.DAT', 'menu    ex1us', 2},
                 wotg = {'ROM/118/112.DAT', 'menu    ex1us', 3},
                 acp = {'ROM/118/112.DAT', 'menu    ex1us', 4},
                 amk = {'ROM/118/112.DAT', 'menu    ex2us', 0},
                 asa = {'ROM/118/112.DAT', 'menu    ex2us', 1},
                 abyssea = {'ROM/118/112.DAT', 'menu    ex2us', 2},
                 soa = {'ROM/118/112.DAT', 'menu    ex5us', 0},
                 rov = {'ROM/333/10.DAT', 'gf_logoegf_logo'}}
local STRIP = 48            -- the height of one banner in a picture that holds several

local made = {}             -- expansion -> {path, width, height}, or false when there is none

local function le32(n)
    return string.char(n % 256, math.floor(n / 256) % 256, math.floor(n / 65536) % 256, math.floor(n / 16777216) % 256)
end

local function read32(data, at)
    local a, b, c, d = data:byte(at, at + 3)
    return a + b * 256 + c * 65536 + d * 16777216
end

-- The width, height and blocks of the picture of that name, nil when it isn't there.
local function picture(data, name)
    local label = name .. (' '):rep(16 - #name) .. le32(40)        -- the name, then a bitmap header
    local at = data:find(label, 1, true)
    if not at or #data < at + 68 then return nil end
    at = at + 16
    local width, height = read32(data, at + 4), read32(data, at + 8)
    at = at + 40
    if data:sub(at, at + 3) ~= '3TXD' or width < 4 or width > 2048 or height < 4 or height > 2048 or width % 4 ~= 0 then
        return nil
    end
    local size = read32(data, at + 4)
    local blocks = data:sub(at + 12, at + 11 + size)
    if #blocks < width * height then return nil end
    return width, height, blocks
end

-- One block of 4 by 4 pixels with its see-through doubled: the game counts half as solid. Also whether any of it shows.
local function solid(block)
    local out, shows = {}, false
    for index = 1, 8 do
        local byte = block:byte(index)
        local low, high = math.min(15, byte % 16 * 2), math.min(15, math.floor(byte / 16) * 2)
        shows = shows or low > 1 or high > 1
        out[index] = string.char(low + high * 16)
    end
    return table.concat(out) .. block:sub(9, 16), shows
end

-- The banner as a DDS file, cut to the blocks that show: the file, its width and height, or nil.
local function cut(width, height, blocks, strip)
    local across = width / 4
    local first, rows = 0, height / 4
    if strip then first, rows = strip * STRIP / 4, STRIP / 4 end
    if (first + rows) * across * 16 > #blocks then return nil end
    local grid, left, right, top, bottom = {}, nil, 0, nil, 0
    for row = 0, rows - 1 do
        for column = 0, across - 1 do
            local at = ((first + row) * across + column) * 16
            local block, shows = solid(blocks:sub(at + 1, at + 16))
            grid[row * across + column] = block
            if shows then
                left, right = math.min(left or column, column), math.max(right, column)
                top, bottom = math.min(top or row, row), math.max(bottom, row)
            end
        end
    end
    if not left then return nil end
    local out = {}
    for row = top, bottom do
        for column = left, right do out[#out + 1] = grid[row * across + column] end
    end
    local wide, tall = (right - left + 1) * 4, (bottom - top + 1) * 4
    local data = table.concat(out)
    local head = 'DDS ' .. le32(124) .. le32(0x81007) .. le32(tall) .. le32(wide) .. le32(#data) .. le32(0) .. le32(0) .. ('\0'):rep(44)
        .. le32(32) .. le32(4) .. 'DXT3' .. ('\0'):rep(20) .. le32(0x1000) .. ('\0'):rep(16)
    return head .. data, wide, tall
end

-- The banner of an expansion as {path, width, height}, written below folder when first asked. nil when there is none.
function banners.get(expansion, folder)
    if made[expansion] == nil then
        made[expansion] = false
        local found = BANNERS[expansion]
        local file = found and io.open(windower.ffxi_path .. found[1], 'rb')
        if file then
            local data = file:read('*a')
            file:close()
            local width, height, blocks = picture(data, found[2])
            local image, wide, tall
            if width then image, wide, tall = cut(width, height, blocks, found[3]) end
            local path = folder .. 'banner-' .. expansion .. '.dds'
            local out = image and io.open(path, 'wb')
            if out then
                out:write(image)
                out:close()
                made[expansion] = {path = path, width = wide, height = tall}
            end
        end
    end
    return made[expansion] or nil
end

return banners
