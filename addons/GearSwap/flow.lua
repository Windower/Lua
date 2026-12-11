--Copyright (c) 2013~2016, Byrthnoth
--All rights reserved.

--Redistribution and use in source and binary forms, with or without
--modification, are permitted provided that the following conditions are met:

--    * Redistributions of source code must retain the above copyright
--      notice, this list of conditions and the following disclaimer.
--    * Redistributions in binary form must reproduce the above copyright
--      notice, this list of conditions and the following disclaimer in the
--      documentation and/or other materials provided with the distribution.
--    * Neither the name of <addon name> nor the
--      names of its contributors may be used to endorse or promote products
--      derived from this software without specific prior written permission.

--THIS SOFTWARE IS PROVIDED BY THE COPYRIGHT HOLDERS AND CONTRIBUTORS "AS IS" AND
--ANY EXPRESS OR IMPLIED WARRANTIES, INCLUDING, BUT NOT LIMITED TO, THE IMPLIED
--WARRANTIES OF MERCHANTABILITY AND FITNESS FOR A PARTICULAR PURPOSE ARE
--DISCLAIMED. IN NO EVENT SHALL <your name> BE LIABLE FOR ANY
--DIRECT, INDIRECT, INCIDENTAL, SPECIAL, EXEMPLARY, OR CONSEQUENTIAL DAMAGES
--(INCLUDING, BUT NOT LIMITED TO, PROCUREMENT OF SUBSTITUTE GOODS OR SERVICES;
--LOSS OF USE, DATA, OR PROFITS; OR BUSINESS INTERRUPTION) HOWEVER CAUSED AND
--ON ANY THEORY OF LIABILITY, WHETHER IN CONTRACT, STRICT LIABILITY, OR TORT
--(INCLUDING NEGLIGENCE OR OTHERWISE) ARISING IN ANY WAY OUT OF THE USE OF THIS
--SOFTWARE, EVEN IF ADVISED OF THE POSSIBILITY OF SUCH DAMAGE.



-----------------------------------------------------------------------------------
--Name: equip_sets(swap_type, ts, val1, val2)
--Desc: General purpose equipment pipeline / user function caller. 
--Args:
---- swap_type - Determines equip_sets' behavior in terms of which user function it
--      attempts to call
---- ts - index of command_registry or nil for pretarget/commands
---- val1 - First argument to be passed to the user function
---- val2 - Second argument to be passed to the user function
-----------------------------------------------------------------------------------
--Return (varies by swap type):
---- pretarget : empty string to blank packet or full string
---- Everything else : nil
-----------------------------------------------------------------------------------
function equip_sets(swap_type, ts, ...)
    local results
    local var_inps = {...}
    local val1 = var_inps[1]
    local val2 = var_inps[2]
    table.reassign(_global, command_registry[ts] or {pretarget_cast_delay = 0, precast_cast_delay = 0, cancel_spell = false, new_target = false, target_arrow = {x = 0, y = 0, z = 0}})
    _global.current_event = tostring(swap_type)
    equip_sets_debug_info(swap_type, val1, val2)

    if _global.current_event == 'precast' and val1 and val1.english and val1.english:find('Geo-') then
        _global.target_arrow = initialize_arrow_offset(val1.target)
    end

    local cur_equip = table.reassign({}, update_equipment())

    table.reassign(equip_list, {})
    table.reassign(player.equipment, to_names_set(cur_equip))
    for i, v in pairs(slot_map) do
        if not player.equipment[i] then
            player.equipment[i] = player.equipment[toslotname(v)]
        end
    end

    if not val1 then
        val1 = {}
        msg.debugging('val1 error')
    end

    if type(swap_type) == 'function' then
        results = {pcall(swap_type, ...)}
        if not table.remove(results, 1) then
            error('\nUser Event Error: ' .. results[1])
        end
    elseif swap_type == 'equip_command' then
        equip(val1)
    else
        user_pcall(swap_type, ...)
    end

    if _global.cancel_spell and (_global.current_event == 'filtered_action' or _global.current_event == 'pretarget' or _global.current_event == 'precast') then
        msg.debugging('Action canceled (' .. storedcommand .. ' ' .. val1.target.raw .. ')')
        if command_registry[ts] then
            command_registry:delete_entry(ts)
        end
        return true
    end

    if _global.current_event == 'pretarget' or _global.current_event == 'filtered_action' then
        ts = command_registry:new_entry(val1)
    end

    if player.race == 'Precomposed NPC' then
        -- Short circuits the routine and gets out before equip processing
        -- if there's no swapping to be done because the user is a monster.
        if _global.current_event == 'midcast' and command_registry[ts] and command_registry[ts].proposed_packet and not _settings.demo_mode then
            windower.packets.inject_outgoing(command_registry[ts].proposed_packet:byte(1), command_registry[ts].proposed_packet)
        end
    else
        for v, i in pairs(default_slot_map) do
            if equip_list[i] and encumbrance_table[v] then
                not_sent_out_equip[i] = equip_list[i]
                equip_list[i] = nil
                msg.debugging(i .. ' slot was not equipped because you are encumbered.')
            end
        end

        table.update(equip_list_history, equip_list)

        -- Attempts to identify the player-specified item in inventory
        -- Starts with (i=slot name, v=item name) 
        -- Ends with (i=slot id and v={bag_id=bag_id, slot=inventory slot}).
        local equip_next, priorities = unpack_equip_list(equip_list, cur_equip)

        if (_settings.show_swaps and table.length(equip_next) > 0) or _settings.demo_mode then
            local tempset = to_names_set(equip_next)
            print_set(tempset, _global.current_event)
        end

        if (buffactive.charm or player.charmed) or (player.status_id == 2 or player.status_id == 3) then -- dead or engaged dead statuses
            local failure_reason
            if (buffactive.charm or player.charmed) then
                failure_reason = 'Charmed'
            elseif player.status_id == 2 or player.status_id == 3 then
                failure_reason = 'KOed'
            end
            msg.debugging('Cannot change gear right now: ' .. tostring(failure_reason))
            logit('\n\n' .. tostring(os.clock()) .. '(69) failure_reason: ' .. tostring(failure_reason))
        else
            local chunk_table = L{}
            for eq_slot_id, priority in priorities:it() do
                if equip_next[eq_slot_id] and not encumbrance_table[eq_slot_id] and not _settings.demo_mode then
                    local minichunk = equip_piece(eq_slot_id, equip_next[eq_slot_id].bag_id, equip_next[eq_slot_id].slot)
                    chunk_table:append(minichunk)
                end
            end

            if _global.current_event == 'midcast' and command_registry[ts] and command_registry[ts].proposed_packet and not _settings.demo_mode then
                windower.packets.inject_outgoing(command_registry[ts].proposed_packet:byte(1), command_registry[ts].proposed_packet)
            end

            if chunk_table.n >= 3 then
                local big_chunk = string.char(0x51, 0x24, 0, 0, chunk_table.n, 0, 0, 0)
                for i = 1, chunk_table.n do
                    big_chunk = big_chunk .. chunk_table[i]
                end
                while string.len(big_chunk) < 0x48 do
                    big_chunk = big_chunk .. string.char(0)
                end
                windower.packets.inject_outgoing(0x51, big_chunk)
            elseif chunk_table.n > 0 then
                for i = 1, chunk_table.n do
                    local chunk = string.char(0x50, 4, 0, 0) .. chunk_table[i]
                    windower.packets.inject_outgoing(0x50, chunk)
                end
            end
        end
    end

    windower.debug(_global.current_event .. ' exit')

    if type(swap_type) == 'function' then
        return unpack(results)
    end

    return equip_sets_exit(swap_type, ts, val1)
end


-----------------------------------------------------------------------------------
--Name: equip_sets_exit(swap_type, ts, val1)
--Desc: Cleans up the global table and leaves equip_sets properly.
--Args:
---- swap_type - Current swap type for equip_sets
---- ts - Current index of command_registry
---- val1 - First argument of equip_sets
-----------------------------------------------------------------------------------
--Returns:
---- none
-----------------------------------------------------------------------------------
function equip_sets_exit(swap_type, ts, val1)
    if command_registry[ts] then
        table.update(command_registry[ts], _global)
    end
    if _global.current_event == 'pretarget' then
        if command_registry[ts].new_target then
            val1.target = command_registry[ts].new_target -- Switch target, if it is requested.

            if val1.prefix == '/item' then
                if val1.target.type ~= 'NONE' and bit.band(val1.target.spawn_type, 2) == 2 and find_inventory_item(val1.id) then
                    val1.action_type = 'Trade'
                else
                    val1.action_type = 'Item'
                end
            end
        end

        if st_targs[val1.target.raw] then
            st_flag = true
            return storedcommand .. ' ' .. val1.target.raw
        end

        if filter_precast(val1) then
            if command_registry[ts].pretarget_cast_delay == 0 then
                equip_sets('precast', ts, val1)
            else
                equip_sets:schedule(command_registry[ts].pretarget_cast_delay, 'precast', ts, val1)
            end
            return true
        end

        msg.debugging('No valid target at end of pretarget (' .. storedcommand .. ' ' .. val1.target.raw .. ')')
        command_registry:delete_entry(ts)
        return storedcommand .. ' ' .. val1.target.raw
    elseif _global.current_event == 'precast' then
        if val1.action_type == 'Trade' then
            command_registry[ts].proposed_packet = assemble_menu_item_packet(val1.target.id, val1.target.index, val1.id)
        elseif val1.action_type == 'Item' then
            command_registry[ts].proposed_packet = assemble_use_item_packet(val1.target.id, val1.target.index, val1.id)
        else
            command_registry[ts].proposed_packet = assemble_action_packet(val1.target.id, val1.target.index, outgoing_action_category_table[unify_prefix[val1.prefix]], val1.id, command_registry[ts].target_arrow)
        end

        if not command_registry[ts].proposed_packet then
            msg.debugging('Packet assembly failed for mysterious and perplexing reasons')
            command_registry:delete_entry(ts)
            return
        end

        if command_registry[ts].precast_cast_delay == 0 then
            send_action(ts)
        else
            send_action:schedule(command_registry[ts].precast_cast_delay, ts)
        end
    elseif _global.current_event == 'midcast' and _settings.demo_mode then
        command_registry[ts].midaction = false
        equip_sets('aftercast', ts, val1)
    elseif _global.current_event == 'aftercast' or _global.current_event == 'pet_aftercast' then
        if ts then
            command_registry:delete_entry(ts)
        end
    end
end


-----------------------------------------------------------------------------------
--Name: user_pcall(str, ...)
--Desc: Calls a user function, if it exists. If not, throws an error.
--Args:
---- str - Function's key in user_env.
-----------------------------------------------------------------------------------
--Returns:
---- none
-----------------------------------------------------------------------------------
function user_pcall(str, ...)
    if user_env then
        if type(user_env[str]) == 'function' then
            local bool, err = pcall(user_env[str], ...)
            if not bool then
                error('\nGearSwap has detected an error in the user function ' .. str .. ':\n' .. err)
            end
        elseif user_env[str] then
            msg.addon_msg(123, windower.to_shift_jis(tostring(str)) .. '() exists but is not a function')
        end
    end
end


-----------------------------------------------------------------------------------
--Name: user_pcall2(str, ...)
--Desc: Calls a user function, if it exists. If not, prints an error and continues.
--Args:
---- str - Function's key in user_env.
-----------------------------------------------------------------------------------
--Returns:
---- none
-----------------------------------------------------------------------------------
function user_pcall2(str, ...)
    if user_env then
        if type(user_env[str]) == 'function' then
            local bool, err = pcall(user_env[str], ...)
            if not bool then
                print('\nGearSwap has detected an error in the user function ' .. str .. ':\n' .. err)
            end
        elseif user_env[str] then
            msg.addon_msg(123, windower.to_shift_jis(tostring(str)) .. '() exists but is not a function')
        end
    end
end


-----------------------------------------------------------------------------------
--Name: send_action(ts)
--Desc: Sends the cued action packet, if it exists.
--Args:
---- ts - index for a command_registry entry that includes an action packet (hopefully)
-----------------------------------------------------------------------------------
--Returns:
---- none
-----------------------------------------------------------------------------------
function send_action(ts)
    command_registry[ts].midaction = true
    equip_sets('midcast', ts, command_registry[ts].spell)
end


-----------------------------------------------------------------------------------
--Name: equip_sets_debug_info(swap_type, val1, val2)
--Desc: Consolidates a bunch of debug prints to reduce noise in the main code path.
--Args:
---- swap_type - Determines equip_sets' behavior in terms of which user function it
--      attempts to call
---- val1 - First argument to be passed to the user function
---- val2 - Second argument to be passed to the user function
-----------------------------------------------------------------------------------
--Returns:
---- none
-----------------------------------------------------------------------------------
function equip_sets_debug_info(swap_type, val1, val2)
    windower.debug(_global.current_event .. ' enter')
    msg.debugging(_global.current_event .. ' enter')

    logit('\n\n' .. tostring(os.clock()) .. '(15) equip_sets: ' .. tostring(swap_type))
    if val1 then
        if type(val1) == 'table' and val1.english then
            logit(' : ' .. val1.english)
        else
            logit(' : Unknown type val1- ' .. tostring(val1))
        end
    else
        logit(' : nil-or-false')
    end
    if val2 then
        if type(val2) == 'table' and val2.type then
            logit(' : ' .. val2.type)
        else
            logit(' : Unknown type val2- ' .. tostring(val2))
        end
    else
        logit(' : nil-or-false')
    end

    if type(swap_type) == 'string' then
        msg.debugging("Entering " .. swap_type)
    else
        msg.debugging("Entering User Event " .. tostring(swap_type))
    end
end
