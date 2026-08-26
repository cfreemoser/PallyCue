# PallyCue

<img src="icon.png" alt="PallyCue" width="160" />

Minimal paladin blessing companion for **Steam Deck / ConsolePort**.

Silent when everyone is buffed. Flashes when someone loses a blessing. One large **Rebuff** button (and one keybind) casts the next missing or expiring buff.

Advanced mode speaks the PallyPower wire protocol (`PLPWR`), so it follows and edits raid blessing assignments — **no PallyPower installation required**, on your machine or anyone else's. PallyPower users see your assignments live; you see theirs.

## Install

1. Copy the `PallyCue` folder into `World of Warcraft/_classic_/Interface/AddOns/`
   (or `_classic_era_` / `_classic_tbc_`).
2. Restart the client and enable **PallyCue**.
3. Bind **PallyCue → Rebuff** to a Steam Deck paddle or ConsolePort extra.
   A bar macro also works: `/click PallyCueRebuff LeftButton 1` (do not type this in chat).

## Use

- Red / yellow cluster = something needs a buff. Press Rebuff (or tap the icon).
- Type `/pc` for setup. When **Hide if healthy** is on, the HUD disappears completely while buffs are up (in and out of combat). Rebuff still works from the keybind or `/click` macro. **Only in combat** hides seal rows and center-text alerts out of combat; fading blessings still show on the HUD.
- `/pallycue` or `/pc` opens setup. `/pc reset` recenters the frame. `/pc assign` opens the assignments menu (Advanced mode). `/pc status` prints mode and sync state.

## Modes

Set in `/pc` → **Mode**.

- **Simple** (default): your rules only. Rebuff follows the Melee / Caster / Tank / Healer blessings you set below. No addon traffic, nothing to configure.
- **Advanced**: the controller alternative to the PallyPower grid.
  - Rebuff follows the raid's blessing assignments: per-player overrides first, then your class-wide assignments, then your Simple-mode blessings as fallback for unassigned classes.
  - The **Assignments** menu (in `/pc`, or `/pc assign`) shows one paladin per page — a list, never a grid. Cycle a class row with A and the blessing is saved and broadcast. Read-only in combat, like PallyPower.
  - **Buff lead from the pad:** as party/raid leader (or with Free Assignment), switch pages with the Paladin row to edit *other* paladins' blessings. **Suggest assignments** runs a faithful port of PallyPower's AutoAssign — same blessing templates per paladin count, best-rank paladin per blessing, plus aura distribution (Devotion → Concentration → Retribution → resist auras) — and broadcasts the whole plan.
  - **Aura assignments are cued too:** when the raid assigns you an aura, PallyCue watches that specific aura instead of your last-seen one.
  - Works standalone: assignments persist in PallyCue's own saved variables. When PallyPower users are in the group, state syncs both ways over the `PLPWR` addon channel (the PallyPower family's protocol, original and forks alike). PallyPower is never a dependency — if it happens to be installed next to PallyCue, both stay consistent.
  - Assigning blessings to *other* paladins requires party/raid leadership or their Free Assignment setting, exactly like PallyPower.

## Defaults

- Melee → Blessing of Might
- Casters → Blessing of Wisdom
- Tanks (role, main tank, or Righteous Fury) → Blessing of Kings
- Healers (healer role, or Priest class) → Blessing of Wisdom
- Watches your own Righteous Fury, last-seen Aura, and last-seen Seal
- Self-buff warning at 5s remaining (cycle 0 / 5 / 10 / 15 / 20 / 30 in setup; 0 = missing only)
- Optional tank aggro alert (off by default): if you are tanking, warns when a non-tank group member has aggro and keeps that event on the HUD until it drops
- **Watch target** (on by default): include a friendly target, focus, or mouseover who is not in your group. Uses a single blessing, not Greater. If nobody is selected, Rebuff applies that blessing to you. Group members who actually need a buff stay first.
- **Show HUD** is off by default (macro-only). Turn it on in `/pc` if you want the on-screen button.

Vanilla / TBC / Wrath Classic. Paladin only.

## CurseForge packaging

Releases are built by [CurseForge automatic packaging](https://support.curseforge.com/support/solutions/articles/9000197281-automatic-packaging) from this repo.

1. Create the project on CurseForge if it does not exist yet.
2. Generate an API token at [curseforge.com/account/api-tokens](https://www.curseforge.com/account/api-tokens).
3. In GitHub: **Settings → Webhooks → Add webhook**.
   - Payload URL: `https://www.curseforge.com/api/projects/{projectID}/package?token={token}`
   - Content type: `application/json`
   - Events: **Just the `push` event**
4. Publish by pushing a git tag:
   - `1.0.1` → release
   - `1.0.1-beta` → beta
   - `1.0.1-alpha` → alpha

`{projectID}` is the numeric ID in **About This Project** on the CurseForge overview. Untagged commits package as alpha only if the project is set to package every commit.

The packaged zip uses `@project-version@` from the tag (see `.pkgmeta`).

## Testing

Two gates run on every push and pull request (`.github/workflows/ci.yml`):

1. **luacheck** — static check for typo'd WoW APIs and unused/undefined globals. Config is `.luacheckrc`.
2. **busted** — headless Lua 5.1 tests that load the real `PallyCue.lua` against a fake WoW API (`.tests/wow_api.lua`). Specs cover PLPWR parsing, rebuff target selection, and the AutoAssign port.

```bash
luarocks install luacheck busted
luacheck PallyCue.lua
busted -v
```

Without busted installed, `lua .tests/run.lua` runs the same specs with a tiny compatible runner.

Tests live in `.tests/` so CurseForge packaging never ships them.

## License

[MIT](LICENSE)
