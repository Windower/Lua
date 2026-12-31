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

-- What the add-on remembers per character, as a Lua table in its own data folder.
local store = {}

local function write(value)
    local kind = type(value)
    if kind == 'number' or kind == 'boolean' then return tostring(value) end
    if kind == 'string' then return ('%q'):format(value) end
    local parts = {}
    for key, item in pairs(value) do parts[#parts + 1] = ('[%s]=%s'):format(write(key), write(item)) end
    table.sort(parts)
    return '{' .. table.concat(parts, ',') .. '}'
end

local function read(path)
    local chunk = loadfile(path)
    local ok, value = pcall(chunk or error)
    return ok and type(value) == 'table' and value or nil
end

-- A crash between the two steps of a save leaves only the new file.
function store.load(path)
    return read(path) or read(path .. '.new') or {}
end

-- Written beside the old file first, so a crash never leaves half a file in its place.
function store.save(path, value)
    local new = path .. '.new'
    local file = io.open(new, 'w')
    if not file then return false end
    local written = file:write('return ' .. write(value) .. '\n')
    local closed = file:close()
    if not (written and closed) then return false end
    -- Windows does not rename onto a file that is there.
    os.remove(path)
    return os.rename(new, path) and true or false
end

return store
