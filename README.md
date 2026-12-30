> [!CAUTION]
> # 🛑 DO NOT CONTACT ME IN GAME ABOUT THIRD-PARTY CONTENT OR ADD-ONS 🛑
> **This means no tells, no party chat, no linkshell chat. Do not bring it up in game at all.**

# Cellvage

A Windower 4 addon that manages your cells in **Salvage I** (the original cell-based Remnants: Zhayolm, Arrapago, Bhaflau and Silver Sea).

By Linktri @ Asura.

## What it does

Inside a Remnants zone:

- **Tracks your pathos.** Cellvage reads exactly which slots and stats are still restricted from the game's own data, plus the `<restriction> removed for <you>` chat lines and your pathos status icons.
- **Uses cells for you.** When a cell you still need is in your inventory, Cellvage uses it. It waits if you're asleep, paralyzed, stunned, petrified, terrorized, charmed, muddled, or in the middle of an action.
- **Lots and passes** (only with 2+ real players in your party or alliance; solo, cells come straight to you). When a cell drops into the treasure pool, it lots if you still need that cell and don't already have one. Otherwise it passes, leaving it for players who need it.
- **Drops spare cells.** Once your restriction for a cell is removed, extra copies of that cell are dropped from your inventory. In a party or alliance, a spare is only dropped once every real player in the zone has that restriction removed too (Cellvage reads their unlock lines). If it hasn't seen someone's unlock, it assumes they still need the cell and keeps it.
- **Shows a small panel** in the EnemyBar2 style: run timer (100 min), how many of the 20 pathos are unlocked, what's still locked with the cell that unlocks it (for example `Weapon  Incus`; gold = you're holding that cell, red = you still need one), and a warning if your inventory is nearly full.

When you leave a Remnants zone:

- **Drops every cell automatically** so you're never blocked from re-entering. Cells in your satchel, sack or case are pulled into your inventory and dropped too. If you have cells in your Mog Safe, Storage or Locker, you get a warning, because those can only be reached in your Mog House.

Arrapago lockout:

- Arrapago Remnants can be entered once per day, resetting at 0:00 JST (10:00 AM Eastern Standard Time, 11:00 AM during daylight saving time; the countdown handles this automatically). Cellvage remembers when you entered and tells you how long until the reset when you arrive on Nyzul Isle (where its entrance is). `//cv status` shows it too.

## Multibox

Load Cellvage on every character. They talk to each other automatically (Windower IPC, same PC), and:

- **Share their state.** Each box knows what your other boxes have unlocked and which cells they're holding. The panel lists everyone in the zone: your boxes show an exact count (`Judgespedd 12/20`), other players show how many unlocks Cellvage has seen (`Kaius 3 seen`).
- **Lot as a team.** For each cell in the pool, exactly one box lots: the one that needs it and isn't holding one (the first name alphabetically if several do). The rest pass. If none of your boxes need it, they all pass so other players can have it.
- **Hand off spare cells.** If a box is holding a cell it no longer needs and another box needs it, the two trade it automatically once they're within 5 yalms and both idle. The panel tells you to move closer if they're too far apart.
- **Only drop real spares.** A spare is only dropped once every player in the zone has that restriction removed.

### Job priority

Some cells matter more to some jobs. When your boxes decide who lots on a cell or who gets a hand-off, a box whose job has that cell as **core** goes first (ties go alphabetically):

| Cell | Core for |
|---|---|
| Praecipitatio (Magic) | WHM BLM RDM PLD DRK BRD SMN BLU SCH GEO RUN NIN |
| Spissatus (Max MP) | WHM BLM RDM PLD DRK BRD SMN BLU SCH GEO RUN |
| Undulatus (Ranged) | RNG COR THF |
| Pannus (STR), Fractus (DEX) | WAR MNK THF PLD DRK BST RNG SAM NIN DRG BLU COR PUP DNC RUN |
| Congestus (VIT) | PLD RUN WAR MNK |
| Nimbus (AGI) | THF RNG COR NIN DNC |
| Velum (INT) | BLM RDM SCH GEO BLU DRK |
| Pileus (MND) | WHM RDM SCH GEO PLD RUN |
| Mediocris (CHR) | BRD BST DNC |
| Everything else | every job |

**No pathos is ever left on when it could be removed.** A box only holds back a cell when another of your boxes has it as core, still needs it and isn't holding one, and then it trades the cell over. If that hasn't happened within 2 minutes, or there are 10 minutes or less left in the run, it uses the cell itself. Solo, every cell is used right away.

Trade safety: a box only accepts a trade it was told to expect by your other box, and only confirms if the item offered is that exact cell. Anything else is cancelled, and a trade that doesn't finish within 20 seconds is cancelled. Trades with anyone else are left alone for you to handle. Turn hand-offs off with `//cv autotrade off`.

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
| `//cv autotrade on\|off` | Hand spare cells to your other boxes that need them (default on) |
| `//cv drop` | Drop all cells right now |
| `//cv hold <cell>` / `unhold <cell>` | Never auto-use that cell (for example `//cv hold virga`) |
| `//cv cleared <cell>` / `need <cell>` | Fix the tracker by hand |
| `//cv reset` | Start a fresh run in this zone |
| `//cv status` | Show settings, what's still locked, the Arrapago lockout, and which boxes it can hear |
| `//cv flags` | Debug: print the raw pathos bits from the game |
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

## License

MIT. See [LICENSE](LICENSE).
