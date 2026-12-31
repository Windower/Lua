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

-- The quests and missions from db/, and how far the player is in them.
-- A port of quest-compass's questcompass/guide.py: keep the two the same.
--
-- progress: {quests = {log = hex flags}, key_items = {id = true}, items = {id = count}, events = {'zone:event' = true}}
-- as far as the game has sent it. memory: the player's choices and ticks.
local story = {}
local CHUNK = 50        -- as in tools/build_data.py

local loaded = {}
local function load(path)
    if loaded[path] == nil then
        local chunk = loadfile(windower.addon_path .. path)
        loaded[path] = chunk and chunk() or false
    end
    return loaded[path] or nil
end

function story.list()
    local list = load('db/quests.lua') or {}
    if not story.by_id then
        story.by_id = {}
        for index, quest in ipairs(list) do
            quest.index = index
            story.by_id[quest.id] = quest
        end
    end
    return list
end

local function chunked(folder, name, quest)
    local file = load(('%s/%s%d.lua'):format(folder, name, math.floor((quest.index - 1) / CHUNK) + 1))
    return file and file[(quest.index - 1) % CHUNK + 1]
end

function story.details(quest) return chunked('db', 'steps', quest) end
-- BG Wiki's words, nil when there are none: they are in a folder of their own, which may be left out.
function story.words(quest) return chunked('bg-wiki', 'words', quest) end
function story.has_words() return load('bg-wiki/uses.lua') ~= nil end       -- false in Windower's copy
function story.places() return load('db/places.lua') or {} end
function story.ports() return load('db/ports.lua') or {expansions = {}} end

-- A step's words as they are now: some change once a cutscene on the way has been seen.
function story.words_of(step, progress)
    local after = step.after
    if after and progress.events[after.event] then return {head = after.head, text = after.text} end
    return step
end

-- The quest logs ------------------------------------------------------------

-- Where the current mission of a series stands: log, first byte, and what the game adds to the number and multiplies it by.
local SERIES = {toau = {'128', 20, 0, 1}, wotg = {'128', 24, 0, 1}, [65535] = {'65535', 28, 108, 1},
                soa = {'65535', 24, 110, 2}, zilart = {'65535', 8, 0, 1}, cop = {'65535', 12, 0, 1},
                acp = {'65535', 20, 0, 1}, amk = {'65535', 20, 0, 1}, asa = {'65535', 20, 0, 1},
                sandoria = {'65535', 4, 0, 1}, bastok = {'65535', 4, 0, 1}, windurst = {'65535', 4, 0, 1}}
local NIBBLES = {acp = 0, amk = 4, asa = 8}     -- the three add-ons share a number, four bits each
local NATIONS = {sandoria = 0, bastok = 1, windurst = 2}        -- as the game numbers them
local NATION_NAMES = {[0] = 'sandoria', 'bastok', 'windurst'}
-- Wings of the Goddess has a line of quests per nation, and a mission that waits for one takes any nation's.
local CAMPAIGNS = {
    sandoria = {'steamed-rams', 'gifts-of-the-griffon', 'claws-of-the-griffon', 'boy-and-the-beast', 'wrath-of-the-griffon',
                'perils-of-the-griffon', 'in-a-haze-of-glory', 'the-price-of-valor', 'bonds-that-never-die',
                'songbirds-in-a-snowstorm', 'blood-of-heroes', 'chasing-shadows', 'face-of-the-future',
                'her-memories-carnelian-footfalls'},
    bastok = {'the-fighting-fourth', 'better-part-of-valor', 'fires-of-discontent', 'light-in-the-darkness', 'burden-of-suspicion',
              'storm-on-the-horizon', 'fire-in-the-hole', 'quelling-the-storm', 'honor-under-fire', 'beneath-the-mask',
              'what-price-loyalty', 'the-truth-lies-hid', 'bonds-of-mythril', 'her-memories-azure-footfalls'},
    windurst = {'snake-on-the-plains', 'the-tigress-stirs', 'the-tigress-strikes', 'knot-quite-there', 'a-manifest-problem',
                'when-one-man-is-not-enough', 'a-feast-for-gnats', 'the-long-march-north', 'the-forbidden-path',
                'sins-of-the-mothers', 'howl-from-the-heavens', 'manifest-destiny', 'at-journeys-end',
                'her-memories-verdure-footfalls'}}
local ORDER = {'bastok', 'sandoria', 'windurst'}    -- the first of equals wins
local CAMPAIGN_QUEST = {}
for name, line in pairs(CAMPAIGNS) do
    for place, id in ipairs(line) do CAMPAIGN_QUEST[id] = {name, place} end
end

-- True or false, or nil while the game has not sent this log.
local function has_bit(logs, log, bit)
    local flags = logs[tostring(log)]
    if not flags then return nil end
    local at = math.floor(bit / 8) * 2
    local byte = tonumber(flags:sub(at + 1, at + 2), 16)
    if not byte then return nil end
    return math.floor(byte / 2 ^ (bit % 8)) % 2 == 1
end

local function number_at(flags, at)     -- four bytes, the lowest first
    local value = 0
    for index = 3, 0, -1 do value = value * 256 + (tonumber(flags:sub((at + index) * 2 + 1, (at + index) * 2 + 2), 16) or 0) end
    return value
end

function story.has_bit(logs, log, bit) return has_bit(logs, log, bit) end

-- The nation the game says you belong to (NATIONS), nil while unknown.
local function nation(logs)
    local flags = logs['65535']
    return flags and number_at(flags, 0)
end

-- Number of the current mission of a series, nil while unknown. -1: a nation's series with none under way.
local function current_mission(logs, series)
    local where = SERIES[series]
    local flags = where and logs[where[1]]
    if not flags then return nil end
    local value = number_at(flags, where[2])
    if NIBBLES[series] then value = math.floor(value / 2 ^ NIBBLES[series]) % 16 end
    if NATIONS[series] and (value == 65535 or NATIONS[series] ~= nation(logs)) then return -1 end
    return math.floor((value - where[3]) / where[4])
end

-- True or false, or nil while the game has not sent this log.
function story.active(quest, progress)
    if quest.mission then
        local number = current_mission(progress.quests, quest.series)
        if not number then return nil end
        return quest.mission <= number and number < quest.next
    end
    return has_bit(progress.quests, quest.log, quest.bit)
end

-- Completed, as the game says.
function story.completed(quest, progress)
    local logs, campaign = progress.quests, CAMPAIGN_QUEST[quest.id]
    if campaign and campaign[2] == 1 then       -- joining one nation counts for all three
        for _, line in pairs(CAMPAIGNS) do
            local first = story.by_id[line[1]]
            if first and first.done_bit and has_bit(logs, first.done_log, first.done_bit) then return true end
        end
        return false
    end
    if quest.done_bit and has_bit(logs, quest.done_log, quest.done_bit) then return true end
    -- Rhapsodies has no list of finished missions, only the current one.
    local number = quest.mission and current_mission(logs, quest.series)
    return number ~= nil and number >= quest.next
end

-- Whose missions and whose Wings of the Goddess quests to follow -------------

-- The nation whose line the player is furthest in, Bastok when the game shows none.
function story.campaign(memory, progress)
    if memory.campaign then return memory.campaign end
    story.list()
    local best, most = 'bastok', -1
    for _, name in ipairs(ORDER) do
        local done = 0
        for _, id in ipairs(CAMPAIGNS[name]) do
            if story.by_id[id] and story.completed(story.by_id[id], progress) then done = done + 1 end
        end
        if done > most then best, most = name, done end
    end
    return best
end

function story.nation(memory, progress)
    return memory.home or NATION_NAMES[nation(progress.quests) or -1] or 'bastok'
end

local POSSESSIVE = {sandoria = "San d'Oria's", windurst = "Windurst's"}
-- A Wings of the Goddess mission's text names Bastok's quests: the chosen line's stand in their place.
function story.told(text, quest, memory, progress)
    if not (quest.mission and quest.series == 'wotg') then return text end
    local campaign = story.campaign(memory, progress)
    if campaign == 'bastok' then return text end
    story.list()
    for place, id in ipairs(CAMPAIGNS.bastok) do
        local theirs, ours = story.by_id[id], story.by_id[CAMPAIGNS[campaign][place]]
        if theirs and ours then text = text:gsub((theirs.name:gsub('%p', '%%%0')), (ours.name:gsub('%%', '%%%%'))) end
    end
    return (text:gsub("Bastok's", POSSESSIVE[campaign]))
end

-- What the story needs of each quest, with the chosen line in the place of Bastok's.
local arranged = {}
local function arrange(campaign)
    if arranged[campaign] then return arranged[campaign] end
    local list = story.list()
    local base, chosen = CAMPAIGNS.bastok, CAMPAIGNS[campaign]
    local swap, place_of, requires, also, gates = {}, {}, {}, {}, {}
    for place, id in ipairs(base) do swap[id], place_of[id] = chosen[place], place end
    for _, quest in ipairs(list) do
        local needs = quest.requires or {}
        if quest.mission then
            local swapped = {}
            for index, need in ipairs(needs) do
                swapped[index] = swap[need] or need
                if place_of[need] then gates[#gates + 1] = {place_of[need], quest} end
            end
            needs = swapped
        end
        requires[quest.id] = needs
    end
    -- What a place in a nation's line waits for besides the quest before it.
    for place, id in ipairs(base) do
        also[place] = {}
        for _, need in ipairs(story.by_id[id] and story.by_id[id].requires or {}) do
            if not place_of[need] then also[place][#also[place] + 1] = need end
        end
    end
    for _, line in pairs(CAMPAIGNS) do
        for place, id in ipairs(line) do
            if story.by_id[id] then
                local needs = {line[place - 1]}
                for _, need in ipairs(also[place]) do needs[#needs + 1] = need end
                requires[id] = needs
            end
        end
    end
    local needed_by, endings, last = {}, {}, {}
    for _, quest in ipairs(list) do
        for _, need in ipairs(requires[quest.id]) do
            needed_by[need] = needed_by[need] or {}
            table.insert(needed_by[need], quest)
        end
        if quest.mission and NATIONS[quest.series] then last[quest.series] = quest end
    end
    for _, quest in pairs(last) do endings[#endings + 1] = quest end
    arranged[campaign] = {requires = requires, needed_by = needed_by, gates = gates, endings = endings}
    return arranged[campaign]
end

-- The original story is over: a nation's last mission is completed, also of a nation the player has left.
-- Not for a player who chose to follow another nation's missions: those are still to do.
local function settled(memory, progress, plan)
    local game = nation(progress.quests)
    if (memory.home and NATIONS[memory.home] or game) ~= game then return false end
    for _, quest in ipairs(plan.endings) do
        if story.completed(quest, progress) then return true end
    end
    return false
end

-- Completed, or not needed any more: another nation's quest did the job, a later one is under way, or the nations'
-- story is finished and this is a mission it was finished without.
local function passed(quest, context)
    local known = context.known
    if known[quest.id] ~= nil then return known[quest.id] end
    local progress, plan = context.progress, context.plan
    local answer = story.completed(quest, progress)
    local campaign = CAMPAIGN_QUEST[quest.id]
    if campaign then
        local name, place = campaign[1], campaign[2]
        local later = CAMPAIGNS[name][place + 1]
        -- After a change of nation the earlier quests of the new line are still to do, as long as a mission to come
        -- waits for a later one: the game gives them one after the other.
        for _, other in ipairs(plan.needed_by[quest.id] or {}) do
            answer = answer or other.id == later and (story.active(other, progress) or passed(other, context))
        end
        if not answer then
            local only = true
            for other, line in pairs(CAMPAIGNS) do
                for index = 2, #line do
                    if other ~= name and story.by_id[line[index]] and story.completed(story.by_id[line[index]], progress) then only = false end
                end
            end
            -- A player who only ever had this nation: a mission that is past proves it.
            for _, other in ipairs(only and plan.needed_by[quest.id] or {}) do
                answer = answer or other.mission ~= nil and passed(other, context)
            end
        end
        -- Only the chosen line can be passed over because no mission waits for it any more.
        if not answer and name == context.campaign then
            local ahead, all = false, true
            for _, gate in ipairs(plan.gates) do
                if gate[1] >= place then
                    ahead = true
                    local stood = false
                    for _, line in pairs(CAMPAIGNS) do
                        local other = story.by_id[line[gate[1]]]
                        stood = stood or other ~= nil and story.completed(other, progress)
                    end
                    if not stood and not passed(gate[2], context) then all = false break end
                end
            end
            answer = ahead and all
        end
    else
        answer = answer or quest.mission ~= nil and NATIONS[quest.series] ~= nil and context.settled
        -- A mission becomes the current one before the quests it waits for are done, so only a quest proves those.
        for _, other in ipairs(plan.needed_by[quest.id] or {}) do
            if answer then break end
            answer = not other.mission and story.active(other, progress) or passed(other, context)
        end
    end
    known[quest.id] = answer and true or false
    return known[quest.id]
end

local function context_of(memory, progress)
    local campaign = story.campaign(memory, progress)
    local plan = arrange(campaign)
    return {progress = progress, campaign = campaign, plan = plan, known = {}, settled = settled(memory, progress, plan)}
end

-- The next quest still to do after this one, in story order.
function story.after(quest, memory, progress)
    local context, list = context_of(memory, progress), story.list()
    for index = quest.index + 1, #list do
        if not passed(list[index], context) then return list[index] end
    end
end

-- Names of the quests that have to be done before this one.
function story.needs(quest, memory, progress)
    local context, names = context_of(memory, progress), {}
    for _, id in ipairs(context.plan.requires[quest.id] or {}) do
        if story.by_id[id] and not passed(story.by_id[id], context) then names[#names + 1] = story.by_id[id].name end
    end
    return names
end

-- Whether a quest is one of the player's: not another nation's mission or line.
function story.mine(quest, memory, progress)
    if quest.nation and quest.nation ~= story.nation(memory, progress) then return false end
    return not quest.campaign or quest.campaign == story.campaign(memory, progress)
end

-- The order of the whole story starts with Wings of the Goddess, for a player who is in it. A player who has not finished
-- its first mission, such as a new character, gets the expansions in the order they came out.
local released
local function whole_story(progress)
    local list = story.list()
    local first = story.by_id['cavernous-maws']
    if not first or story.completed(first, progress) then return list end
    if not released then
        local rank = {}
        for place, expansion in ipairs(story.ports().expansions) do rank[expansion.id] = place end
        released = {}
        for index, quest in ipairs(list) do released[index] = quest end
        table.sort(released, function(a, b)
            local one, other = rank[a.exp] or math.huge, rank[b.exp] or math.huge
            if one ~= other then return one < other end
            return a.index < b.index
        end)
    end
    return released
end

-- The first quest or mission still to do, in the chosen expansion or in the whole story; the last one when all are done.
-- The whole story passes over those whose end the game never shows ("open"): they would hold up everything after them.
function story.next(memory, progress)
    local context = context_of(memory, progress)
    -- While the nation is unknown every nation's missions count.
    local mine = memory.home or NATION_NAMES[nation(progress.quests) or -1]
    local last
    for _, quest in ipairs(memory.expansion and story.list() or whole_story(progress)) do
        if (not memory.expansion or quest.exp == memory.expansion) and (not quest.nation or not mine or quest.nation == mine)
                and (not quest.campaign or quest.campaign == context.campaign) then
            local ticked = (memory.ticks[quest.id] or 0) >= quest.steps
            if not (not memory.expansion and quest.open) and not ticked and not passed(quest, context) then return quest end
            last = quest
        end
    end
    return last or story.list()[1]
end

-- How many of a quest's optional steps after it are ticked, always by hand.
function story.extras_ticked(quest, memory)
    return math.min(memory.extras and memory.extras[quest.id] or 0, quest.extras or 0)
end

function story.tick_extra(quest, memory, count)
    memory.extras = memory.extras or {}
    memory.extras[quest.id] = math.max(0, math.min(count, quest.extras))
    local left = memory.extras[quest.id] < quest.extras
    if not left and memory.after == quest.id then memory.after = nil
    elseif left then memory.after = quest.id end       -- a tick taken back
end

-- The quest to show: the player's choice, else the finished one with optional steps left, else the next one in the story.
function story.current(memory, progress)
    story.list()
    local held = memory.after and story.by_id[memory.after]
    if held and memory.expansion and memory.expansion ~= held.exp then held = nil end
    return memory.quest and story.by_id[memory.quest] or held or story.next(memory, progress)
end

-- The player's choice holds until that quest gets finished in the game. One chosen when already finished stays, to read.
-- Returns whether the memory changed.
function story.follow(memory, progress)
    if not next(progress.quests) then return false end      -- without the logs nothing can be told
    story.list()                                            -- fills by_id
    local running = memory.running and story.by_id[memory.running]
    local changed = false
    -- A quest finished while you were on it stays until its optional steps are ticked.
    if running and running.extras and memory.after ~= running.id and story.done(running, memory, progress)
            and story.extras_ticked(running, memory) < running.extras then
        memory.after, changed = running.id, true
        if memory.quest == running.id then memory.quest = nil end
    end
    if running and memory.quest == running.id and story.completed(running, progress) then
        local after
        if running.series == 65535 then     -- Rhapsodies: go on with its next mission
            for index = running.index + 1, #story.list() do
                local quest = story.list()[index]
                if quest.series == 65535 and not story.completed(quest, progress) then after = quest.id break end
            end
        end
        memory.quest, changed = after, true
    end
    local quest = story.current(memory, progress)
    local now = not story.completed(quest, progress) and quest.id or nil
    if memory.running ~= now then memory.running, changed = now, true end
    return changed
end

-- Whether an expansion's story is over, side quests aside: its missions, the quest marked "finale" where a story is told
-- in quests, and every quest they wait for. Missions whose end the game never shows are left out: they could never count.
function story.finished(expansion, memory, progress)
    local context = context_of(memory, progress)
    if expansion == 'original' and context.settled then return true end      -- not every mission is needed for it
    local here, todo = {}, {}
    for _, quest in ipairs(story.list()) do
        if quest.exp == expansion and story.mine(quest, memory, progress) then
            here[quest.id] = quest
            if quest.mission or quest.finale then todo[#todo + 1] = quest end
        end
    end
    local seen, required = {}, 0
    while #todo > 0 do
        local quest = table.remove(todo)
        if not seen[quest.id] then
            seen[quest.id] = true
            for _, id in ipairs(context.plan.requires[quest.id] or {}) do todo[#todo + 1] = here[id] end
            if not quest.open then
                required = required + 1
                local met, campaign = story.done(quest, memory, progress), CAMPAIGN_QUEST[quest.id]
                if campaign then        -- another nation's quest at this place in its line did the job
                    for _, line in pairs(CAMPAIGNS) do
                        local other = story.by_id[line[campaign[2]]]
                        met = met or other ~= nil and story.completed(other, progress)
                    end
                end
                if not met then return false end
            end
        end
    end
    return required > 0
end

-- Steps --------------------------------------------------------------------

local function met(quest, test, progress)
    for key, value in pairs(test) do
        local holds
        if key == 'active' then holds = story.active(quest, progress) == true
        elseif key == 'completed' then holds = story.completed(quest, progress)
        elseif key == 'key_item' then holds = progress.key_items[value] == true
        elseif key == 'not_key_item' then holds = not progress.key_items[value]
        elseif key == 'item' then holds = (progress.items[value] or 0) >= (test.count or 1)
        elseif key == 'count' then holds = test.item ~= nil
        elseif key == 'not_item' then holds = next(progress.items) ~= nil and not progress.items[value]
        elseif key == 'event' then holds = progress.events[value] == true
        end
        if not holds then return false end
    end
    return true
end

local function ticked_by_game(quest, step, progress)
    for _, test in ipairs(step.done or {}) do
        if met(quest, test, progress) then return true end
    end
    return false
end

-- The step at an index (from 0); past the last one, the next optional step of a finished quest.
function story.step_at(quest, memory, progress, index)
    local details = story.details(quest)
    if details.steps[index + 1] then return details.steps[index + 1] end
    if details.extras and story.done(quest, memory, progress) then
        return details.extras[story.extras_ticked(quest, memory) + 1]
    end
end

-- Index (from 0) of the current step, the number of steps when the quest is complete; and which steps are done (from 1).
function story.step(quest, memory, progress)
    local steps, done = story.details(quest).steps, {}
    if story.completed(quest, progress) then
        for index = 1, #steps do done[index] = true end
        return #steps, done
    end
    local undone = memory.undone and memory.undone[quest.id] or {}
    local proof = memory.ticks[quest.id] or 0       -- ticked by hand up to here
    for index, step in ipairs(steps) do
        if not undone[index - 1] and ticked_by_game(quest, step, progress) then
            done[index] = true
            -- A finished step proves the ones before it, except having an item, which can be ready early,
            -- and a step that can be done in any order.
            local early = step.any_order
            for _, test in ipairs(step.done) do early = early or test.item ~= nil end
            if not early then proof = math.max(proof, index) end
        end
    end
    for index = 1, math.min(proof, #steps) do done[index] = true end
    for index = 1, #steps do
        if not done[index] then return index - 1, done end
    end
    return #steps, done
end

local function set_marks(memory, quest, ticks, undone)
    memory.ticks[quest.id] = ticks
    memory.undone = memory.undone or {}
    memory.undone[quest.id] = next(undone) and undone or nil
end

-- Go on from another step (from 0), back or ahead.
function story.rewind(quest, memory, progress, target)
    local steps = story.details(quest).steps
    if target < 0 or target >= #steps or story.completed(quest, progress) then return end
    local back = target <= story.step(quest, memory, progress)
    local undone = {}
    for index in pairs(memory.undone and memory.undone[quest.id] or {}) do
        if index >= target then undone[index] = true end
    end
    -- What the game ticked from here on has to be taken back too, or it would prove the earlier steps again.
    for index = target, back and #steps - 1 or -1 do
        if ticked_by_game(quest, steps[index + 1], progress) then undone[index] = true end
    end
    set_marks(memory, quest, target, undone)
end

-- Completed in the game, or every step ticked.
function story.done(quest, memory, progress)
    return (memory.ticks[quest.id] or 0) >= quest.steps or story.completed(quest, progress)
end

return story
