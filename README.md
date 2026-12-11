# Cellvage

A Windower 4 addon that manages your cells in **Salvage I** (the original cell-based Remnants: Zhayolm, Arrapago, Bhaflau and Silver Sea).

By Linktri @ Asura.

## What it does

Inside a Remnants zone:

- **Tracks your pathos.** Every time the game says `<restriction> removed for <you>`, that unlock is ticked off. Your pathos status icons are used as a backup check.
- **Uses cells for you.** When a cell you still need is in your inventory, Cellvage uses it. It waits if you're asleep, paralyzed, stunned, petrified, terrorized, charmed, muddled, or in the middle of an action.
- **Lots and passes** (only with 2+ real players in your party or alliance; solo, cells come straight to you). When a cell drops into the treasure pool, it lots if you still need that cell and don't already have one. Otherwise it passes.
- **Drops spare cells.** Once your restriction for a cell is removed, extra copies of that cell are dropped from your inventory. In a party or alliance, a spare is only dropped once every real player in the zone has that restriction removed too (Cellvage reads their unlock lines). If it hasn't seen someone's unlock, it assumes they still need the cell and keeps it.
- **Shows a small panel** in the EnemyBar2 style: run timer (100 min), how many of the 20 pathos are unlocked, what's still locked (gold = you're holding the cell, red = you still need one), and a warning if your inventory is nearly full.

When you leave a Remnants zone:

- **Drops every cell automatically** so you're never blocked from re-entering. Cells in your satchel, sack or case are pulled into your inventory and dropped too. If you have cells in your Mog Safe, Storage or Locker, you get a warning, because those can only be reached in your Mog House.

Arrapago lockout:

- Arrapago Remnants can be entered once per day, resetting at 0:00 JST (10:00 AM Eastern Standard Time, 11:00 AM during daylight saving time; the countdown handles this automatically). Cellvage remembers when you entered and tells you how long until the reset when you arrive on Nyzul Isle (where its entrance is). `//cv status` shows it too.

## Install

1. Put the `Cellvage` folder in `Windower\addons\` (clone with GitHub Desktop so it updates easily).
2. In game: `//lua load cellvage`

## Commands

Use `//cv` (or `//cellvage`).

| Command | What it does |
|---|---|
| `//cv` | List commands |
| `//cv show` / `hide` | Panel on or off |
| `//cv autouse on\|off` | Use cells automatically (default on) |
| `//cv autolot on\|off` | Lot on cells you need (default on) |
| `//cv autopass on\|off` | Pass on cells you don't need (default on) |
| `//cv autodrop on\|off` | Drop all cells when you leave Remnants (default on) |
| `//cv autotrim on\|off` | Drop spare cells nobody here needs (default on) |
| `//cv drop` | Drop all cells right now |
| `//cv hold <cell>` / `unhold <cell>` | Never auto-use that cell (for example `//cv hold virga`) |
| `//cv cleared <cell>` / `need <cell>` | Fix the tracker by hand |
| `//cv reset` | Start a fresh run in this zone |
| `//cv status` | Show settings, what's still locked, and the Arrapago lockout |
| `//cv flags` | Debug: print the pathos bits from the game's job-info packet |
| `//cv pos <x> <y>` | Move the panel (you can also drag it) |

A `<cell>` can be the cell name (`incus`), the start of it (`inc`), or the label on the panel (`weapon`).

## The 20 cells

| Cell | Unlocks | Cell | Unlocks |
|---|---|---|---|
| Incus | Main/sub weapon | Humilus | Max HP |
| Undulatus | Ranged/ammo | Spissatus | Max MP |
| Castellanus | Head/neck | Pannus | STR |
| Cumulus | Body | Fractus | DEX |
| Radiatus | Hands | Congestus | VIT |
| Virga | Earrings/rings | Nimbus | AGI |
| Cirrocumulus | Back/waist | Velum | INT |
| Stratus | Legs/feet | Pileus | MND |
| Duplicatus | Subjob | Mediocris | CHR |
| Opacus | Job abilities/WS | Praecipitatio | Magic |

## Notes

- If you reload the addon or relog in the middle of a run, Cellvage picks up where it left off.
- If a cell is used three times with no unlock message, Cellvage stops auto-using it and tells you. Use `//cv cleared <cell>` or `//cv need <cell>` to fix it.
- Settings are saved per character in `data/settings.xml`.

## Planned

- Multibox support (your characters share what they need, lot for each other and hand off spare cells).
- Support for other players in your alliance (Cellvage already reads their unlock messages).

## License

MIT. See [LICENSE](LICENSE).
