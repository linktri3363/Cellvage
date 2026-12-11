--[[
    Cellvage - Salvage I cell manager for Windower 4
    Copyright (c) 2026 Linktri @ Asura. MIT License (see LICENSE).

    What it does inside the four Salvage I Remnants zones:
      * Tracks which of your 20 pathos are still locked (from the game's own
        "<restriction> removed for <Name>" lines and your pathos status icons).
      * Uses cells from your inventory as soon as you need them.
      * Lots on cells you still need and passes on the rest.
      * Shows a small EB2-style panel: run timer, what's left, cells held.
    And when you leave a Remnants zone it drops every Salvage cell you carry,
    so you're never blocked from re-entering.
]]

_addon.name     = 'Cellvage'
_addon.author   = 'Linktri @ Asura'
_addon.version  = '0.1.4'
_addon.commands = {'cellvage', 'cv'}

local config  = require('config')
local texts   = require('texts')
local packets = require('packets')

-- ---------------------------------------------------------------------------
-- Static data (IDs verified against Windower Resources)
-- ---------------------------------------------------------------------------
local REMNANTS = {
    [73] = 'Zhayolm', [74] = 'Arrapago', [75] = 'Bhaflau', [76] = 'Silver Sea',
}

-- One entry per cell, in display order. `msg` is the text the game prints
-- ("<msg> removed for <Name>"); `buff` is the pathos status icon that covers it.
local CELLS = {
    {key='incus',         id=5365, label='Weapon',     msg='Main Weapon/Sub-Weapon restriction', buff=259},
    {key='undulatus',     id=5371, label='Ranged',     msg='Ranged Weapon/Ammo restriction',     buff=259},
    {key='castellanus',   id=5366, label='Head/Neck',  msg='Head/Neck equipment restriction',    buff=259},
    {key='cumulus',       id=5367, label='Body',       msg='Body equipment restriction',         buff=259},
    {key='radiatus',      id=5368, label='Hands',      msg='Hand equipment restriction',         buff=259},
    {key='virga',         id=5372, label='Ears/Rings', msg='Earrings/Rings restriction',         buff=259},
    {key='cirrocumulus',  id=5370, label='Back/Waist', msg='Back/Waist equipment restriction',   buff=259},
    {key='stratus',       id=5369, label='Legs/Feet',  msg='Leg/Foot equipment restriction',     buff=259},
    {key='duplicatus',    id=5373, label='Subjob',     msg='Support Job restriction',            buff=260},
    {key='opacus',        id=5374, label='JA/WS',      msg='Job Abilities restriction',          buff=261},
    {key='praecipitatio', id=5375, label='Magic',      msg='Spellcasting restriction',           buff=262},
    {key='humilus',       id=5383, label='Max HP',     msg='Max HP Down',                        buff=263},
    {key='spissatus',     id=5384, label='Max MP',     msg='Max MP Down',                        buff=263},
    {key='pannus',        id=5376, label='STR',        msg='STR Down',                           buff=263},
    {key='fractus',       id=5377, label='DEX',        msg='DEX Down',                           buff=263},
    {key='congestus',     id=5378, label='VIT',        msg='VIT Down',                           buff=263},
    {key='nimbus',        id=5379, label='AGI',        msg='AGI Down',                           buff=263},
    {key='velum',         id=5380, label='INT',        msg='INT Down',                           buff=263},
    {key='pileus',        id=5381, label='MND',        msg='MND Down',                           buff=263},
    {key='mediocris',     id=5382, label='CHR',        msg='CHR Down',                           buff=263},
}

local CELL_BY_ID, CELL_BY_KEY, CELL_BY_MSG = {}, {}, {}
for _, c in ipairs(CELLS) do
    c.name = c.key:sub(1, 1):upper()..c.key:sub(2)..' Cell'     -- e.g. "Incus Cell"
    CELL_BY_ID[c.id] = c
    CELL_BY_KEY[c.key] = c
    CELL_BY_MSG[c.msg:lower()] = c
end

-- Pathos status icons: encumbrance, Obliviscence, impairment, Omerta, debilitation
local PATHOS_BUFFS = {259, 260, 261, 262, 263}

-- Status effects that stop you using items
local BLOCKING_BUFFS = {
    [2] = 'asleep', [19] = 'asleep', [4] = 'paralyzed', [566] = 'paralyzed',
    [7] = 'petrified', [10] = 'stunned', [14] = 'charmed', [17] = 'charmed',
    [28] = 'terrorized', [473] = 'muddled',
}

-- Bags: cells can sit in these and be pulled to inventory anywhere
local CARRY_BAGS = {5, 6, 7}                  -- satchel, sack, case
-- Bags only reachable in the Mog House (cells here still block re-entry)
local HOUSE_BAGS = {[1] = 'Mog Safe', [2] = 'Storage', [4] = 'Mog Locker', [9] = 'Mog Safe 2'}

local RUN_SECONDS = 100 * 60
local ARRAPAGO    = 74
local NYZUL       = 77     -- Arrapago Remnants' entrance is on Nyzul Isle
local JST         = 9 * 3600
local USE_RETRY   = 4      -- seconds between use attempts
local MAX_TRIES   = 3      -- give up on a cell after this many unconfirmed uses

local COL = {
    header = {200, 220, 255},
    need   = {255,  90,  90},
    held   = {255, 215,   0},
    done   = { 80, 255, 128},
    dim    = {170, 170, 170},
}
local STROKE = {width = 2, alpha = 180, red = 50, green = 50, blue = 50}

-- ---------------------------------------------------------------------------
-- Settings (per character)
-- ---------------------------------------------------------------------------
local defaults = {
    pos       = {x = 150, y = 600},
    font      = 'Grammara',
    font_size = 8,
    show      = true,
    autouse   = true,
    autolot   = true,
    autopass  = true,
    autodrop  = true,
    autotrim  = true,    -- drop spare cells once nobody here needs them
    hold      = '',      -- comma list of cell keys never auto-used
    arrapago  = 0,       -- os.time() you last entered Arrapago (once per JST day)
    run       = {zone = 0, started = 0, cleared = ''},
}

local settings
local box

-- ---------------------------------------------------------------------------
-- Run state
-- ---------------------------------------------------------------------------
local run = {
    zone        = nil,     -- Remnants zone id, nil when not in a run
    started     = 0,       -- os.time() the run began
    cleared     = {},      -- [key] = true once your pathos is removed
    seen_pathos = false,   -- a pathos icon has been seen this run (buff checks are safe)
}
local others     = {}      -- [name][key] = true (other players; for the next version)
local tries      = {}      -- [key] = unconfirmed use attempts
local stuck      = {}      -- [key] = true, gave up auto-using
local lotted     = {}      -- [key] = os.clock() we lotted one
local next_use   = 0       -- os.clock() before which we won't try a cell
local busy_until = 0       -- os.clock() until which you're mid-action
local pause_why  = nil     -- shown on the panel when auto-use is waiting
local dropping   = false

local function say(msg, col)
    windower.add_to_chat(col or 207, '[Cellvage] '..msg)
end

local function split_keys(s)
    local t = {}
    for k in (s or ''):gmatch('[^,%s]+') do t[k] = true end
    return t
end

local function join_keys(t)
    local list = {}
    for _, c in ipairs(CELLS) do if t[c.key] then list[#list+1] = c.key end end
    return table.concat(list, ',')
end

local function current_zone()
    local info = windower.ffxi.get_info()
    return info and info.zone
end

local function save_run()
    settings.run.zone    = run.zone or 0
    settings.run.started = run.started or 0
    settings.run.cleared = join_keys(run.cleared)
    settings:save()
end

local function start_run(zone_id)
    run.zone, run.started, run.cleared, run.seen_pathos = zone_id, os.time(), {}, false
    tries, stuck, lotted, others = {}, {}, {}, {}
    save_run()
end

local function end_run()
    run.zone, run.started, run.cleared, run.seen_pathos = nil, 0, {}, false
    tries, stuck, lotted = {}, {}, {}
    save_run()
end

-- Picks up a saved run after a reload or relog in the same Remnants zone
local function restore_run()
    local z = current_zone()
    if not z or not REMNANTS[z] then
        run.zone = nil
        return
    end
    local saved = settings.run
    if saved.zone == z and saved.started > 0 and os.time() - saved.started < RUN_SECONDS + 300 then
        run.zone, run.started = z, saved.started
        run.cleared = split_keys(saved.cleared)
        run.seen_pathos = false
    else
        start_run(z)
    end
end

local function mark_cleared(cell)
    if run.cleared[cell.key] then return end
    run.cleared[cell.key] = true
    tries[cell.key], stuck[cell.key] = nil, nil
    save_run()
end

-- ---------------------------------------------------------------------------
-- Arrapago daily lockout (resets at 0:00 JST)
-- ---------------------------------------------------------------------------
local function last_jst_midnight(t)
    return math.floor((t + JST) / 86400) * 86400 - JST
end

-- Returns nil if Arrapago is open, else seconds until the next reset
local function arrapago_wait()
    local now = os.time()
    local reset = last_jst_midnight(now)
    if (settings.arrapago or 0) < reset then return nil end
    return reset + 86400 - now
end

local function arrapago_text()
    local wait = arrapago_wait()
    if not wait then return 'Arrapago: open' end
    return ('Arrapago: locked, resets in %dh %02dm (0:00 JST)'):format(
        math.floor(wait / 3600), math.floor(wait % 3600 / 60))
end

-- ---------------------------------------------------------------------------
-- Inventory helpers
-- ---------------------------------------------------------------------------
-- Returns {[key] = {count=, slot=}} for cells in your inventory
local function held_cells()
    local held = {}
    local inv = windower.ffxi.get_items(0)
    if not inv or not inv.max then return held end
    for slot = 1, inv.max do
        local it = inv[slot]
        if it and it.id and CELL_BY_ID[it.id] and it.status == 0 then
            local key = CELL_BY_ID[it.id].key
            held[key] = held[key] or {count = 0, slot = slot}
            held[key].count = held[key].count + (it.count or 1)
        end
    end
    return held
end

local function free_slots()
    local inv = windower.ffxi.get_items(0)
    if not inv or not inv.max then return nil end
    local used = 0
    for slot = 1, inv.max do
        if inv[slot] and inv[slot].id and inv[slot].id ~= 0 then used = used + 1 end
    end
    return inv.max - used
end

local function needs(cell)
    return not run.cleared[cell.key]
end

-- ---------------------------------------------------------------------------
-- Pathos checks from status icons
-- ---------------------------------------------------------------------------
local function check_buffs()
    if not run.zone then return end
    local p = windower.ffxi.get_player()
    if not p or not p.buffs then return end
    local have = {}
    for _, b in ipairs(p.buffs) do have[b] = true end
    for _, b in ipairs(PATHOS_BUFFS) do
        if have[b] then run.seen_pathos = true end
    end
    -- Only trust a missing icon once we've seen icons this run; right after
    -- zoning the buff list can be empty before the server sends it.
    if not run.seen_pathos then return end
    local changed = false
    for _, c in ipairs(CELLS) do
        if not have[c.buff] and not run.cleared[c.key] then
            run.cleared[c.key] = true
            changed = true
        end
    end
    if changed then save_run() end
end

-- ---------------------------------------------------------------------------
-- Auto-use
-- ---------------------------------------------------------------------------
local function blocked_reason(p)
    if p.status ~= 0 and p.status ~= 1 then return 'busy' end
    for _, b in ipairs(p.buffs or {}) do
        if BLOCKING_BUFFS[b] then return BLOCKING_BUFFS[b] end
    end
    if os.clock() < busy_until then return 'busy' end
    return nil
end

local function try_use()
    pause_why = nil
    if not run.zone or not settings.autouse or dropping then return end
    if os.clock() < next_use then return end
    local p = windower.ffxi.get_player()
    if not p then return end

    local held = held_cells()
    local hold = split_keys(settings.hold)
    local pick
    for _, c in ipairs(CELLS) do
        if needs(c) and held[c.key] and not hold[c.key] and not stuck[c.key] then
            pick = c
            break
        end
    end
    if not pick then return end

    local why = blocked_reason(p)
    if why then
        pause_why = why
        return
    end

    tries[pick.key] = (tries[pick.key] or 0) + 1
    if tries[pick.key] > MAX_TRIES then
        stuck[pick.key] = true
        say(pick.label..': used '..MAX_TRIES..' times with no unlock message. Stopped auto-using it. '
            ..'//cv cleared '..pick.key..' or //cv need '..pick.key..' to fix.', 167)
        return
    end
    next_use = os.clock() + USE_RETRY
    windower.chat.input('/item "'..pick.name..'" <me>')
end

-- ---------------------------------------------------------------------------
-- Treasure pool
-- ---------------------------------------------------------------------------
-- Real players in your party/alliance (trusts don't count). Lotting only
-- exists with 2+ players; solo, cells come straight to you.
local function player_count()
    local party = windower.ffxi.get_party()
    if not party then return 1 end
    local n = 0
    for _, slot in ipairs({'p0','p1','p2','p3','p4','p5','a10','a11','a12','a13','a14','a15',
                           'a20','a21','a22','a23','a24','a25'}) do
        local m = party[slot]
        if m and m.name then
            local id = m.mob and m.mob.id
            local is_trust = (m.mob and m.mob.is_npc) or (id and id >= 0x01000000)
            if not is_trust then n = n + 1 end
        end
    end
    return n
end

local function handle_pool_item(item_id, index)
    local cell = CELL_BY_ID[item_id]
    if not cell or not run.zone then return end
    if player_count() < 2 then return end      -- solo (or you + trusts): never lot or pass
    local held = held_cells()
    local recently_lotted = lotted[cell.key] and os.clock() - lotted[cell.key] < 60
    local want = needs(cell) and not held[cell.key] and not recently_lotted

    if want and settings.autolot then
        lotted[cell.key] = os.clock()
        coroutine.schedule(function()
            packets.inject(packets.new('outgoing', 0x041, {['Slot'] = index}))
        end, 0.5 + math.random())
    elseif not want and settings.autopass then
        coroutine.schedule(function()
            packets.inject(packets.new('outgoing', 0x042, {['Slot'] = index}))
        end, 0.5 + math.random())
    end
end

-- ---------------------------------------------------------------------------
-- Dropping cells
-- ---------------------------------------------------------------------------
local function count_cells_in(bag)
    local found = {}
    local items = windower.ffxi.get_items(bag)
    if not items or not items.max then return found end
    for slot = 1, items.max do
        local it = items[slot]
        if it and it.id and CELL_BY_ID[it.id] and it.status == 0 then
            found[#found+1] = {slot = slot, count = it.count or 1, cell = CELL_BY_ID[it.id]}
        end
    end
    return found
end

local function drop_all()
    if dropping then return end
    dropping = true

    -- 1. Pull cells from satchel / sack / case into inventory
    for _, bag in ipairs(CARRY_BAGS) do
        for _, f in ipairs(count_cells_in(bag)) do
            local free = free_slots()
            if free and free > 0 then
                windower.ffxi.get_item(bag, f.slot, f.count)
                coroutine.sleep(0.6)
            else
                say('Inventory full - could not pull '..f.cell.label..' cells out of a bag.', 167)
            end
        end
    end
    coroutine.sleep(1.5)

    -- 2. Drop everything in inventory
    local dropped = 0
    for _, f in ipairs(count_cells_in(0)) do
        packets.inject(packets.new('outgoing', 0x028, {
            ['Count'] = f.count, ['Bag'] = 0, ['Inventory Index'] = f.slot,
        }))
        dropped = dropped + f.count
        coroutine.sleep(0.6)
    end
    if dropped > 0 then
        say('Dropped '..dropped..' cell'..(dropped == 1 and '' or 's')..'.')
    end

    -- 3. Mog House bags can't be reached from here; just warn
    for bag, name in pairs(HOUSE_BAGS) do
        local found = count_cells_in(bag)
        if #found > 0 then
            say('You have cells in your '..name..'. Drop them in your Mog House or you can\'t re-enter Salvage.', 167)
        end
    end

    dropping = false
end

-- Waits for your inventory to load after zoning, then drops
local function drop_after_zone()
    for _ = 1, 10 do
        coroutine.sleep(2)
        local inv = windower.ffxi.get_items(0)
        if inv and inv.max and inv.max > 0 then
            coroutine.sleep(2)
            drop_all()
            return
        end
    end
    say('Inventory never loaded after zoning - type //cv drop to drop cells.', 167)
end

-- ---------------------------------------------------------------------------
-- Trimming spare cells during the run
-- ---------------------------------------------------------------------------
-- Names of the other real players (not trusts) in your party/alliance who are
-- in this zone right now.
local function other_players_here()
    local party = windower.ffxi.get_party()
    local me = windower.ffxi.get_player()
    local z = current_zone()
    local names = {}
    if not party or not me then return names end
    for _, slot in ipairs({'p1','p2','p3','p4','p5','a10','a11','a12','a13','a14','a15',
                           'a20','a21','a22','a23','a24','a25'}) do
        local m = party[slot]
        if m and m.name and m.name ~= me.name and m.zone == z then
            local id = m.mob and m.mob.id
            local is_trust = (m.mob and m.mob.is_npc) or (id and id >= 0x01000000)
            if not is_trust then names[#names+1] = m.name end
        end
    end
    return names
end

-- A cell is spare when you've had that restriction removed and so has every
-- other real player here. Anyone we haven't seen an unlock line for is
-- assumed to still need it, so in doubt the cell is kept.
local function is_spare(cell)
    if not run.cleared[cell.key] then return false end
    for _, name in ipairs(other_players_here()) do
        if not (others[name] and others[name][cell.key]) then return false end
    end
    return true
end

local next_trim = 0
local function trim_surplus()
    if not run.zone or not settings.autotrim or dropping then return end
    if os.clock() < next_trim then return end
    for _, f in ipairs(count_cells_in(0)) do
        if is_spare(f.cell) then
            next_trim = os.clock() + 2          -- one stack at a time
            packets.inject(packets.new('outgoing', 0x028, {
                ['Count'] = f.count, ['Bag'] = 0, ['Inventory Index'] = f.slot,
            }))
            say('Dropped spare '..f.cell.name..(f.count > 1 and ' x'..f.count or '')
                ..' (nobody here needs it).')
            return
        end
    end
end

-- ---------------------------------------------------------------------------
-- Panel
-- ---------------------------------------------------------------------------
local function cs(c, s)
    return ('\\cs(%d,%d,%d)%s\\cr'):format(c[1], c[2], c[3], s)
end

local function render()
    if not box then return end
    local z = current_zone()
    if not settings.show or not run.zone or z ~= run.zone then
        box:hide()
        return
    end

    local left = math.max(0, RUN_SECONDS - (os.time() - run.started))
    local timer = ('%d:%02d'):format(math.floor(left / 60), left % 60)
    local held = held_cells()
    local done = 0
    for _, c in ipairs(CELLS) do if run.cleared[c.key] then done = done + 1 end end

    local lines = {}
    lines[#lines+1] = cs(COL.header, 'Cellvage  '..REMNANTS[run.zone]..'  '..timer)
    if done == #CELLS then
        lines[#lines+1] = cs(COL.done, 'All 20 pathos removed')
    else
        lines[#lines+1] = cs(COL.dim, done..'/20 unlocked')
        local hold = split_keys(settings.hold)
        for _, c in ipairs(CELLS) do
            if not run.cleared[c.key] then
                local h = held[c.key]
                local tag = ''
                if stuck[c.key] then tag = '  (stuck)'
                elseif hold[c.key] then tag = '  (hold)' end
                if h then
                    lines[#lines+1] = cs(COL.held, c.label..'  x'..h.count..tag)
                else
                    lines[#lines+1] = cs(COL.need, c.label..tag)
                end
            end
        end
    end
    if pause_why and settings.autouse then
        lines[#lines+1] = cs(COL.dim, 'waiting: '..pause_why)
    end
    local free = free_slots()
    if free and free < 3 then
        lines[#lines+1] = cs(COL.need, 'Inventory: '..free..' free!')
    end

    box:text(table.concat(lines, '\n'))
    box:show()
end

local function make_box()
    if box then box:destroy() end
    box = texts.new('', {
        pos   = {x = settings.pos.x, y = settings.pos.y},
        text  = {size = settings.font_size, font = settings.font, stroke = STROKE},
        flags = {bold = true, draggable = true, italic = false},
        bg    = {visible = false},
    })
end

-- ---------------------------------------------------------------------------
-- Events
-- ---------------------------------------------------------------------------
local function load_settings()
    settings = config.load(defaults)
    make_box()
    restore_run()
    -- Loaded while already inside Arrapago: count today's entry
    if current_zone() == ARRAPAGO and (settings.arrapago or 0) < last_jst_midnight(os.time()) then
        settings.arrapago = os.time()
        settings:save()
    end
end

windower.register_event('load', function()
    if windower.ffxi.get_info().logged_in then load_settings() end
end)

windower.register_event('login', function()
    coroutine.schedule(load_settings, 3)
end)

windower.register_event('logout', function()
    if box then box:hide() end
end)

windower.register_event('zone change', function(new_id, old_id)
    if new_id == ARRAPAGO and not REMNANTS[old_id] then
        settings.arrapago = os.time()
        settings:save()
    elseif new_id == NYZUL and arrapago_wait() then
        say(arrapago_text())
    end
    if REMNANTS[new_id] then
        if not REMNANTS[old_id] or run.zone ~= new_id then start_run(new_id) end
        local free = free_slots()
        if free and free < 5 then say('Only '..free..' inventory slots free - cells will be lost if you fill up.', 167) end
    elseif REMNANTS[old_id] then
        end_run()
        if settings.autodrop then coroutine.schedule(drop_after_zone, 0) end
    end
end)

-- The game's own unlock line: "<restriction> removed for <Name>"
windower.register_event('incoming text', function(original)
    if not run.zone then return end
    local text = windower.convert_auto_trans(original):gsub('\31.', ''):gsub('\30.', '')
    local what, name = text:match('(.-) removed for (%a+)')
    if not what then return end
    local cell = CELL_BY_MSG[what:gsub('^%s+', ''):lower()]
    if not cell then return end
    local me = windower.ffxi.get_player()
    if me and name == me.name then
        mark_cleared(cell)
    else
        others[name] = others[name] or {}
        others[name][cell.key] = true
    end
end)

windower.register_event('incoming chunk', function(id, data)
    if id == 0x0D2 and run.zone then
        local p = packets.parse('incoming', data)
        if p and not p['Old'] then handle_pool_item(p['Item'], p['Index']) end
    end
end)

-- Tracks when you're mid-action so auto-use doesn't interrupt you,
-- and confirms a cell use from the item-finish action
windower.register_event('action', function(act)
    local me = windower.ffxi.get_player()
    if not me or act.actor_id ~= me.id then return end
    local cat = act.category
    if cat == 7 or cat == 8 or cat == 9 or cat == 12 then       -- WS / cast / item / ranged start
        busy_until = os.clock() + (cat == 8 and 10 or 4)
        if act.param == 28787 then busy_until = 0 end           -- interrupted
    elseif cat == 2 or cat == 3 or cat == 4 or cat == 5 or cat == 6 then
        busy_until = 0
        if cat == 5 and run.zone and CELL_BY_ID[act.param] then
            -- Item finished; the unlock line normally confirms it too
            mark_cleared(CELL_BY_ID[act.param])
        end
    end
end)

windower.register_event('mouse', function(type)
    if type == 2 and box and settings then                      -- left button released
        local x, y = box:pos()
        if x ~= settings.pos.x or y ~= settings.pos.y then
            settings.pos.x, settings.pos.y = x, y
            settings:save()
        end
    end
end)

local last_tick = 0
windower.register_event('prerender', function()
    if not settings then return end
    local now = os.clock()
    if now - last_tick < 0.5 then return end
    last_tick = now
    if run.zone then
        check_buffs()
        try_use()
        trim_surplus()
    end
    render()
end)

-- ---------------------------------------------------------------------------
-- Commands
-- ---------------------------------------------------------------------------
local function find_cell(word)
    if not word then return nil end
    word = word:lower():gsub(' cell$', '')
    if CELL_BY_KEY[word] then return CELL_BY_KEY[word] end
    for _, c in ipairs(CELLS) do
        if c.label:lower() == word or c.key:sub(1, #word) == word then return c end
    end
    return nil
end

local function onoff(v) return v and 'on' or 'off' end

local TOGGLES = {autouse = true, autolot = true, autopass = true, autodrop = true, autotrim = true}

local function help()
    say('Commands (//cv ...):')
    say('  show | hide              panel on/off')
    say('  autouse|autolot|autopass|autodrop|autotrim on|off')
    say('  drop                     drop all cells now')
    say('  hold <cell> | unhold <cell>   never auto-use that cell')
    say('  cleared <cell> | need <cell>  fix the tracker by hand')
    say('  reset                    start a fresh run in this zone')
    say('  status                   show settings and tracker')
    say('  flags                    debug: decode the 0x01B pathos bits')
    say('  pos <x> <y>              move the panel')
end

windower.register_event('addon command', function(cmd, ...)
    if not settings then return end
    local args = {...}
    cmd = (cmd or 'help'):lower()

    if cmd == 'help' then
        help()
    elseif cmd == 'show' or cmd == 'hide' then
        settings.show = (cmd == 'show')
        settings:save()
    elseif TOGGLES[cmd] then
        local v = (args[1] or ''):lower()
        if v == 'on' or v == 'off' then
            settings[cmd] = (v == 'on')
            settings:save()
        end
        say(cmd..' is '..onoff(settings[cmd]))
    elseif cmd == 'drop' then
        coroutine.schedule(drop_all, 0)
    elseif cmd == 'hold' or cmd == 'unhold' then
        local c = find_cell(args[1])
        if not c then return say('Unknown cell: '..tostring(args[1]), 167) end
        local hold = split_keys(settings.hold)
        hold[c.key] = (cmd == 'hold') or nil
        settings.hold = join_keys(hold)
        settings:save()
        say(c.label..(cmd == 'hold' and ' held - won\'t be auto-used.' or ' released.'))
    elseif cmd == 'cleared' or cmd == 'need' then
        local c = find_cell(args[1])
        if not c then return say('Unknown cell: '..tostring(args[1]), 167) end
        run.cleared[c.key] = (cmd == 'cleared') or nil
        tries[c.key], stuck[c.key] = nil, nil
        save_run()
        say(c.label..' marked '..(cmd == 'cleared' and 'unlocked.' or 'still needed.'))
    elseif cmd == 'reset' then
        local z = current_zone()
        if z and REMNANTS[z] then start_run(z) say('Fresh run started.') else say('Not in a Remnants zone.') end
    elseif cmd == 'status' then
        say(('autouse %s, autolot %s, autopass %s, autodrop %s, autotrim %s, hold: %s'):format(
            onoff(settings.autouse), onoff(settings.autolot), onoff(settings.autopass),
            onoff(settings.autodrop), onoff(settings.autotrim),
            settings.hold ~= '' and settings.hold or 'none'))
        say(arrapago_text())
        if run.zone then
            local left = {}
            for _, c in ipairs(CELLS) do if not run.cleared[c.key] then left[#left+1] = c.label end end
            say('Still locked: '..(#left > 0 and table.concat(left, ', ') or 'nothing'))
        end
    elseif cmd == 'flags' then
        local data = windower.packets.last_incoming(0x01B)
        if not data then return say('No 0x01B packet seen yet.') end
        local p = packets.parse('incoming', data)
        local f = p and p['Encumbrance Flags'] or 0
        local bits = {}
        for i = 0, 31 do
            bits[#bits+1] = (math.floor(f / 2^i) % 2 == 1) and '1' or '0'
            if i % 8 == 7 then bits[#bits+1] = ' ' end
        end
        say(('Encumbrance flags 0x%08X  bits 0->31: %s'):format(f, table.concat(bits)))
    elseif cmd == 'pos' then
        local x, y = tonumber(args[1]), tonumber(args[2])
        if x and y then
            settings.pos.x, settings.pos.y = x, y
            settings:save()
            if box then box:pos(x, y) end
        end
    else
        help()
    end
end)
