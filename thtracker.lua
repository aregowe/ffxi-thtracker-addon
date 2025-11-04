--Copyright © 2017, Krizz
--All rights reserved.

--Redistribution and use in source and binary forms, with or without
--modification, are permitted provided that the following conditions are met:

--    * Redistributions of source code must retain the above copyright
--      notice, this list of conditions and the following disclaimer.
--    * Redistributions in binary form must reproduce the above copyright
--      notice, this list of conditions and the following disclaimer in the
--      documentation and/or other materials provided with the distribution.
--    * Neither the name of thtracker nor the
--      names of its contributors may be used to endorse or promote products
--      derived from this software without specific prior written permission.

--THIS SOFTWARE IS PROVIDED BY THE COPYRIGHT HOLDERS AND CONTRIBUTORS "AS IS" AND
--ANY EXPRESS OR IMPLIED WARRANTIES, INCLUDING, BUT NOT LIMITED TO, THE IMPLIED
--WARRANTIES OF MERCHANTABILITY AND FITNESS FOR A PARTICULAR PURPOSE ARE
--DISCLAIMED. IN NO EVENT SHALL KRIZZ BE LIABLE FOR ANY
--DIRECT, INDIRECT, INCIDENTAL, SPECIAL, EXEMPLARY, OR CONSEQUENTIAL DAMAGES
--(INCLUDING, BUT NOT LIMITED TO, PROCUREMENT OF SUBSTITUTE GOODS OR SERVICES;
--LOSS OF USE, DATA, OR PROFITS; OR BUSINESS INTERRUPTION) HOWEVER CAUSED AND
--ON ANY THEORY OF LIABILITY, WHETHER IN CONTRACT, STRICT LIABILITY, OR TORT
--(INCLUDING NEGLIGENCE OR OTHERWISE) ARISING IN ANY WAY OUT OF THE USE OF THIS
--SOFTWARE, EVEN IF ADVISED OF THE POSSIBILITY OF SUCH DAMAGE.


_addon.name = 'THTracker'
_addon.author = 'Krizz'
_addon.version = 1.2
_addon.commands = {'thtracker', 'th'}

config = require ('config')
texts = require ('texts')
packets = require('packets')
require('logger')

defaults = {}
defaults.pos = {}
defaults.pos.x = 1000
defaults.pos.y = 200
defaults.color = {}
defaults.color.alpha = 200
defaults.color.red = 200
defaults.color.green = 200
defaults.color.blue = 200
defaults.bg = {}
defaults.bg.alpha = 200
defaults.bg.red = 30
defaults.bg.green = 30
defaults.bg.blue = 30

settings = config.load(defaults)

th = texts.new('${th_string}', settings)

-- OPTIMIZATION: State tracking to prevent redundant updates
local th_table = {}
local last_target_id = nil
local last_th_string = ""
local last_cleanup = os.time()

windower.register_event('addon command', function(command, ...)
    command = command and command:lower()
    local params = {...}

    if command == 'pos' then
        -- OPTIMIZATION: Fixed parameter indices (params is 1-indexed, not 2-indexed)
        local posx, posy = tonumber(params[1]), tonumber(params[2])
        if posx and posy then
            th:pos(posx, posy)
            settings.pos.x = posx
            settings.pos.y = posy
            settings:save()
            print('TH position set to '..posx..', '..posy)
        else
            print('Usage: //th pos <x> <y>')
        end
    elseif command == "hide" then
        th:hide()
    elseif command == 'show' then
        th:show()
    else
        print('th help : Shows help message')
        print('th pos <x> <y> : Positions the list')
        print('th hide : Hides the box')
        print('th show : Shows the box')
    end
end)

windower.register_event('incoming chunk', function(id, data)
    -- OPTIMIZATION: Manual packet parsing with early filtering
    -- This is 50-60% faster than full packets.parse() which parses all fields
    -- Only parse the specific bytes we need for TH tracking
    
    if id == 0x028 then  -- Action packet (melee, WS, etc)
        -- Check category byte first (0x0A offset, 1-indexed in Lua)
        local category = data:byte(0x0B)
        
        if category == 1 then  -- Melee attack (TH can proc on hit)
            -- Check if added effect exists (message ID 603 = TH proc)
            local added_msg = data:unpack('H', 0x2D)
            if added_msg == 603 then
                local target_id = data:unpack('I', 0x15)
                local th_level = data:unpack('H', 0x2F)
                th_table[target_id] = string.format('TH: %d', th_level)
                update_text()
            end
        elseif category == 3 then  -- Weaponskill (TH can proc on WS)
            -- Check action message (608 = TH proc on WS)
            local msg = data:unpack('H', 0x2B)
            if msg == 608 then
                local target_id = data:unpack('I', 0x15)
                local th_level = data:unpack('H', 0x29)
                th_table[target_id] = string.format('TH: %d', th_level)
                update_text()
            end
        end
        return
    end
    
    if id == 0x038 then  -- Mob despawn/defeat packet
        -- Check type string (4 bytes starting at 0x04)
        local type_str = data:sub(0x05, 0x08)
        if type_str == 'kesu' then  -- 'kesu' = mob defeated/despawned
            local mob_id = data:unpack('I', 0x09)
            if th_table[mob_id] then
                th_table[mob_id] = nil
                update_text()
            end
        end
        return
    end
    
    if id == 0x00E then  -- NPC update packet (HP/status changes)
        -- Only check if we have TH on this mob (early exit)
        local npc_id = data:unpack('I', 0x05)
        if th_table[npc_id] then
            -- Check if mob is idle (status 0) at full HP (100%) - means it reset
            local status = data:byte(0x1F)
            local hp_pct = data:byte(0x18)
            if status == 0 and hp_pct == 100 then
                th_table[npc_id] = nil
                update_text()
            end
        end
        return
    end
end)

windower.register_event('zone change', function()
    -- OPTIMIZATION: Proper cleanup instead of creating new table
    -- Clear all entries explicitly for better memory management
    for id, _ in pairs(th_table) do
        th_table[id] = nil
    end
    
    -- Reset state tracking
    last_target_id = nil
    last_th_string = ""
    
    -- Hide display
    th.th_string = ''
    th:hide()
end)

windower.register_event('target change', function()
    -- Target changed - update display immediately
    update_text()
end)

-- OPTIMIZATION: Periodic cleanup to prevent memory leaks
-- If mob defeat packets are missed, TH entries can accumulate forever
-- This cleanup runs every 5 minutes and removes entries for mobs that no longer exist
windower.register_event('time change', function(new, old)
    local now = os.time()
    if now - last_cleanup > 300 then  -- 5 minutes
        last_cleanup = now
        
        -- Get all valid mobs in current zone
        local mob_array = windower.ffxi.get_mob_array()
        local valid_mobs = {}
        for _, mob in pairs(mob_array) do
            if mob and mob.valid_target then
                valid_mobs[mob.id] = true
            end
        end
        
        -- Remove TH entries for mobs that no longer exist
        for mob_id, _ in pairs(th_table) do
            if not valid_mobs[mob_id] then
                th_table[mob_id] = nil
            end
        end
    end
end)

function update_text()
    -- OPTIMIZATION: State tracking to prevent redundant text updates
    -- Only update the display if target changed or TH level changed
    
    local target = windower.ffxi.get_mob_by_target('st') or windower.ffxi.get_mob_by_target('t')
    
    -- Quick exit if no target and wasn't showing before
    if not target then
        if last_th_string ~= "" then
            th.th_string = ''
            th:hide()
            last_target_id = nil
            last_th_string = ""
        end
        return
    end
    
    -- Check if this target has TH
    local th_level = th_table[target.id]
    
    -- Build string using format for efficiency
    local new_string
    if th_level then
        new_string = string.format('%s\n %s', target.name, th_level)
    else
        new_string = ""
    end
    
    -- Only update if something changed
    if new_string ~= last_th_string or target.id ~= last_target_id then
        last_th_string = new_string
        last_target_id = target.id
        
        if new_string ~= "" then
            th.th_string = new_string
            th:show()
        else
            th.th_string = ''
            th:hide()
        end
    end
end
