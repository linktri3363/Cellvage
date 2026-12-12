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
_addon.version  = '0.3.1'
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

-- Bits in the job-info packet's (0x01B) encumbrance flags; a set bit means
-- that slot or stat is still restricted. Subjob, JA/WS and magic aren't in it.
local FLAG_BITS = {
    incus = {0, 1}, undulatus = {2, 3}, castellanus = {4, 9}, cumulus = {5},
    radiatus = {6}, stratus = {7, 8}, cirrocumulus = {10, 15}, virga = {11, 12, 13, 14},
    pannus = {16}, fractus = {17}, congestus = {18}, nimbus = {19}, velum = {20},
    pileus = {21}, mediocris = {22}, humilus = {23}, spissatus = {24},
}

-- Job priority. Each cell is "core" for the jobs listed here and "extra" for
-- everyone else; cells not listed are core for every job. Priority only decides
-- WHO gets a cell among your boxes; every cell still gets used by someone.
local function jobset(list)
    local t = {}
    for j in list:gmatch('%a+') do t[j] = true end
    return t
end
local MELEE   = jobset('WAR MNK THF PLD DRK BST RNG SAM NIN DRG BLU COR PUP DNC RUN')
local CORE_FOR = {
    praecipitatio = jobset('WHM BLM RDM PLD DRK BRD SMN BLU SCH GEO RUN NIN'),  -- Magic
    spissatus     = jobset('WHM BLM RDM PLD DRK BRD SMN BLU SCH GEO RUN'),      -- Max MP
    undulatus     = jobset('RNG COR THF'),                                      -- Ranged
    pannus        = MELEE,                                                      -- STR
    fractus       = MELEE,                                                      -- DEX
    congestus     = jobset('PLD RUN WAR MNK'),                                  -- VIT
    nimbus        = jobset('THF RNG COR NIN DNC'),                              -- AGI
    velum         = jobset('BLM RDM SCH GEO BLU DRK'),                          -- INT
    pileus        = jobset('WHM RDM SCH GEO PLD RUN'),                          -- MND
    mediocris     = jobset('BRD BST DNC'),                                      -- CHR
}
local function priority(job, key)
    if not CORE_FOR[key] then return 2 end
    return (job and CORE_FOR[key][job]) and 2 or 1
end

local DEFER_MAX = 120      -- seconds a box holds a cell for a core-job box before using it
local LATE      = 600      -- with this little run time left, nobody holds cells back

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
local IPC_TAG     = 'cellvage1'
local STATE_EVERY = 3      -- seconds between state broadcasts to your other boxes
local STALE       = 15     -- a box we haven't heard from this long is ignored
local TRADE_RANGE = 5      -- yalms; boxes must be this close to hand off a cell
local TRADE_TIMEOUT = 20   -- seconds before an unfinished trade is cancelled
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
    autotrade = true,    -- hand spare cells to your other boxes that need them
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
    seen_flags  = false,   -- a non-zero encumbrance flags packet has been seen this run
}
local others     = {}      -- [name][key] = true, from other players' unlock lines
local boxes      = {}      -- [name] = state broadcast by your other boxes over IPC
local trade      = nil     -- the box-to-box trade in progress, if any
local expect     = {}      -- [giver name] = {key=, t=} a box told us it's about to trade
local next_trade = 0       -- os.clock() before which we won't start a trade
local trade_note = nil     -- shown on the panel (e.g. "move closer")
local state_dirty = true   -- broadcast our state at the next tick
local deferred   = {}      -- [key] = box name we're holding that cell for
local defer_since = {}     -- [key] = os.clock() we started holding it
local settle_until = 0      -- os.clock() before which extra-priority cells wait to hear from boxes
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
    run.seen_flags = false
    tries, stuck, lotted, others, expect = {}, {}, {}, {}, {}
    deferred, defer_since = {}, {}
    trade, trade_note, state_dirty = nil, nil, true
    settle_until = os.clock() + 2 * STATE_EVERY + 1
    save_run()
end

local function end_run()
    run.zone, run.started, run.cleared, run.seen_pathos = nil, 0, {}, false
    run.seen_flags = false
    tries, stuck, lotted, expect = {}, {}, {}, {}
    deferred, defer_since = {}, {}
    trade, trade_note, state_dirty = nil, nil, true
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
    state_dirty = true
    save_run()
end

-- Applies the job-info packet's encumbrance flags. Only ever marks things
-- unlocked (never re-locks), and only after a non-zero value has been seen this
-- run, since the value is 0 outside Salvage and can arrive before pathos apply.
local function apply_flags(flags)
    if not run.zone or not flags then return end
    if flags ~= 0 then run.seen_flags = true end
    if not run.seen_flags then return end
    local changed = false
    for key, bits in pairs(FLAG_BITS) do
        local locked = false
        for _, b in ipairs(bits) do
            if math.floor(flags / 2^b) % 2 == 1 then locked = true break end
        end
        if not locked and not run.cleared[key] then
            run.cleared[key] = true
            tries[key], stuck[key] = nil, nil
            changed = true
        end
    end
    if changed then
        state_dirty = true
        save_run()
    end
end

-- ---------------------------------------------------------------------------
-- Party helpers
-- ---------------------------------------------------------------------------
local PARTY_SLOTS = {'p0','p1','p2','p3','p4','p5','a10','a11','a12','a13','a14','a15',
                     'a20','a21','a22','a23','a24','a25'}

local function is_trust(m)
    local id = m.mob and m.mob.id
    return (m.mob and m.mob.is_npc) or (id and id >= 0x01000000) or false
end

local function in_my_party(name)
    local party = windower.ffxi.get_party()
    if not party then return false end
    for _, slot in ipairs(PARTY_SLOTS) do
        local m = party[slot]
        if m and m.name == name then return true end
    end
    return false
end

-- Any other real (non-trust) player in your party or alliance?
local function has_other_players()
    local party = windower.ffxi.get_party()
    local me = windower.ffxi.get_player()
    if not party or not me then return false end
    for _, slot in ipairs(PARTY_SLOTS) do
        local m = party[slot]
        if m and m.name and m.name ~= me.name and not is_trust(m) then return true end
    end
    return false
end

-- Your other box's latest state, if it's fresh, in this zone and in your party
local function fresh_box(name)
    local b = boxes[name]
    if not b or os.clock() - b.t > STALE then return nil end
    if b.zone ~= current_zone() or not in_my_party(name) then return nil end
    return b
end

-- Has this player had this restriction removed? Boxes report it directly;
-- other players are known only from unlock lines we've seen.
local function player_cleared(name, key)
    local b = fresh_box(name)
    if b then return b.cleared[key] == true end
    return others[name] ~= nil and others[name][key] == true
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
    local left = RUN_SECONDS - (os.time() - run.started)
    local pick
    deferred = {}
    for _, c in ipairs(CELLS) do
        if needs(c) and held[c.key] and not hold[c.key] and not stuck[c.key] then
            -- Hold it for one of your boxes whose job has this cell as core,
            -- but never for long: after DEFER_MAX, or late in the run, use it.
            local for_box = nil
            local extra = priority(p.main_job, c.key) < 2
            if extra and os.clock() < settle_until and left > LATE and has_other_players() then
                for_box = '...'                 -- give your boxes a moment to report in
            elseif extra and left > LATE then
                for name, _ in pairs(boxes) do
                    local b = fresh_box(name)
                    if b and not b.cleared[c.key] and (b.held[c.key] or 0) == 0
                       and priority(b.job, c.key) == 2 and (not for_box or name < for_box) then
                        for_box = name
                    end
                end
            end
            if for_box == '...' then
                -- still settling; neither use nor offer it yet
            elseif for_box then
                defer_since[c.key] = defer_since[c.key] or os.clock()
                if os.clock() - defer_since[c.key] >= DEFER_MAX then for_box = nil end
            else
                defer_since[c.key] = nil
            end
            if for_box == '...' then
                -- skip for now
            elseif for_box then
                deferred[c.key] = for_box
            elseif not pick then
                pick = c
            end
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
    for _, slot in ipairs(PARTY_SLOTS) do
        local m = party[slot]
        if m and m.name and not is_trust(m) then n = n + 1 end
    end
    return n
end

local function handle_pool_item(item_id, index)
    local cell = CELL_BY_ID[item_id]
    if not cell or not run.zone then return end
    if player_count() < 2 then return end      -- solo (or you + trusts): never lot or pass
    local me = windower.ffxi.get_player()
    if not me then return end

    -- Everyone on your PC who needs this cell and isn't holding one. Every box
    -- works out the same list, and the first name alphabetically lots; the rest
    -- pass. With no box needing it, all boxes pass so other players can have it.
    local held = held_cells()
    local recently_lotted = lotted[cell.key] and os.clock() - lotted[cell.key] < 60
    -- Core jobs for this cell come first, then alphabetical.
    local winner, best = nil, 0
    local function consider(name, prio)
        if prio > best or (prio == best and (not winner or name < winner)) then
            winner, best = name, prio
        end
    end
    if needs(cell) and not held[cell.key] and not recently_lotted then
        consider(me.name, priority(me.main_job, cell.key))
    end
    for name, _ in pairs(boxes) do
        local b = fresh_box(name)
        if b and name ~= me.name and not b.cleared[cell.key] and (b.held[cell.key] or 0) == 0 then
            consider(name, priority(b.job, cell.key))
        end
    end
    local want = (winner == me.name)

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
    for _, slot in ipairs(PARTY_SLOTS) do
        local m = party[slot]
        if m and m.name and m.name ~= me.name and m.zone == z and not is_trust(m) then
            names[#names+1] = m.name
        end
    end
    return names
end

-- A cell is spare when you've had that restriction removed and so has every
-- other real player here (your boxes report it; others are known from their
-- unlock lines). Anyone not known to be unlocked is assumed to still need it,
-- so in doubt the cell is kept (and may be traded to a box that needs it).
local function is_spare(cell)
    if not run.cleared[cell.key] then return false end
    for _, name in ipairs(other_players_here()) do
        if not player_cleared(name, cell.key) then return false end
    end
    return true
end

local next_trim = 0
local function trim_surplus()
    if not run.zone or not settings.autotrim or dropping or trade then return end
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
-- Multibox: share state with your other boxes over Windower IPC
-- ---------------------------------------------------------------------------
-- Message: cellvage1|state|Name|zone|cleared,keys|key:count,...|status|trading|job
--          cellvage1|offer|Giver|Receiver|key
local last_state = 0

local function broadcast_state()
    local me = windower.ffxi.get_player()
    if not me then return end
    local held = {}
    for key, h in pairs(held_cells()) do held[#held+1] = key..':'..h.count end
    local msg = table.concat({IPC_TAG, 'state', me.name, tostring(current_zone() or 0),
        join_keys(run.cleared), table.concat(held, ','), tostring(me.status or 0),
        trade and '1' or '0', me.main_job or ''}, '|')
    windower.send_ipc_message(msg)
    last_state, state_dirty = os.clock(), false
end

local function split(str, sep)
    local out = {}
    for field in (str..sep):gmatch('(.-)'..sep:gsub('%p', '%%%0')) do out[#out+1] = field end
    return out
end

local function on_ipc(msg)
    local f = split(msg, '|')
    if f[1] ~= IPC_TAG then return end
    local me = windower.ffxi.get_player()
    if not me then return end
    if f[2] == 'state' and f[3] and f[3] ~= me.name then
        local held = {}
        for pair in (f[6] or ''):gmatch('[^,]+') do
            local k, n = pair:match('(%a+):(%d+)')
            if k then held[k] = tonumber(n) end
        end
        boxes[f[3]] = {
            zone = tonumber(f[4]), cleared = split_keys(f[5]), held = held,
            status = tonumber(f[7]) or 0, trading = (f[8] == '1'),
            job = (f[9] ~= '' and f[9]) or nil, t = os.clock(),
        }
    elseif f[2] == 'offer' and f[4] == me.name and CELL_BY_KEY[f[5] or ''] then
        expect[f[3]] = {key = f[5], t = os.clock()}
    end
end

-- ---------------------------------------------------------------------------
-- Multibox: hand spare cells to a box that needs them
-- ---------------------------------------------------------------------------
-- Giver: offer over IPC, send a trade request, place the cell, confirm.
-- Receiver: accept only a request it was told to expect, confirm only if the
-- item offered is that cell; anything else is cancelled.
local function trade_packet(id, fields)
    packets.inject(packets.new('outgoing', id, fields))
end

local function finish_trade(note, cooldown)
    if note then say(note) end
    trade = nil
    next_trade = os.clock() + (cooldown or 3)
    state_dirty = true
end

local function cancel_trade(note)
    trade_packet(0x033, {['Type'] = 1, ['Trade Count'] = 0})
    finish_trade(note, 10)
end

local function try_trade()
    trade_note = nil
    if not run.zone or not settings.autotrade or dropping then return end
    if trade then
        if os.clock() - trade.t > TRADE_TIMEOUT then
            cancel_trade('Trade with '..(trade.to or trade.from)..' timed out - cancelled.')
        end
        return
    end
    if os.clock() < next_trade then return end
    local me = windower.ffxi.get_player()
    if not me or me.status ~= 0 then return end            -- only trade while idle

    local held = held_cells()
    for _, c in ipairs(CELLS) do
        local h = held[c.key]
        if h and (run.cleared[c.key] or deferred[c.key]) then
            -- A cell I no longer need, or one I'm holding for a core-job box.
            -- Give it to the box that needs it: core jobs first, then alphabetical.
            local target, best = nil, 0
            for name, _ in pairs(boxes) do
                local b = fresh_box(name)
                if b and not b.cleared[c.key] and (b.held[c.key] or 0) == 0
                   and not b.trading and b.status == 0 then
                    local prio = priority(b.job, c.key)
                    if deferred[c.key] and prio < 2 then prio = 0 end   -- held only for core jobs
                    if prio > best or (prio == best and prio > 0 and name < target) then
                        target, best = name, prio
                    end
                end
            end
            if target then
                local mob = windower.ffxi.get_mob_by_name(target)
                if not mob or not mob.id then return end
                if math.sqrt(mob.distance or 1e9) > TRADE_RANGE then
                    trade_note = c.label..' for '..target..': get within '..TRADE_RANGE..' yalms'
                    return
                end
                trade = {role = 'give', to = target, key = c.key, item = c.id, slot = h.slot,
                         t = os.clock(), stage = 'request'}
                state_dirty = true
                windower.send_ipc_message(table.concat({IPC_TAG, 'offer', me.name, target, c.key}, '|'))
                coroutine.schedule(function()
                    if trade and trade.role == 'give' and trade.stage == 'request' then
                        trade_packet(0x032, {['Target'] = mob.id, ['Target Index'] = mob.index})
                    end
                end, 1)
                return
            end
        end
    end
end

-- Trade packets from the server
local function on_trade_chunk(id, data)
    if id == 0x021 then                                     -- someone asks to trade with you
        if trade or not settings.autotrade then return end
        local p = packets.parse('incoming', data)
        local mob = p and windower.ffxi.get_mob_by_id(p['Player'])
        local e = mob and expect[mob.name]
        if e and os.clock() - e.t < TRADE_TIMEOUT then
            expect[mob.name] = nil
            trade = {role = 'get', from = mob.name, key = e.key, t = os.clock(), stage = 'accepted'}
            state_dirty = true
            trade_packet(0x033, {['Type'] = 0, ['Trade Count'] = 0})
        end
    elseif not trade then
        return
    elseif id == 0x022 then                                 -- trade window state
        local p = packets.parse('incoming', data)
        if not p then return end
        if p['Type'] == 0 and trade.role == 'give' and trade.stage == 'request' then
            trade.stage = 'offered'
            trade_packet(0x034, {['Count'] = 1, ['Item'] = trade.item,
                                 ['Inventory Index'] = trade.slot, ['Slot'] = 1})
        elseif p['Type'] == 9 then
            local c = CELL_BY_KEY[trade.key]
            if trade.role == 'give' then
                finish_trade('Gave '..c.name..' to '..trade.to..'.')
            else
                finish_trade('Got '..c.name..' from '..trade.from..'.')
            end
        elseif p['Type'] == 1 then
            finish_trade('Trade cancelled.', 10)
        end
    elseif id == 0x025 then                                 -- your item is in the trade window
        local p = packets.parse('incoming', data)
        if p and trade.role == 'give' and trade.stage == 'offered' and p['Item'] == trade.item then
            trade.stage = 'confirmed'
            trade_packet(0x033, {['Type'] = 2, ['Trade Count'] = 0})
        end
    elseif id == 0x023 then                                 -- the other side's item changed
        local p = packets.parse('incoming', data)
        if not p or trade.role ~= 'get' then return end
        local want = CELL_BY_KEY[trade.key]
        if p['Item'] == want.id and (p['Count'] or 0) >= 1 then
            trade.stage = 'confirmed'
            trade_packet(0x033, {['Type'] = 2, ['Trade Count'] = p['Trade Count']})
        elseif (p['Count'] or 0) > 0 and p['Item'] ~= 0 and p['Item'] ~= 65535 then
            cancel_trade('Unexpected item offered by '..trade.from..' - cancelled.')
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
                elseif hold[c.key] then tag = '  (hold)'
                elseif deferred[c.key] then tag = '  (for '..deferred[c.key]..')' end
                -- Slot in red (need one) or gold (holding one), then the cell's name
                local cell_name = cs(COL.dim, '  '..c.name:gsub(' Cell$', ''))
                if h then
                    lines[#lines+1] = cs(COL.held, c.label)..cell_name..cs(COL.held, '  x'..h.count..tag)
                else
                    lines[#lines+1] = cs(COL.need, c.label)..cell_name..(tag ~= '' and cs(COL.need, tag) or '')
                end
            end
        end
    end
    if pause_why and settings.autouse then
        lines[#lines+1] = cs(COL.dim, 'waiting: '..pause_why)
    end
    if trade then
        lines[#lines+1] = cs(COL.held, 'Trading '..CELL_BY_KEY[trade.key].label
            ..(trade.role == 'give' and ' to '..trade.to or ' from '..trade.from))
    elseif trade_note then
        lines[#lines+1] = cs(COL.held, trade_note)
    end

    -- Everyone else here: boxes report exact counts, others are what we've seen
    for _, name in ipairs(other_players_here()) do
        local b = fresh_box(name)
        if b then
            local n = 0
            for _ in pairs(b.cleared) do n = n + 1 end
            lines[#lines+1] = cs(n == #CELLS and COL.done or COL.dim, name..'  '..n..'/20')
        else
            local n = 0
            for _ in pairs(others[name] or {}) do n = n + 1 end
            lines[#lines+1] = cs(COL.dim, name..'  '..n..' seen')
        end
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
    settle_until = os.clock() + 2 * STATE_EVERY + 1
    -- The last job-info packet tells us exactly what's still restricted
    local data = windower.packets.last_incoming(0x01B)
    if run.zone and data then
        local p = packets.parse('incoming', data)
        if p then apply_flags(p['Encumbrance Flags']) end
    end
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
    if not run.zone then return end
    if id == 0x0D2 then
        local p = packets.parse('incoming', data)
        if p and not p['Old'] then handle_pool_item(p['Item'], p['Index']) end
    elseif id == 0x01B then
        local p = packets.parse('incoming', data)
        if p then apply_flags(p['Encumbrance Flags']) end
    elseif id == 0x021 or id == 0x022 or id == 0x023 or id == 0x025 then
        on_trade_chunk(id, data)
    end
end)

windower.register_event('ipc message', function(msg)
    if settings then on_ipc(msg) end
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
        try_trade()
        trim_surplus()
    end
    if state_dirty or now - last_state >= STATE_EVERY then broadcast_state() end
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

local TOGGLES = {autouse = true, autolot = true, autopass = true, autodrop = true, autotrim = true,
                 autotrade = true}

local function help()
    say('Commands (//cv ...):')
    say('  show | hide              panel on/off')
    say('  autouse|autolot|autopass|autodrop|autotrim|autotrade on|off')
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
        say(('autouse %s, autolot %s, autopass %s, autodrop %s, autotrim %s, autotrade %s, hold: %s'):format(
            onoff(settings.autouse), onoff(settings.autolot), onoff(settings.autopass),
            onoff(settings.autodrop), onoff(settings.autotrim), onoff(settings.autotrade),
            settings.hold ~= '' and settings.hold or 'none'))
        local seen = {}
        for name, b in pairs(boxes) do
            if os.clock() - b.t <= STALE then seen[#seen+1] = name end
        end
        table.sort(seen)
        say('Boxes heard from: '..(#seen > 0 and table.concat(seen, ', ') or 'none'))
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
