# Research: PallyCue blessing assignments ↔ PallyPower-Improved-3.3.5

Date: 2026-08-23 · Repo analyzed: https://github.com/NoM0Re/PallyPower-Improved-3.3.5 (v3.2.21, commit d8f7a78)

## Verdict

**Yes — fully feasible, and cheap.** PallyCue's internal blessing IDs already match
PallyPower's exactly, and PallyPower-Improved exposes its assignments through two
channels that PallyCue can consume **read-only, without modifying PallyPower at all**:

1. Global `SavedVariables` tables (when PallyPower is installed on the same client).
2. The `PLPWR` addon-message protocol (works even if only the raid leader runs PallyPower).

## Findings

### 1. The fork

The NoM0Re fork is stock PallyPower v3.2.21 (Ace2) for the **3.3.5a client**, plus
cosmetic options and — most importantly — **realm-based flavor detection** so the same
addon works on Vanilla/TBC/WotLK private servers:

```lua
-- PallyPower.lua:31-38
if (time() < time{year=2025,...} and (GetRealmName()=="Onyxia" or ...) and GetExpansionLevel()==1)
   or GetRealmName()=="Kezan" or ... then
    flavor = "TBC"
else
    flavor = "Wrath"
end
```

Assignment storage (PallyPower.lua:17-29), keyed by flavor:

| Global | Shape | Meaning |
|---|---|---|
| `PallyPower_Assignments[flavor][paladin][classID]` | blessingID | Greater-blessing assignment per class |
| `PallyPower_NormalAssignments[flavor][paladin][classID][targetName]` | blessingID | Per-player normal-blessing override |
| `PallyPower_AuraAssignments[flavor][paladin]` | auraID | Assigned aura |

Resolution rule (`GetSpellID`, PallyPower.lua:2504-2520): per-player normal override
first, else the class-wide greater assignment; `0` = unassigned.

### 2. IDs line up 1:1 — zero mapping work

Class IDs (Wrath, PallyPowerValues.lua:108-155): `1 WARRIOR, 2 ROGUE, 3 PRIEST, 4 DRUID,
5 PALADIN, 6 HUNTER, 7 MAGE, 8 WARLOCK, 9 SHAMAN, 10 DEATHKNIGHT, 11 PET`
(Vanilla: PET=9, no Shaman/DK; TBC: PET=10).

Blessing IDs are **identical** to PallyCue's `blessingNames` indices (PallyCue.lua:199-255):

| ID | Wrath | Vanilla/TBC |
|---|---|---|
| 1 | Wisdom (19742) | Wisdom (19742) |
| 2 | Might (19740) | Might (19740) |
| 3 | Kings (20217) | Kings (20217) |
| 4 | Sanctuary (20911) | Salvation (1038) |
| 5 | — | Light (19977) |
| 6 | — | Sanctuary (20911) |

PallyCue's `FindBlessing` already accepts normal *and* greater spell names for one ID,
so consuming either assignment type works with the existing aura scan.

### 3. Sync protocol (`PLPWR`)

`SendAddonMessage("PLPWR", msg, PARTY|RAID|BATTLEGROUND)` (PallyPower.lua:1026-1040,
Values:4). Messages (`ParseMessage`, PallyPower.lua:1169-1287):

| Message | Payload | Effect |
|---|---|---|
| `REQ` | — | every paladin replies with its own state |
| `SELF` | `<rank/talent 2×N chars>@<assignments, 1 char/class>` | sender's greater assignments ('n'=0) |
| `ASSIGN` | `<paladin> <classID> <blessingID>` | one class assignment |
| `MASSIGN` | `<paladin> <blessingID>` | all classes |
| `NASSIGN` | `<paladin> <classID> <target> <blessingID>[@… ×5]` | normal overrides |
| `CLEAR` | — | raid leader clears everything |
| `SYMCOUNT` / `FREEASSIGN` / `ASELF` / `AASSIGN` | symbols / free-assign flag / aura rank+assign | bookkeeping, auras |

Assignment edits are broadcast the moment the leader makes them; joining mid-raid is
covered by sending `REQ` (PallyPower throttles REQ to 1/sender/15s — harmless).

### 4. Integration design (both layers, ~120-180 lines in PallyCue.lua)

**Layer A — direct global read.** All four PallyCue TOCs already declare
`OptionalDeps: …, PallyPower`, guaranteeing PallyPower loads first; by the time
PallyCue's `ADDON_LOADED` fires, the assignment globals are populated. The fork's
`flavor` local is not readable, so scan the three flavor subtables and use the one that
has an entry for the player name (only the active flavor is populated at runtime;
SavedVariables persist all three across sessions).

**Layer B — `PLPWR` mirror.** `RegisterAddonMessagePrefix("PLPWR")`, register
`CHAT_MSG_ADDON`, parse `SELF/ASSIGN/MASSIGN/NASSIGN/CLEAR` into a local mirror, and
send one `REQ` on the ungrouped→grouped transition when PallyPower is not installed
locally. This yields full assignment awareness with **PallyPower not installed at all**
on the PallyCue user's client — only the buff leader needs it.

**Hook point** — `BlessingIdFor(class, unit)` (PallyCue.lua:303):

```
1. ppNormal[myName][classID][unitName]  (if > 0)
2. ppGreater[myName][classID]           (if > 0)
3. existing tank/melee/caster heuristic (fallback for unassigned)
```

Plus: a `/pc` toggle "Use PallyPower assignments" (default on) with a status line
(PallyPower detected / n assignments synced), and `QueueScan()` after each parsed
message so the HUD reacts immediately.

### 5. Running PallyCue itself on a 3.3.5a client

PallyCue currently targets official Classic clients (TOCs 11509/20506/30403). To run on
the 3.3.5a client where the fork lives, a handful of APIs need shims:

| API in PallyCue | Status on 3.3.5a | Fix |
|---|---|---|
| `IsInRaid`/`IsInGroup`/`GetNumGroupMembers` (536-537, 816) | absent (5.x) | shim via `GetNumRaidMembers()`/`GetNumPartyMembers()` |
| `C_Timer.After`/`NewTicker` (1280, ~1845) | absent (6.x) | OnUpdate-based shim |
| `WOW_PROJECT_ID` (11-13) | nil → **all three flavor flags evaluate true** (nil==nil); Wrath spell tables win, but warn timers take Vanilla values (180/60 instead of 300/120) | detect via `select(4, GetBuildInfo()) == 30300` |
| `EventUtil.ContinueOnAddOnLoaded` (1600) | only reached when ConsolePort is loaded | guard with `EventUtil and EventUtil.ContinueOnAddOnLoaded` |
| — | — | add `PallyCue_335.toc` with `## Interface: 30300` |

Everything else (GetSpellInfo, UnitAura, IsSpellInRange, GetPartyAssignment,
RAID_CLASS_COLORS, secure buttons, addon channels) exists on 3.3.5a. Note the
LibClassicDurations branch is safely nil-guarded already.

### 6. Caveats

- **Pets**: PallyPower classifies pets as class `PET` (ID 11) and, with smartpets,
  remaps hunter pets→WARRIOR, DK ghoul→ROGUE, imp→WARLOCK, etc. (UpdateRoster,
  PallyPower.lua:1387-1407). PallyCue's `watchPets` defaults to false; if enabled,
  mirror this mapping so cues match the grid.
- **Authority checks**: the mirror trusts incoming messages (PallyPower validates
  leader/officer/freeassign for its own state; a forged message could only mis-cue,
  not force casts). Optionally replicate the check for `ASSIGN`/`CLEAR`.
- **Names are bare** (no realm suffix) — fine on 3.3.5 private servers.
- No conflict with PallyPower's autobuff: PallyCue stays passive; worst case is a
  redundant cast by the player.
- `PallyPower_AuraAssignments` could later drive the aura watch ("assigned aura not
  active") — optional extension, same tables/protocol (`ASELF`/`AASSIGN`).

## Recommendation

Implement Layer A + B (seed from globals, keep live via `PLPWR`, fall back to the
current heuristic for unassigned classes). No changes to PallyPower-Improved required.
If playing on a 3.3.5a client, add the small shim set + 30300 TOC from section 5.
