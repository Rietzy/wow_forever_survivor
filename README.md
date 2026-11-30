# WoW Forever Survivor

A playable Vampire Survivors-style Warcraft survival mini-game AddOn built for **World of Warcraft Forever 1.60.1** (`## Interface: 16001`, `## AllowLoadGameType: standard, camelot`).

Defend Azeroth against escalating waves of Scourge, Twilight Cultists, and Burning Legion forces across a 5-minute survival gauntlet culminating in **Doomguard Commander Kaz'rogal** at Hyjal Summit.

---

## Installation

1. Copy the `WoWForeverSurvivor\` folder into your WoW Forever client AddOns directory:
   ```text
   <WoW Forever>\Interface\AddOns\WoWForeverSurvivor\
   ```
2. Verify that `WoWForeverSurvivor\WoWForeverSurvivor.toc` sits directly inside that folder alongside `Compat.lua`, `Data\`, `Core\`, `UI\`, and `Init.lua`.
3. Enable **WoW Forever Survivor** in the character-select AddOns menu and enter Azeroth.

---

## Opening & Slash Commands

- **Launcher Button**: Click the **WFS** launcher button anchored near the minimap (`WoWForeverSurvivorLauncherButton`) to open or close the game window.
- **Slash Commands**:
  - `/wfs` or `/survivor` — Toggle the main game window.
  - `/wfs show` / `/wfs hide` — Explicitly open or close the window.
  - `/wfs menu` — Open the window and return to Hero Select & Legacy Blessings.
  - `/wfs reset` — Reset window position to screen center and reopen.
  - `/wfs help` — Print slash command usage in chat.

---

## Controls & Client Safety

- **Movement (Keyboard Mode)**: `W` / `A` / `S` / `D` or `UP` / `DOWN` / `LEFT` / `RIGHT` arrow keys (diagonal movement is normalized).
- **Movement (Mouse-Follow Mode)**: Click the **Mode: Keys / Mouse** button in the top-right HUD (or Pause menu) to steer toward the cursor relative to the arena center.
- **Level-Up Draft**: Press `1`, `2`, or `3` (or click an upgrade card) during a Level-Up modal.
- **Stronghold Supply Chest**: Click **Claim Supply Chest** or press `SPACE` / `ENTER`.
- **Pause / Resume**: Press `ESCAPE` or click **Pause** during an active run (`ESCAPE` on Hero Select closes the window).
- **Window Dragging**: Drag the arena frame with Left-Click; position persists in `WoWForeverSurvivorDB`.
- **Chat & Combat Safety**: Active chat edit boxes (`ChatEdit_GetActiveWindow`) suppress game movement and hotkeys, `OnHide` clears held keys, and `SetPropagateKeyboardInput` is guarded against `InCombatLockdown()` so gameplay never causes `ADDON_ACTION_BLOCKED`.

---

## Heroes, Arsenal & Legacy System

### 6 Playable Azeroth & WoW Forever Heroes
1. **Kaelen Windshaper** (*Windshaper Skyborne - Zephras Isle*) — Starts with **Zephras Wind-Glaive**; *Tempest Surge* (+12% attack cadence).
2. **Sir Valerius the Forsworn** (*Undead Paladin - Ruins of Lordaeron*) — Starts with **Hallowed Consecration**; *Hallowed Bulwark* (+2 Armor, high HP).
3. **Baelor Stormhammer** (*Dwarf Shaman - Hall of Thanes*) — Starts with **Wildhammer Chain Lightning**; *Lightning Overload* (+10% storm damage, +15% area, +10% XP).
4. **Ranger Arden Holt** (*Human Survival Hunter - The Riverglades*) — Starts with **Twin-Fang Sweep**; *Lone Wolf Instinct* (+15% strike damage, wide pickup radius).
5. **Hexxer Zul'vok** (*Troll Warlock - Krol'dok Stronghold*) — Starts with **Wracking Shadow Bolt**; *Berserking Volley* (+1 bonus projectile).
6. **Arch-Sentinel Lyra** (*High Order Skyborne Druid - Mount Hyjal*) — Starts with **Ley-Ward Totems**; *Nordrassil Bloom* (0.80 HP/s regeneration, expanded ward area).

### 6 Base Weapons & 6 Evolutions
Reach **Rank 5** on a base weapon, collect its paired **Passive**, and open a **Stronghold Supply Chest** from an Elite or Mini-Boss to trigger its Evolution:
- **Twin-Fang Sweep** + *Blacksmith's Tempered Edge* -> **Krol'dok Vorpal Rend**
- **Wracking Shadow Bolt** + *Kirin Tor Spellbook* -> **Darkspear Hellfire Volley**
- **Ley-Ward Totems** + *Shen'dralas Ley-Resonator* -> **Nordrassil Sentinel Ring**
- **Hallowed Consecration** + *Silver Hand Breastplate* -> **Forsaken Reckoning Aura**
- **Wildhammer Chain Lightning** + *Aetherion Storm-Charm* -> **Aetherion Storm Overload**
- **Zephras Wind-Glaive** + *Windshaper Gale-Treads* -> **Zephras Typhoon Crescent**

### 6 Passives
*Blacksmith's Tempered Edge* (Might), *Kirin Tor Spellbook* (Cooldown), *Shen'dralas Ley-Resonator* (Area), *Silver Hand Breastplate* (Armor), *Aetherion Storm-Charm* (Pickup Magnet), and *Windshaper Gale-Treads* (Move Speed).

### Legacy System Meta-Shop (`WoWForeverSurvivorDB`)
Spend **Legacy Gold** earned during runs on 8 persistent blessings: *Forgemaster's Might*, *Banner of the Vanguard*, *Tempest Cadence*, *Pathfinder's Swiftness*, *Ley-Line Resonance*, *Azeroth Commerce Favor*, *Thane's Bulwark*, and *Nordrassil Second Wind*.

### Wave Schedule (0:00 - 5:00+)
- **0:00 - 2:30**: Escalating waves from Shattered Gale Wisps and Risen Lordaeron Footmen through Blackscale Whelplings, Runeguard Automatons, Syndicate Spellbinders, and Krol'dok Ogre Crushers (**Tel'daeor the Stormspeaker** elites arrive at `1:15` and `2:15`).
- **2:30**: Mini-Boss **Overlord Krol'dok the Impervious** arrives and drops a Stronghold Supply Chest.
- **3:00 - 5:00**: Krol'dok Ogre Crushers, Blackmaw Satyr Corruptors, and the `3:45` and `4:30` Stormspeaker elites (**Tel'daeor the Stormspeaker**) intensify.
- **5:00**: Final Boss **Doomguard Commander Kaz'rogal** spawns at Hyjal Summit; defeating him achieves **Victory**.

---

## Automated Verification

Run the Lua 5.1.5 verification suites from the repository root (`c:\AI\wow_forever_survivor`):

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File .\scripts\run_lua.ps1 -CheckSyntax
powershell -NoProfile -ExecutionPolicy Bypass -File .\scripts\run_lua.ps1 .\tests\unit\test_m1_foundations.lua
powershell -NoProfile -ExecutionPolicy Bypass -File .\scripts\run_lua.ps1 .\tests\unit\test_m2_simulation.lua
powershell -NoProfile -ExecutionPolicy Bypass -File .\scripts\run_lua.ps1 .\tests\unit\test_m3_ui_integration.lua
powershell -NoProfile -ExecutionPolicy Bypass -File .\scripts\run_lua.ps1 .\tests\e2e\run_e2e.lua --tier=all --verbose
```
