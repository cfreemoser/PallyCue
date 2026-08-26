--[[
	PallyCue — glanceable paladin blessing reminder + one-button rebuff
	Designed for Steam Deck / ConsolePort. No assignment grid, no mouse-wheel.
]]

PallyCue = PallyCue or {}

local addon = PallyCue
local DB

local isVanilla = (_G.WOW_PROJECT_ID == _G.WOW_PROJECT_CLASSIC)
local isTBC = (_G.WOW_PROJECT_ID == _G.WOW_PROJECT_BURNING_CRUSADE_CLASSIC)
local isWrath = (_G.WOW_PROJECT_ID == _G.WOW_PROJECT_WRATH_CLASSIC)

local UnitAura = UnitAura
do
	local lcd = LibStub and LibStub("LibClassicDurations", true)
	if lcd and isVanilla then
		lcd:Register("PallyCue")
		UnitAura = lcd.UnitAuraWrapper or UnitAura
	end
end

BINDING_HEADER_PALLYCUE = "PallyCue"
BINDING_NAME_PALLYCUE_REBUFF = "Rebuff"

local SYMBOLS = 21177
local MAX_ROWS = 5
local SCAN_DELAY = 0.5
local ALERT_COOLDOWN = 8
local ZONE_SUPPRESS = 5

local GREATER_WARN = (isVanilla and 180) or 300
local NORMAL_WARN = (isVanilla and 60) or 120
local SELF_WARN_STEPS = { 0, 5, 10, 15, 20, 30 }

local MELEE = {
	WARRIOR = true,
	ROGUE = true,
	HUNTER = true,
	DEATHKNIGHT = true,
	PALADIN = true,
}
local CASTER = {
	PRIEST = true,
	MAGE = true,
	WARLOCK = true,
	DRUID = true,
	SHAMAN = true,
}

-- PallyPower-family wire format: numeric class IDs per expansion flavor.
-- Blessing IDs need no mapping — ours match the wire 1:1.
local PP_CLASS_WRATH = {
	WARRIOR = 1, ROGUE = 2, PRIEST = 3, DRUID = 4, PALADIN = 5, HUNTER = 6,
	MAGE = 7, WARLOCK = 8, SHAMAN = 9, DEATHKNIGHT = 10, PET = 11,
}
local PP_CLASS_TBC = {
	WARRIOR = 1, ROGUE = 2, PRIEST = 3, DRUID = 4, PALADIN = 5, HUNTER = 6,
	MAGE = 7, WARLOCK = 8, SHAMAN = 9, PET = 10,
}
local PP_CLASS_VANILLA = {
	WARRIOR = 1, ROGUE = 2, PRIEST = 3, DRUID = 4, PALADIN = 5, HUNTER = 6,
	MAGE = 7, WARLOCK = 8, PET = 9,
}
-- Realms where 3.3.5a clients play a TBC-flavor world (PallyPower-Improved
-- flavor detection); everywhere else a 3.3.5a client is Wrath-flavored.
local PP_TBC_REALMS = { ["Kezan"] = true, ["Menethil"] = true, ["Gurubashi"] = true }

local function PPClassTable()
	if isVanilla and not isWrath then
		return PP_CLASS_VANILLA
	end
	if isTBC and not isWrath then
		return PP_CLASS_TBC
	end
	if PP_TBC_REALMS[GetRealmName and GetRealmName() or ""] then
		return PP_CLASS_TBC
	end
	return PP_CLASS_WRATH
end

local function PPFlavorGuess()
	if isVanilla and not isWrath then
		return "Vanilla"
	end
	if isTBC and not isWrath then
		return "TBC"
	end
	if PP_TBC_REALMS[GetRealmName and GetRealmName() or ""] then
		return "TBC"
	end
	return "Wrath"
end

local COLORS = {
	missing = {1.0, 0.18, 0.14},
	expiring = {1.0, 0.84, 0.18},
	range = {0.30, 0.55, 1.0},
	dead = {0.55, 0.55, 0.55},
	wait = {1.0, 0.55, 0.15},
	aggro = {1.0, 0.38, 0.08},
	ok = {0.10, 0.75, 0.20},
}

local defaults = {
	melee = 2,
	caster = 1,
	tank = 3,
	healer = 1,
	mode = "simple",
	assign = {},
	watchRF = true,
	selfWarn = 5,
	watchPets = false,
	watchOutsiders = true,
	showHud = false,
	showSolo = true,
	sound = true,
	centerText = true,
	combatOnly = true,
	hideHealthy = true,
	tankAggro = false,
	locked = false,
	point = "CENTER",
	relPoint = "CENTER",
	x = 180,
	y = -40,
	scale = 1.1,
}

local blessingNames = {}
local greaterNames = {}
local blessingIcons = {}
local normalRanks = {}
local greaterRanks = {}
local auraNames = {}
local sealNames = {}
local rfName
local rfIcon = "Interface\\Icons\\Spell_Holy_SealOfFury"

local roster = {}
local partyUnits = { "player" }
local raidUnits = {}
local scanQueued
local zoneAt = 0
local lastAlert = {}
local lastSeal
local lastAura
local armed = {}
local lastRcUnit         -- last raid cursor unit we armed for
local rcHooked           -- raid cursor attribute hook installed
local listRows = {}
local setupControls = {}
local enabled

-- Advanced-mode assignment sync (PLPWR wire, PallyPower-compatible)
local myName
local ppMirror = {}   -- [paladinName] = { [classID] = blessingID } live state
local ppNormal = {}   -- [paladinName] = { [classID] = { [targetName] = blessingID } }
local ppSkills = {}   -- [paladinName] = { [blessingID] = { rank, talent } }
local ppAuraSkills = {} -- [paladinName] = { [auraID] = { rank, talent } }
local ppAura = {}     -- [paladinName] = auraID
local ppPeers = {}    -- [paladinName] = true once heard over the wire
local ppFree = {}     -- [paladinName] = freeassign flag
local ppFlavorActive  -- SavedVariables flavor key of a local PallyPower, if any
local lastGrouped = false

local function CopyDefaults(src, dst)
	dst = dst or {}
	for k, v in pairs(src) do
		if type(v) == "table" then
			dst[k] = CopyDefaults(v, dst[k])
		elseif dst[k] == nil then
			dst[k] = v
		end
	end
	return dst
end

local function SpellName(id)
	return GetSpellInfo(id)
end

local function Known(id)
	return id and IsSpellKnown(id)
end

local function HasSymbols()
	return (GetItemCount(SYMBOLS) or 0) > 0
end

local function SelfWarn()
	local n = DB and DB.selfWarn
	if type(n) ~= "number" or n < 0 then
		return 5
	end
	return n
end

local function InRange(spell, unit)
	if not spell or not unit or unit == "player" then
		return true
	end
	local r = IsSpellInRange(spell, unit)
	return r == 1 or r == true
end

local function HasRighteousFury(unit)
	if not rfName or not unit then
		return false
	end
	local i = 1
	while true do
		local name = UnitAura(unit, i, "HELPFUL")
		if not name then
			break
		end
		if name == rfName then
			return true
		end
		i = i + 1
	end
	return false
end

local function IsTank(unit)
	if UnitGroupRolesAssigned then
		local role = UnitGroupRolesAssigned(unit)
		if role == "TANK" then
			return true
		end
	end
	if GetPartyAssignment and GetPartyAssignment("MAINTANK", unit) then
		return true
	end
	-- Paladin tanks often have no formal role; Righteous Fury is the signal.
	return HasRighteousFury(unit)
end

local function IsHealer(unit, class)
	if unit and UnitGroupRolesAssigned then
		local role = UnitGroupRolesAssigned(unit)
		if role == "HEALER" then
			return true
		end
	end
	-- Hybrid healing specs can't be detected without inspecting talents;
	-- the role API and the Priest class are the reliable signals, and
	-- precise per-class answers come from assignments in advanced mode.
	return class == "PRIEST"
end

local function FormatTime(remain)
	if not remain or remain < 0 then
		return ""
	end
	remain = math.floor(remain)
	if remain >= 60 then
		return string.format("%d:%02d", math.floor(remain / 60), remain % 60)
	end
	return string.format("%ds", remain)
end

local function ClassColor(class)
	local c = RAID_CLASS_COLORS and RAID_CLASS_COLORS[class]
	if c then
		return string.format("|cff%02x%02x%02x", c.r * 255, c.g * 255, c.b * 255)
	end
	return "|cffffffff"
end

function addon.InitSpells()
	if isWrath then
		blessingNames = {
			[1] = SpellName(19742),
			[2] = SpellName(19740),
			[3] = SpellName(20217),
			[4] = SpellName(20911),
		}
		greaterNames = {
			[1] = SpellName(25894),
			[2] = SpellName(25782),
			[3] = SpellName(25898),
			[4] = SpellName(25899),
		}
		blessingIcons = {
			[1] = "Interface\\Icons\\Spell_Holy_SealOfWisdom",
			[2] = "Interface\\Icons\\Spell_Holy_FistOfJustice",
			[3] = "Interface\\Icons\\Spell_Magic_MageArmor",
			[4] = "Interface\\Icons\\Spell_Nature_LightningShield",
		}
		normalRanks = {
			[1] = {{67, 48936}, {61, 48935}, {55, 27142}, {50, 25290}, {44, 19854}, {34, 19853}, {24, 19852}, {14, 19850}, {4, 19742}},
			[2] = {{69, 48932}, {63, 48931}, {60, 27140}, {50, 25291}, {42, 19838}, {32, 19837}, {22, 19836}, {12, 19835}, {4, 19834}, {0, 19740}},
			[3] = {{10, 20217}},
			[4] = {{20, 20911}},
		}
		greaterRanks = {
			[1] = {{67, 48938}, {61, 48937}, {55, 27143}, {50, 25918}, {44, 25894}},
			[2] = {{69, 48934}, {63, 48933}, {60, 27141}, {50, 25916}, {42, 25782}},
			[3] = {{50, 25898}},
			[4] = {{50, 25899}},
		}
		auraNames = {
			SpellName(465), SpellName(7294), SpellName(19746), SpellName(19876),
			SpellName(19888), SpellName(19891), SpellName(32223),
		}
		sealNames = {
			SpellName(20164), SpellName(20165), SpellName(20166), SpellName(21084),
			SpellName(20375), SpellName(31801), SpellName(31892), SpellName(348700), SpellName(348704),
		}
	else
		blessingNames = {
			[1] = SpellName(19742),
			[2] = SpellName(19740),
			[3] = SpellName(20217),
			[4] = SpellName(1038),
			[5] = SpellName(19977),
			[6] = SpellName(20911),
		}
		greaterNames = {
			[1] = SpellName(25894),
			[2] = SpellName(25782),
			[3] = SpellName(25898),
			[4] = SpellName(25895),
			[5] = SpellName(25890),
			[6] = SpellName(25899),
		}
		blessingIcons = {
			[1] = "Interface\\Icons\\Spell_Holy_SealOfWisdom",
			[2] = "Interface\\Icons\\Spell_Holy_FistOfJustice",
			[3] = "Interface\\Icons\\Spell_Magic_MageArmor",
			[4] = "Interface\\Icons\\Spell_Holy_SealOfSalvation",
			[5] = "Interface\\Icons\\Spell_Holy_PrayerOfHealing02",
			[6] = "Interface\\Icons\\Spell_Nature_LightningShield",
		}
		normalRanks = {
			[1] = {{55, 27142}, {50, 25290}, {44, 19854}, {34, 19853}, {24, 19852}, {14, 19850}, {4, 19742}},
			[2] = {{60, 27140}, {50, 25291}, {42, 19838}, {32, 19837}, {22, 19836}, {12, 19835}, {4, 19834}, {0, 19740}},
			[3] = {{10, 20217}},
			[4] = {{16, 1038}},
			[5] = {{59, 27144}, {50, 19979}, {40, 19978}, {30, 19977}},
			[6] = {{60, 27168}, {50, 20914}, {40, 20913}, {30, 20912}, {20, 20911}},
		}
		greaterRanks = {
			[1] = {{55, 27143}, {50, 25918}, {44, 25894}},
			[2] = {{60, 27141}, {50, 25916}, {42, 25782}},
			[3] = {{50, 25898}},
			[4] = {{50, 25895}},
			[5] = {{59, 27145}, {50, 25890}},
			[6] = {{60, 27169}, {50, 25899}},
		}
		auraNames = {
			SpellName(465), SpellName(7294), SpellName(19746), SpellName(19876),
			SpellName(19888), SpellName(19891), SpellName(20218), SpellName(32223),
		}
		sealNames = {
			SpellName(20164), SpellName(20165), SpellName(20166), SpellName(21084),
			SpellName(21082), SpellName(20375), SpellName(31801), SpellName(31892),
			SpellName(348700), SpellName(348704),
		}
	end
	rfName = SpellName(25780)

	for i = 1, MAX_PARTY_MEMBERS do
		partyUnits[#partyUnits + 1] = "party" .. i
		partyUnits[#partyUnits + 1] = "partypet" .. i
	end
	partyUnits[#partyUnits + 1] = "pet"
	for i = 1, MAX_RAID_MEMBERS do
		raidUnits[#raidUnits + 1] = "raid" .. i
		raidUnits[#raidUnits + 1] = "raidpet" .. i
	end
end

local function PPClassIDFor(class, isPet)
	local tbl = PPClassTable()
	if isPet then
		-- Pets read as their owner-derived class on some clients and as
		-- "PET" on others; both map cleanly onto the wire table.
		return tbl[class] or tbl.PET
	end
	return tbl[class]
end

-- Advanced mode: assignments first (normal override, then class-wide),
-- then the simple-mode category heuristics as fallback for anything the
-- raid did not assign.
local function BlessingIdFor(class, unit, isPet)
	if DB.mode == "advanced" and myName then
		local classID = PPClassIDFor(class, isPet)
		if classID then
			local normal = ppNormal[myName] and ppNormal[myName][classID]
			if normal and unit then
				local id = normal[GetUnitName(unit, false)]
				if id and id > 0 and blessingNames[id] then
					return id
				end
			end
			local mine = ppMirror[myName]
			if mine then
				local id = mine[classID]
				if id and id > 0 and blessingNames[id] then
					return id
				end
			end
		end
	end
	if IsTank(unit) and DB.tank and blessingNames[DB.tank] then
		return DB.tank
	end
	if IsHealer(unit, class) and DB.healer and blessingNames[DB.healer] then
		return DB.healer
	end
	if MELEE[class] then
		return DB.melee
	end
	if CASTER[class] then
		return DB.caster
	end
	return DB.melee
end

local function NameSet(id)
	local set = {}
	if blessingNames[id] then
		set[blessingNames[id]] = true
	end
	if greaterNames[id] then
		set[greaterNames[id]] = true
	end
	return set
end

local function AsLookup(names)
	if not names then
		return nil
	end
	if names[1] then
		local lookup = {}
		for _, n in ipairs(names) do
			if n then
				lookup[n] = true
			end
		end
		return lookup
	end
	return names
end

local function FindAura(unit, names)
	local lookup = AsLookup(names)
	if not lookup then
		return nil
	end
	local i = 1
	while true do
		local name, _, _, _, duration, expiration = UnitAura(unit, i, "HELPFUL")
		if not name then
			break
		end
		if lookup[name] then
			local remain
			if expiration and expiration > 0 then
				remain = expiration - GetTime()
			end
			return name, remain, duration
		end
		i = i + 1
	end
	return nil
end

local function SpellIcon(spell)
	if not spell then
		return "Interface\\Icons\\INV_Misc_QuestionMark"
	end
	local _, _, icon = GetSpellInfo(spell)
	return icon or "Interface\\Icons\\INV_Misc_QuestionMark"
end

local function FindBlessing(unit, id)
	local set = NameSet(id)
	local i = 1
	while true do
		local name, _, icon, _, duration, expiration = UnitAura(unit, i, "HELPFUL")
		if not name then
			break
		end
		if set[name] then
			local remain
			if expiration and expiration > 0 then
				remain = expiration - GetTime()
			end
			local isGreater = greaterNames[id] and name == greaterNames[id]
			return name, remain, duration, isGreater, icon
		end
		i = i + 1
	end
	return nil
end

local function BestSpell(id, unit, wantGreater)
	if not id or not blessingNames[id] then
		return nil
	end
	local level = UnitLevel(unit) or 1
	if wantGreater and greaterRanks[id] and level >= 50 and HasSymbols() then
		for _, row in ipairs(greaterRanks[id]) do
			if level >= row[1] and Known(row[2]) then
				return SpellName(row[2]), true
			end
		end
	end
	if normalRanks[id] then
		for _, row in ipairs(normalRanks[id]) do
			if level >= row[1] and Known(row[2]) then
				return SpellName(row[2]), false
			end
		end
	end
	return blessingNames[id], false
end

local function FirstKnownBlessing(unit)
	unit = unit or "player"
	local level = UnitLevel(unit) or 1
	local ids = {}
	for id in pairs(blessingNames) do
		ids[#ids + 1] = id
	end
	table.sort(ids)
	for _, id in ipairs(ids) do
		if normalRanks[id] then
			for _, row in ipairs(normalRanks[id]) do
				if level >= row[1] and Known(row[2]) then
					return id, SpellName(row[2])
				end
			end
		end
	end
	local _, class = UnitClass(unit)
	local id = BlessingIdFor(class, unit)
	return id, blessingNames[id]
end

local function SkipPetNPC(unit)
	local guid = UnitGUID(unit)
	if not guid then
		return false
	end
	local unitType, _, _, _, _, npcId = strsplit("-", guid)
	if unitType ~= "Pet" and (npcId == "510" or npcId == "19668" or npcId == "1863" or npcId == "26125" or npcId == "185317") then
		return true
	end
	local i = 1
	while true do
		local _, _, _, _, _, _, _, _, _, spellId = UnitAura(unit, i, "HELPFUL")
		if not spellId then
			break
		end
		if spellId == 4511 then
			return true
		end
		i = i + 1
	end
	return false
end

local function RosterHasGUID(guid)
	if not guid then
		return false
	end
	for _, entry in ipairs(roster) do
		if UnitGUID(entry.unit) == guid then
			return true
		end
	end
	return false
end

local function IsSelectUnit(unit)
	return unit == "target" or unit == "focus" or unit == "mouseover"
end

local function CanBless(unit)
	if not unit or not UnitExists(unit) or UnitIsDeadOrGhost(unit) then
		return false
	end
	if UnitCanAttack("player", unit) then
		return false
	end
	if UnitCanAssist then
		return UnitCanAssist("player", unit) and true or false
	end
	return UnitIsFriend("player", unit) and true or false
end

local function IsFriendlyPlayer(unit)
	return CanBless(unit) and UnitIsPlayer(unit)
end

local function SelectedBlessUnit()
	if DB.watchOutsiders then
		local candidates = { "mouseover", "target", "focus", "softfriend" }
		for _, unit in ipairs(candidates) do
			if CanBless(unit) and not UnitIsUnit(unit, "player") then
				return unit
			end
		end
	end
	return "player"
end

local function TryAddOutsider(unit)
	if not IsFriendlyPlayer(unit) then
		return
	end
	if UnitIsUnit(unit, "player") then
		return
	end
	if (UnitInParty and UnitInParty(unit)) or (UnitInRaid and UnitInRaid(unit)) then
		return
	end
	local guid = UnitGUID(unit)
	if RosterHasGUID(guid) then
		return
	end
	local _, class = UnitClass(unit)
	if not class then
		return
	end
	roster[#roster + 1] = {
		unit = unit,
		name = GetUnitName(unit, false) or unit,
		class = class,
		pet = false,
		outsider = true,
	}
end

function addon.BuildRoster()
	wipe(roster)
	local units = IsInRaid() and raidUnits or partyUnits
	local grouped = IsInGroup and IsInGroup() or (GetNumGroupMembers() > 0)
	if not grouped and not DB.showSolo and not DB.watchOutsiders then
		return
	end
	for _, unit in ipairs(units) do
		if UnitExists(unit) then
			local isPet = unit:find("pet")
			if (not isPet or DB.watchPets) and not (isPet and SkipPetNPC(unit)) then
				local _, class = UnitClass(unit)
				if class then
					roster[#roster + 1] = {
						unit = unit,
						name = GetUnitName(unit, false) or unit,
						class = class,
						pet = isPet and true or false,
					}
				end
			end
		end
	end
	if DB.watchOutsiders then
		TryAddOutsider("mouseover")
		TryAddOutsider("target")
		TryAddOutsider("focus")
	end
end

local function ClassifyBlessing(entry)
	local id = BlessingIdFor(entry.class, entry.unit, entry.pet)
	entry.blessingId = id
	if UnitIsDeadOrGhost(entry.unit) then
		entry.state = "dead"
		return
	end
	if not UnitIsConnected(entry.unit) then
		entry.state = "dead"
		return
	end
	local name, remain, _, isGreater = FindBlessing(entry.unit, id)
	entry.remain = remain
	entry.hasGreater = isGreater
	if not name then
		entry.state = "missing"
		return
	end
	local warn = isGreater and GREATER_WARN or NORMAL_WARN
	if remain and remain < warn then
		entry.state = "expiring"
	else
		entry.state = "ok"
	end
end

local function ScanSelfBuff(names, lastName)
	local lookup = {}
	for _, n in ipairs(names) do
		if n then
			lookup[n] = true
		end
	end
	local name, remain = FindAura("player", lookup)
	if name then
		return name, remain, "ok"
	end
	if lastName then
		return lastName, nil, "missing"
	end
	return nil, nil, "missing"
end

function addon.CollectProblems()
	local problems = {}

	if DB.watchRF and rfName then
		local name, remain = FindAura("player", { [rfName] = true })
		if not name then
			problems[#problems + 1] = {
				priority = 1,
				kind = "rf",
				unit = "player",
				spell = rfName,
				icon = rfIcon,
				label = rfName,
				state = "missing",
				count = 1,
			}
		elseif remain and remain < SelfWarn() then
			problems[#problems + 1] = {
				priority = 1,
				kind = "rf",
				unit = "player",
				spell = rfName,
				icon = rfIcon,
				label = rfName,
				state = "expiring",
				remain = remain,
				count = 1,
			}
		end
	end

	local assignedAura
	if DB.mode == "advanced" and myName then
		local a = ppAura[myName]
		if a and a > 0 and auraNames[a] then
			assignedAura = a
		end
	end
	if assignedAura then
		-- Advanced mode: cue the aura the raid assigned to us specifically.
		local spell = auraNames[assignedAura]
		local name, remain = FindAura("player", { [spell] = true })
		if name then
			lastAura = name
		end
		local state = "ok"
		if not name then
			state = "missing"
		elseif remain and remain < SelfWarn() then
			state = "expiring"
		end
		if state ~= "ok" then
			problems[#problems + 1] = {
				priority = 2,
				kind = "aura",
				unit = "player",
				spell = spell,
				icon = SpellIcon(spell),
				label = spell,
				state = state,
				remain = remain,
				count = 1,
			}
		end
	else
		local auraName, auraRemain, auraState = ScanSelfBuff(auraNames, lastAura)
		if auraName and auraState == "ok" then
			lastAura = auraName
		end
		if auraState == "missing" or (auraRemain and auraRemain < SelfWarn()) then
			local spell = lastAura or auraNames[1]
			if spell then
				problems[#problems + 1] = {
					priority = 2,
					kind = "aura",
					unit = "player",
					spell = spell,
					icon = SpellIcon(spell),
					label = spell,
					state = auraState == "missing" and "missing" or "expiring",
					remain = auraRemain,
					count = 1,
				}
			end
		end
	end

	local sealName, sealRemain, sealState = ScanSelfBuff(sealNames, lastSeal)
	if sealName and sealState == "ok" then
		lastSeal = sealName
	end
	if sealState == "missing" or (sealRemain and sealRemain < SelfWarn()) then
		local spell = lastSeal or sealNames[4] or sealNames[1]
		if spell then
			problems[#problems + 1] = {
				priority = 3,
				kind = "seal",
				unit = "player",
				spell = spell,
				icon = SpellIcon(spell),
				label = spell,
				state = sealState == "missing" and "missing" or "expiring",
				remain = sealRemain,
				count = 1,
			}
		end
	end

	local byClass = {}
	for _, entry in ipairs(roster) do
		ClassifyBlessing(entry)
		if entry.state == "missing" or entry.state == "expiring" then
			local spell, isGreater = BestSpell(entry.blessingId, entry.unit, not entry.outsider)
			local nSpell = BestSpell(entry.blessingId, entry.unit, false)
			local inRange = InRange(spell or nSpell, entry.unit)
			if not inRange and entry.state ~= "dead" then
				entry.state = "range"
			end
			entry.spell = (inRange and (spell or nSpell)) or nSpell
			entry.useGreater = isGreater and not entry.outsider
			entry.icon = blessingIcons[entry.blessingId]
			if not entry.outsider then
				local class = entry.class
				byClass[class] = byClass[class] or { missing = {}, expiring = {}, id = entry.blessingId }
				if entry.state == "missing" then
					table.insert(byClass[class].missing, entry)
				elseif entry.state == "expiring" then
					table.insert(byClass[class].expiring, entry)
				end
			end
			problems[#problems + 1] = {
				priority = entry.outsider and 20 or 10,
				kind = "blessing",
				unit = entry.unit,
				spell = entry.spell,
				icon = entry.icon,
				label = string.format("%s%s|r", ClassColor(entry.class), entry.name),
				plainName = entry.name,
				state = entry.state,
				remain = entry.remain,
				count = 1,
				class = entry.class,
				blessingId = entry.blessingId,
				useGreater = entry.useGreater,
			}
		end
	end

	-- Promote a class-wide Greater as the next action when several people need it
	local bestClass, bestNeed, bestEntry
	for class, info in pairs(byClass) do
		local need = #info.missing + #info.expiring
		local sample = info.missing[1] or info.expiring[1]
		if sample and sample.useGreater and need >= 1 then
			if not bestNeed or need > bestNeed then
				bestNeed = need
				bestClass = class
				bestEntry = sample
			end
		end
	end
	if bestEntry then
		local classLabel = (LOCALIZED_CLASS_NAMES_MALE and LOCALIZED_CLASS_NAMES_MALE[bestClass]) or bestClass
		table.insert(problems, 1, {
			priority = 4,
			kind = "greater",
			unit = bestEntry.unit,
			spell = bestEntry.spell,
			icon = bestEntry.icon,
			label = string.format("%s · %d missing", classLabel, bestNeed),
			state = #byClass[bestClass].missing > 0 and "missing" or "expiring",
			remain = bestEntry.remain,
			count = bestNeed,
			class = bestClass,
		})
	end

	table.sort(problems, function(a, b)
		if a.priority ~= b.priority then
			return a.priority < b.priority
		end
		if a.state ~= b.state then
			return a.state == "missing"
		end
		return (a.remain or 0) < (b.remain or 0)
	end)

	return problems
end

local function InFight()
	if UnitAffectingCombat("player") then
		return true
	end
	for _, entry in ipairs(roster) do
		if UnitAffectingCombat(entry.unit) then
			return true
		end
	end
	return false
end

local function AggroAlert(entry)
	if GetTime() - zoneAt < ZONE_SUPPRESS then
		return
	end
	local name = entry.name or entry.plainName
	local key = "aggro:" .. (name or entry.unit)
	local now = GetTime()
	if lastAlert[key] and now - lastAlert[key] < ALERT_COOLDOWN then
		return
	end
	lastAlert[key] = now

	if PallyCueFrame and PallyCueFrame:IsShown() then
		UIFrameFlash(PallyCueRebuff, 0.15, 0.15, 0.9, false, 0, 0)
	end
	if DB.sound then
		PlaySound(SOUNDKIT and SOUNDKIT.RAID_WARNING or 8959)
	end
	if DB.centerText then
		local text = string.format("%s%s|r has aggro", ClassColor(entry.class), name)
		if RaidNotice_AddMessage and RaidWarningFrame then
			RaidNotice_AddMessage(RaidWarningFrame, text, ChatTypeInfo["RAID_WARNING"])
		else
			UIErrorsFrame:AddMessage(text, 1, 0.2, 0.2)
		end
	end
end

local function ConsiderHostile(unit, hostiles)
	if not unit or not UnitExists(unit) then
		return
	end
	if UnitIsDead(unit) or not UnitCanAttack("player", unit) then
		return
	end
	hostiles[UnitGUID(unit) or unit] = unit
end

function addon.FindHostileAggro()
	if not DB or not DB.tankAggro then
		return
	end
	local grouped = IsInGroup and IsInGroup() or (GetNumGroupMembers() > 0)
	if not grouped or not InFight() or not IsTank("player") then
		return
	end

	local members = {}
	for _, entry in ipairs(roster) do
		if not entry.pet and not entry.outsider and entry.unit ~= "player" and not IsTank(entry.unit) then
			members[#members + 1] = entry
		end
	end
	if #members == 0 then
		return
	end

	local hostiles = {}
	ConsiderHostile("target", hostiles)
	ConsiderHostile("focus", hostiles)
	ConsiderHostile("mouseover", hostiles)
	for _, entry in ipairs(roster) do
		ConsiderHostile(entry.unit .. "target", hostiles)
	end
	for i = 1, 40 do
		ConsiderHostile("nameplate" .. i, hostiles)
	end

	local seen = {}
	for _, mob in pairs(hostiles) do
		local tt = mob .. "target"
		if UnitExists(tt) then
			for _, entry in ipairs(members) do
				if not seen[entry.unit] and UnitIsUnit(tt, entry.unit) then
					seen[entry.unit] = entry
				end
			end
		end
	end

	if UnitThreatSituation then
		for _, entry in ipairs(members) do
			if not seen[entry.unit] then
				local s = UnitThreatSituation(entry.unit)
				if s and s >= 2 then
					seen[entry.unit] = entry
				end
			end
		end
	end

	return seen
end

function addon.AppendAggroProblems(problems)
	local seen = addon.FindHostileAggro()
	if not seen then
		return
	end
	local added = false
	for _, entry in pairs(seen) do
		problems[#problems + 1] = {
			priority = 0,
			kind = "aggro",
			unit = entry.unit,
			icon = "Interface\\Icons\\Ability_Warrior_DefensiveStance",
			label = string.format("%s%s|r has aggro", ClassColor(entry.class), entry.name),
			plainName = entry.name,
			state = "aggro",
			count = 1,
			class = entry.class,
		}
		added = true
	end
	if added then
		table.sort(problems, function(a, b)
			if a.priority ~= b.priority then
				return a.priority < b.priority
			end
			if a.state ~= b.state then
				return a.state == "missing"
			end
			return (a.remain or 0) < (b.remain or 0)
		end)
	end
end

local function Alert(problem)
	if GetTime() - zoneAt < ZONE_SUPPRESS then
		return
	end
	if DB.combatOnly and not InFight() then
		return
	end
	if problem.state ~= "missing" then
		return
	end
	local key = (problem.plainName or problem.unit) .. ":" .. (problem.spell or problem.kind)
	local now = GetTime()
	if lastAlert[key] and now - lastAlert[key] < ALERT_COOLDOWN then
		return
	end
	lastAlert[key] = now

	if PallyCueFrame and PallyCueFrame:IsShown() then
		UIFrameFlash(PallyCueRebuff, 0.15, 0.15, 0.9, false, 0, 0)
	end
	if DB.sound then
		PlaySound(SOUNDKIT and SOUNDKIT.RAID_WARNING or 8959)
	end
	if DB.centerText then
		local text
		if problem.plainName and problem.spell then
			text = problem.spell .. " faded: " .. problem.plainName
		else
			text = (problem.label or "Buff") .. " missing"
		end
		if RaidNotice_AddMessage and RaidWarningFrame then
			RaidNotice_AddMessage(RaidWarningFrame, text, ChatTypeInfo["RAID_WARNING"])
		else
			UIErrorsFrame:AddMessage(text, 1, 0.2, 0.2)
		end
	end
end

local function ColorFor(state)
	return unpack(COLORS[state] or COLORS.missing)
end

local function PlaceClicker(onHud)
	if InCombatLockdown() then
		return
	end
	local btn = PallyCueRebuff
	btn:RegisterForClicks("AnyUp", "AnyDown", "LeftButtonDown", "RightButtonDown", "LeftButtonUp", "RightButtonUp")
	if onHud then
		btn:SetParent(PallyCueFrame)
		btn:ClearAllPoints()
		btn:SetPoint("TOPLEFT")
		btn:SetSize(72, 72)
		btn:SetAlpha(1)
		btn:EnableMouse(true)
		btn:Show()
	else
		-- Must stay shown or /click does nothing in Classic.
		btn:SetParent(UIParent)
		btn:ClearAllPoints()
		btn:SetPoint("CENTER", UIParent, "BOTTOMLEFT", -80, -80)
		btn:SetSize(8, 8)
		btn:SetAlpha(0)
		btn:EnableMouse(false)
		btn:Show()
	end
end

-- Returns the raid cursor's currently selected unit, or nil if the
-- raid cursor is inactive / has no selection.  Used by ArmButton to
-- avoid overwriting the unit that ConsolePort's rerouting set.
local function RaidCursorUnit()
	local rc = _G.ConsolePortRaidCursor
	if not rc or not rc:IsShown() then
		return nil
	end
	return rc:GetAttribute("cursorunit")
end

-- Hook the raid cursor's "cursorunit" attribute so we can re-arm the
-- rebuff button the moment the selection changes, instead of waiting
-- for the next 1s scan tick (which never runs during combat lockdown).
local function HookRaidCursor()
	if rcHooked then
		return
	end
	local rc = _G.ConsolePortRaidCursor
	if not rc then
		return
	end
	rcHooked = true
	rc:HookScript("OnAttributeChanged", function(_, attribute)
		if attribute == "cursorunit" and not InCombatLockdown() then
			addon.Scan()
		end
	end)
end

-- Resolve which unit the button should cast on right now.  The raid
-- cursor wins whenever it has a selection — that is the unit the
-- player is actively pointing at.  The result is memoized via
-- lastRcUnit so every scan recomputes the blessing for the *current*
-- cursor target, keeping buff and target in sync.
local function ResolveTargetUnit(problem)
	local rcUnit = RaidCursorUnit()
	if rcUnit then
		if rcUnit ~= lastRcUnit then
			lastRcUnit = rcUnit
		end
		return rcUnit
	end
	lastRcUnit = nil
	local unit = problem.unit
	if problem.kind == "blessing" or problem.kind == "greater" or problem.outsider then
		unit = SelectedBlessUnit()
	end
	return unit
end

local function ArmButton(problem)
	local btn = PallyCueRebuff
	if InCombatLockdown() then
		return
	end
	if problem and problem.spell and problem.unit and problem.state ~= "range" and problem.state ~= "dead" then
		local unit = ResolveTargetUnit(problem)
		-- Always compute the blessing from the *effective* target: when
		-- the raid cursor moves to a new unit, this picks that unit's
		-- assigned blessing instead of the stale scan result's.
		local id = problem.blessingId or BlessingIdFor(select(2, UnitClass(unit)), unit)
		local spell = BestSpell(id, unit, false) or problem.spell
		-- type=spell (not macro): a bar /click cannot nest into another macro button.
		btn:SetAttribute("type", "spell")
		btn:SetAttribute("spell", spell)
		btn:SetAttribute("type1", "spell")
		btn:SetAttribute("spell1", spell)
		btn:SetAttribute("type2", "spell")
		btn:SetAttribute("spell2", spell)
		btn:SetAttribute("macrotext", nil)
		btn:SetAttribute("macrotext1", nil)
		btn:SetAttribute("macrotext2", nil)
		armed.spell = spell
		armed.macro = "spell:" .. tostring(spell)
		btn:SetAttribute("unit", unit)
		btn:SetAttribute("unit1", unit)
		btn:SetAttribute("unit2", unit)
		armed.unit = unit
	else
		btn:SetAttribute("type", nil)
		btn:SetAttribute("spell", nil)
		btn:SetAttribute("type1", nil)
		btn:SetAttribute("spell1", nil)
		btn:SetAttribute("type2", nil)
		btn:SetAttribute("spell2", nil)
		btn:SetAttribute("macrotext", nil)
		if not RaidCursorUnit() then
			btn:SetAttribute("unit", nil)
			btn:SetAttribute("unit1", nil)
			btn:SetAttribute("unit2", nil)
		end
		armed.unit = nil
		armed.spell = nil
		armed.macro = nil
	end
end

local function SelectOrSelfBlessing()
	local unit = SelectedBlessUnit()
	local _, class = UnitClass(unit)
	local id = BlessingIdFor(class, unit)
	local spell = BestSpell(id, unit, false)
	if id and normalRanks[id] then
		local known
		for _, row in ipairs(normalRanks[id]) do
			if Known(row[2]) then
				known = true
				break
			end
		end
		if not known then
			id, spell = FirstKnownBlessing(unit)
		end
	end
	if not spell then
		return nil
	end
	return {
		kind = "blessing",
		unit = unit,
		spell = spell,
		blessingId = id,
		outsider = unit ~= "player",
		state = "ok",
		icon = blessingIcons[id],
		label = string.format("%s%s|r", ClassColor(class), GetUnitName(unit, false) or unit),
		count = 1,
	}
end

local function EnsureRows()
	if #listRows > 0 then
		return
	end
	for i = 1, MAX_ROWS do
		local row = CreateFrame("Frame", "PallyCueRow" .. i, PallyCueFrame)
		row:SetSize(280, 28)
		if i == 1 then
			row:SetPoint("TOPLEFT", PallyCueFrame, "TOPLEFT", 0, -76)
		else
			row:SetPoint("TOPLEFT", listRows[i - 1], "BOTTOMLEFT", 0, -2)
		end
		row.bg = row:CreateTexture(nil, "BACKGROUND")
		row.bg:SetAllPoints()
		row.bg:SetColorTexture(0, 0, 0, 0.45)
		row.icon = row:CreateTexture(nil, "ARTWORK")
		row.icon:SetSize(24, 24)
		row.icon:SetPoint("LEFT", 4, 0)
		row.text = row:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
		row.text:SetPoint("LEFT", row.icon, "RIGHT", 6, 0)
		row.text:SetPoint("RIGHT", -8, 0)
		row.text:SetJustifyH("LEFT")
		row:Hide()
		listRows[i] = row
	end
end

local function UpdateList(problems)
	EnsureRows()
	local shown = 0
	for _, p in ipairs(problems) do
		if p.kind == "blessing" or p.kind == "rf" or p.kind == "aura" or p.kind == "seal" or p.kind == "aggro" then
			shown = shown + 1
			if shown <= MAX_ROWS then
				local row = listRows[shown]
				row.icon:SetTexture(p.icon)
				local extra = ""
				if p.state == "range" then
					extra = "  (range)"
				elseif p.state == "dead" then
					extra = "  (dead)"
				elseif p.remain then
					extra = "  " .. FormatTime(p.remain)
				end
				row.text:SetText((p.label or "") .. extra)
				local r, g, b = ColorFor(p.state)
				row.bg:SetColorTexture(r * 0.25, g * 0.25, b * 0.25, 0.55)
				row:Show()
			end
		end
	end
	local total = 0
	for _, p in ipairs(problems) do
		if p.kind == "blessing" or p.kind == "rf" or p.kind == "aura" or p.kind == "seal" or p.kind == "aggro" then
			total = total + 1
		end
	end
	if total > MAX_ROWS then
		listRows[MAX_ROWS].icon:SetTexture("Interface\\Icons\\INV_Misc_QuestionMark")
		listRows[MAX_ROWS].text:SetText(string.format("+%d more", total - MAX_ROWS + 1))
		listRows[MAX_ROWS]:Show()
		shown = MAX_ROWS
	end
	for i = shown + 1, MAX_ROWS do
		listRows[i]:Hide()
	end
	local height = 72 + (shown > 0 and (shown * 30 + 8) or 0)
	if not InCombatLockdown() then
		PallyCueFrame:SetHeight(height)
	end
end

function addon.UpdateHUD(problems)
	-- "Only in combat" hides seal rows and center-text alerts out of combat.
	-- Fading blessings stay on the HUD so you can renew between pulls.
	if DB.combatOnly and not InFight() then
		local visible = {}
		for _, p in ipairs(problems) do
			if p.kind ~= "seal" then
				visible[#visible + 1] = p
			end
		end
		problems = visible
	end

	local hudAction
	for _, p in ipairs(problems) do
		if p.kind ~= "blessing" or p.state == "missing" or p.state == "expiring" then
			if p.kind == "greater" or p.kind == "rf" or p.kind == "aura" or p.kind == "seal" or p.kind == "blessing" then
				if p.state ~= "dead" then
					hudAction = p
					break
				end
			end
		end
	end
	if not hudAction then
		for _, p in ipairs(problems) do
			if p.state == "range" or p.state == "dead" then
				hudAction = p
				break
			end
		end
	end
	if not hudAction then
		for _, p in ipairs(problems) do
			if p.kind == "aggro" then
				hudAction = p
				break
			end
		end
	end

	local castAction
	for _, p in ipairs(problems) do
		if (p.kind == "blessing" or p.kind == "greater") and (p.state == "missing" or p.state == "expiring") then
			castAction = p
			break
		end
	end
	castAction = castAction or SelectOrSelfBlessing()
	ArmButton(castAction)

	local healthy = #problems == 0

	if not enabled then
		PlaceClicker(false)
		PallyCueFrame:Hide()
		PallyCuePip:Hide()
		return
	end

	if not DB.showHud then
		PlaceClicker(false)
		PallyCueFrame:Hide()
		PallyCuePip:Hide()
		return
	end

	if healthy then
		PallyCuePip:Hide()
		if DB.hideHealthy and not InCombatLockdown() then
			-- Park the secure clicker so keybind / /click still work while the HUD is gone.
			PlaceClicker(false)
			PallyCueFrame:Hide()
		else
			-- Either "Hide if healthy" is off, or combat lockdown keeps the
			-- HUD visible (hiding it would strand the secure rebuff button,
			-- which cannot be re-parented mid-fight). Render the healthy
			-- state so resolved alerts do not linger on screen.
			PallyCueFrame:Show()
			PlaceClicker(true)
			PallyCueRebuffIcon:SetTexture("Interface\\Icons\\Spell_Holy_HolyGuidance")
			PallyCueRebuffBorder:SetVertexColor(ColorFor("ok"))
			PallyCueRebuffCount:SetText("")
			PallyCueLabel:SetText("Blessings up")
			PallyCueTimer:SetText("")
			UpdateList({})
		end
		return
	end

	PallyCuePip:Hide()
	PallyCueFrame:Show()
	PlaceClicker(true)
	local nextAction = hudAction or castAction
	if nextAction then
		-- Show what the button will actually do: when the raid cursor
		-- (or an outsider override) redirects the cast, the effective
		-- target differs from the scan problem that supplied the icon.
		if armed.spell and armed.unit then
			local armedName = GetUnitName(armed.unit, false)
			if armedName and (armed.unit ~= nextAction.unit) then
				local _, class = UnitClass(armed.unit)
				nextAction = {
					kind = nextAction.kind,
					unit = armed.unit,
					spell = armed.spell,
					icon = SpellIcon(armed.spell),
					label = string.format("%s%s|r", ClassColor(class), armedName),
					state = "ok",
					count = nextAction.count,
				}
			end
		end
		PallyCueRebuffIcon:SetTexture(nextAction.icon)
		PallyCueRebuffBorder:SetVertexColor(ColorFor(nextAction.state))
		if nextAction.count and nextAction.count > 1 then
			PallyCueRebuffCount:SetText("x" .. nextAction.count)
		else
			PallyCueRebuffCount:SetText("")
		end
		PallyCueLabel:SetText(nextAction.label)
		if nextAction.state == "range" then
			PallyCueTimer:SetText("Out of range")
		elseif nextAction.kind == "aggro" then
			PallyCueTimer:SetText("Threat")
		elseif nextAction.remain then
			PallyCueTimer:SetText(FormatTime(nextAction.remain))
		elseif nextAction.state == "missing" then
			PallyCueTimer:SetText("Missing")
		else
			PallyCueTimer:SetText("")
		end
		if nextAction.kind ~= "aggro" then
			Alert(nextAction)
		end
	end
	UpdateList(problems)
end

function addon.Scan()
	if not enabled or not DB then
		return
	end
	addon.BuildRoster()
	local problems = addon.CollectProblems()
	addon.AppendAggroProblems(problems)
	addon.UpdateHUD(problems)
	for _, p in ipairs(problems) do
		if p.kind == "aggro" then
			AggroAlert(p)
		end
	end
end

function addon.QueueScan()
	if scanQueued then
		return
	end
	scanQueued = true
	C_Timer.After(SCAN_DELAY, function()
		scanQueued = false
		addon.Scan()
	end)
end

function addon.BindKeys()
	if InCombatLockdown() then
		return
	end
	ClearOverrideBindings(PallyCueRebuff)
	local key1, key2 = GetBindingKey("PALLYCUE_REBUFF")
	if key1 then
		SetOverrideBindingClick(PallyCueRebuff, false, key1, "PallyCueRebuff", "LeftButton")
	end
	if key2 then
		SetOverrideBindingClick(PallyCueRebuff, false, key2, "PallyCueRebuff", "LeftButton")
	end
end

function addon.ApplyPosition()
	if InCombatLockdown() then
		return
	end
	PallyCueFrame:ClearAllPoints()
	PallyCueFrame:SetPoint(DB.point, UIParent, DB.relPoint, DB.x, DB.y)
	PallyCueFrame:SetScale(DB.scale or 1.1)
	PallyCuePip:ClearAllPoints()
	PallyCuePip:SetPoint(DB.point, UIParent, DB.relPoint, DB.x, DB.y)
	PallyCuePip:SetScale(DB.scale or 1.1)
	if DB.locked then
		PallyCueFrame:SetMovable(false)
		PallyCuePip:SetMovable(false)
	else
		PallyCueFrame:SetMovable(true)
		PallyCuePip:SetMovable(true)
	end
end

function addon.OnDragStart(frame)
	if DB.locked or InCombatLockdown() then
		return
	end
	frame:StartMoving()
end

function addon.OnDragStop(frame)
	frame:StopMovingOrSizing()
	local point, _, relPoint, x, y = frame:GetPoint()
	DB.point, DB.relPoint, DB.x, DB.y = point, relPoint, x, y
	addon.ApplyPosition()
end

function addon.SavePipPosition()
	if InCombatLockdown() then
		return
	end
	local point, _, relPoint, x, y = PallyCuePip:GetPoint()
	DB.point, DB.relPoint, DB.x, DB.y = point, relPoint, x, y
	addon.ApplyPosition()
end

-- Advanced mode: PLPWR wire (PallyPower-compatible) --------------
-- Speaks the addon-message protocol of the PallyPower family. No
-- PallyPower installation is required anywhere: we persist our own
-- assignments, request state on group join, and broadcast our edits.

local PP_PREFIX = "PLPWR"
local PP_MAX_CLASS = 11

local function PPInRaid()
	if IsInRaid then
		return IsInRaid()
	end
	return GetNumRaidMembers and GetNumRaidMembers() > 0 or false
end

local function PPInGroup()
	if IsInGroup then
		return IsInGroup()
	end
	return (GetNumRaidMembers and GetNumRaidMembers() > 0)
		or (GetNumPartyMembers and GetNumPartyMembers() > 0) or false
end

local function PPDistribution()
	local inInstance, instanceType = IsInInstance()
	if inInstance and instanceType == "pvp" then
		return "BATTLEGROUND"
	end
	if PPInRaid() then
		return "RAID"
	end
	return "PARTY"
end

local function PPSend(msg)
	if not SendAddonMessage then
		return
	end
	pcall(SendAddonMessage, PP_PREFIX, msg, PPDistribution())
end

-- Party-leader check across client generations: UnitIsPartyLeader does
-- not exist on Classic clients, UnitIsGroupLeader is absent on old ones.
local function UnitLeadsParty(unit)
	if UnitIsGroupLeader then
		return UnitIsGroupLeader(unit) and true or false
	end
	if UnitIsPartyLeader then
		return UnitIsPartyLeader(unit) and true or false
	end
	if GetPartyLeaderIndex then
		local idx = GetPartyLeaderIndex()
		if idx == 0 then
			return unit == "player"
		end
		return unit == ("party" .. idx)
	end
	return false
end

local function IsRaidAssistant(name)
	if PPInRaid() then
		local count = (GetNumRaidMembers and GetNumRaidMembers())
			or (GetNumGroupMembers and GetNumGroupMembers()) or 0
		for i = 1, count do
			local n, rank = GetRaidRosterInfo(i)
			if n == name then
				return (rank or 0) > 0
			end
		end
		return false
	end
	if name == myName then
		return UnitLeadsParty("player")
	end
	for i = 1, MAX_PARTY_MEMBERS do
		local unit = "party" .. i
		if UnitExists(unit) and UnitName(unit) == name then
			return UnitLeadsParty(unit)
		end
	end
	return false
end

-- May we edit this paladin's assignments? Mirrors PallyPower's CanControl:
-- our own rows always, others only as leader/assistant or via free-assign.
local function CanEditPaladin(name)
	return name == myName or IsRaidAssistant(myName) or ppFree[name] or false
end

local function PPPeerCount()
	local n = 0
	for name in pairs(ppMirror) do
		if name ~= myName then
			n = n + 1
		end
	end
	return n
end

function addon.PPStatusText()
	if not DB or DB.mode ~= "advanced" then
		return "Simple"
	end
	local peers = PPPeerCount()
	if peers > 0 then
		return "Advanced · synced (" .. peers .. ")"
	end
	return "Advanced · standalone"
end

-- Aura wire IDs line up with our auraNames indices: 1 Devotion,
-- 2 Retribution, 3 Concentration, 4 Shadow, 5 Frost, 6 Fire,
-- 7 Sanctity (Classic only), Crusader last.
local PP_AURA_BASE_WRATH = { 465, 7294, 19746, 19876, 19888, 19891, 32223 }
local PP_AURA_BASE_TBC = { 465, 7294, 19746, 19876, 19888, 19891, 20218, 32223 }
local PP_AURA_BASE_VANILLA = { 465, 7294, 19746, 19876, 19888, 19891, 20218 }

local function PPAuraBase()
	if isWrath then
		return PP_AURA_BASE_WRATH
	end
	if isTBC and not isWrath then
		return PP_AURA_BASE_TBC
	end
	return PP_AURA_BASE_VANILLA
end

local function PPRankOf(id)
	local sets = { greaterRanks[id], normalRanks[id] }
	for s = 1, 2 do
		local rows = sets[s]
		if rows then
			local total = #rows
			for idx, row in ipairs(rows) do
				if Known(row[2]) then
					return total - idx + 1
				end
			end
		end
	end
	return 0
end

-- Our own skill/aura knowledge, for SELF/ASELF and for Suggest.
-- Talent bonuses are reported as 0 — rank dominates the ordering.
function addon.PPScanSelf()
	if not myName then
		return
	end
	local skills = {}
	for id in pairs(blessingNames) do
		local rank = PPRankOf(id)
		if rank > 0 then
			skills[id] = { rank = rank, talent = 0 }
		end
	end
	ppSkills[myName] = skills
	local auras = {}
	for i, sid in ipairs(PPAuraBase()) do
		if Known(sid) then
			auras[i] = { rank = 1, talent = 0 }
		end
	end
	ppAuraSkills[myName] = auras
end

local function PPSendSelf()
	if not myName then
		return
	end
	local mine = ppMirror[myName] or {}
	local skills = ppSkills[myName] or {}
	local parts = {}
	for i = 1, 6 do
		local s = skills[i]
		if s then
			parts[i] = math.min(s.rank, 9) .. math.min(s.talent, 9)
		else
			parts[i] = "nn"
		end
	end
	local chars = {}
	for i = 1, PP_MAX_CLASS do
		local id = mine[i]
		chars[i] = (id and id > 0) and tostring(id) or "n"
	end
	PPSend("SELF " .. table.concat(parts) .. "@" .. table.concat(chars))
end

local function PPSendASelf()
	if not myName then
		return
	end
	local auras = ppAuraSkills[myName] or {}
	local base = PPAuraBase()
	local parts = {}
	for i = 1, #base do
		local s = auras[i]
		if s then
			parts[i] = string.format("%x%x", math.min(s.rank, 15), math.min(s.talent, 15))
		else
			parts[i] = "nn"
		end
	end
	PPSend("ASELF " .. table.concat(parts) .. "@" .. tostring(ppAura[myName] or 0))
end

local function PPWriteThrough(classID, id)
	local ppA = _G.PallyPower_Assignments
	if type(ppA) ~= "table" then
		return
	end
	local flavor = ppFlavorActive or PPFlavorGuess()
	if type(ppA[flavor]) ~= "table" then
		ppA[flavor] = {}
	end
	if type(ppA[flavor][myName]) ~= "table" then
		ppA[flavor][myName] = {}
	end
	ppA[flavor][myName][classID] = id or 0
end

local function PPWriteThroughAura(id)
	local ppA = _G.PallyPower_AuraAssignments
	if type(ppA) ~= "table" then
		return
	end
	local flavor = ppFlavorActive or PPFlavorGuess()
	if type(ppA[flavor]) ~= "table" then
		ppA[flavor] = {}
	end
	ppA[flavor][myName] = id or 0
end

function addon.SetClassAssignment(classID, id)
	if not classID or not myName then
		return
	end
	id = (id and id > 0) and id or 0
	DB.assign[classID] = id > 0 and id or nil
	ppMirror[myName] = ppMirror[myName] or {}
	ppMirror[myName][classID] = id
	PPWriteThrough(classID, id)
	PPSend("ASSIGN " .. myName .. " " .. classID .. " " .. id)
	addon.RefreshAssign()
	addon.QueueScan()
end

local function PPAdoptAssignment(name, classID, id)
	ppMirror[name] = ppMirror[name] or {}
	ppMirror[name][classID] = id
	if name == myName then
		DB.assign[classID] = id > 0 and id or nil
		PPWriteThrough(classID, id)
	end
end

function addon:CHAT_MSG_ADDON(prefix, message, distribution, sender)
	if prefix ~= PP_PREFIX or type(message) ~= "string" then
		return
	end
	if distribution ~= "PARTY" and distribution ~= "RAID" and distribution ~= "BATTLEGROUND" then
		return
	end
	if not DB or DB.mode ~= "advanced" or not myName or sender == myName then
		return
	end

	local changed = false

	if message == "REQ" then
		if enabled then
			PPSendSelf()
			PPSendASelf()
		end
		return
	end

	if message:find("^SELF") then
		local numbers, assign = message:match("^SELF ([0-9n]*)@([0-9n]*)")
		if assign then
			ppMirror[sender] = ppMirror[sender] or {}
			ppNormal[sender] = {}
			for i = 1, PP_MAX_CLASS do
				local c = assign:sub(i, i)
				local id = (c ~= "" and c ~= "n") and (c + 0) or 0
				ppMirror[sender][i] = id
				if sender == myName then
					DB.assign[i] = id > 0 and id or nil
				end
			end
			changed = true
		end
		-- Skill section: two chars per blessing (rank, talent), "nn" unknown.
		if numbers then
			ppSkills[sender] = {}
			for i = 1, 6 do
				local r = numbers:sub((i - 1) * 2 + 1, (i - 1) * 2 + 1)
				local t = numbers:sub((i - 1) * 2 + 2, (i - 1) * 2 + 2)
				if r ~= "n" and r ~= "" then
					ppSkills[sender][i] = { rank = tonumber(r) or 0, talent = tonumber(t) or 0 }
				end
			end
		end
	end

	if message:find("^ASELF") then
		local numbers, assign = message:match("^ASELF ([0-9a-fn]*)@([0-9n]*)")
		if numbers then
			ppAuraSkills[sender] = {}
			for i = 1, 8 do
				local r = numbers:sub((i - 1) * 2 + 1, (i - 1) * 2 + 1)
				local t = numbers:sub((i - 1) * 2 + 2, (i - 1) * 2 + 2)
				if r ~= "n" and r ~= "" then
					ppAuraSkills[sender][i] = { rank = tonumber(r, 16) or 0, talent = tonumber(t, 16) or 0 }
				end
			end
		end
		if assign and assign ~= "" and assign ~= "n" then
			ppAura[sender] = assign + 0
			if sender == myName then
				PPWriteThroughAura(assign + 0)
			end
			changed = true
		end
	end

	local aName, aAura = message:match("^AASSIGN (%S+) (%d+)")
	if aName then
		if aName == sender or IsRaidAssistant(sender) or ppFree[aName] then
			ppAura[aName] = aAura + 0
			if aName == myName then
				PPWriteThroughAura(aAura + 0)
			end
			changed = true
		end
	end

	local name, class, skill = message:match("^ASSIGN (%S+) (%d+) (%d+)")
	if name then
		class, skill = class + 0, skill + 0
		if name == sender or IsRaidAssistant(sender) or ppFree[name] then
			PPAdoptAssignment(name, class, skill)
			changed = true
		end
	end

	name, skill = message:match("^MASSIGN (%S+) (%d+)")
	if name then
		skill = skill + 0
		if name == sender or IsRaidAssistant(sender) or ppFree[name] then
			for i = 1, PP_MAX_CLASS do
				PPAdoptAssignment(name, i, skill)
			end
			changed = true
		end
	end

	if message:find("^NASSIGN") then
		for pname, classID, tname, id in message:sub(9):gmatch("([^@%s]+) (%d+) ([^@%s]+) (%d+)") do
			if pname == sender or IsRaidAssistant(sender) or ppFree[pname] then
				ppNormal[pname] = ppNormal[pname] or {}
				classID, id = classID + 0, id + 0
				ppNormal[pname][classID] = ppNormal[pname][classID] or {}
				ppNormal[pname][classID][tname] = id > 0 and id or nil
				changed = true
			end
		end
	end

	if message == "FREEASSIGN YES" then
		ppFree[sender] = true
	elseif message == "FREEASSIGN NO" then
		ppFree[sender] = false
	end

	if message == "CLEAR" and IsRaidAssistant(sender) then
		ppMirror = {}
		ppNormal = {}
		ppAura = {}
		DB.assign = {}
		changed = true
	end

	if changed then
		addon.RefreshAssign()
		addon.QueueScan()
	end
end

-- Seed our own assignments: our SavedVariables first, then the live raid
-- state of a local PallyPower if one is loaded (it is fresher).
function addon.PPSeed()
	if not myName then
		return
	end
	ppMirror[myName] = ppMirror[myName] or {}
	for classID, id in pairs(DB.assign or {}) do
		if type(classID) == "number" and type(id) == "number" and id > 0 then
			ppMirror[myName][classID] = id
		end
	end
	local ppA = _G.PallyPower_Assignments
	if type(ppA) ~= "table" then
		return
	end
	local bestFlavor, bestCount
	for _, flavor in ipairs({ "Wrath", "TBC", "Vanilla" }) do
		local sub = ppA[flavor]
		if type(sub) == "table" and type(sub[myName]) == "table" then
			-- Any row for us marks the live flavor, even if all zeros,
			-- so write-through targets the right subtable later.
			ppFlavorActive = ppFlavorActive or flavor
			local count = 0
			for _, id in pairs(sub[myName]) do
				if type(id) == "number" and id > 0 then
					count = count + 1
				end
			end
			if count > (bestCount or 0) then
				bestFlavor, bestCount = flavor, count
			end
		end
	end
	if bestFlavor then
		ppFlavorActive = bestFlavor
		for classID, id in pairs(ppA[bestFlavor][myName]) do
			if type(classID) == "number" and type(id) == "number" and id > 0 then
				ppMirror[myName][classID] = id
				DB.assign[classID] = id
			end
		end
	end
end

function addon.PPRequestState()
	if DB and DB.mode == "advanced" and PPInGroup() then
		PPSend("REQ")
	end
end

-- Suggest ---------------------------------------------------------
-- Faithful port of PallyPower's AutoAssign: per-paladin-count blessing
-- templates, best-skill paladin per blessing per class, then auras by
-- precedence (devotion, concentration, retribution, shadow, frost, fire).

local PP_TEMPLATES = {
	Vanilla = {
		[1] = { [1]={4}, [2]={4}, [3]={3,1}, [4]={3,1}, [5]={3,2}, [6]={4}, [7]={4}, [8]={4}, [9]={3,2} },
		[2] = { [1]={4,3,2}, [2]={4,3,2}, [3]={1,3,4}, [4]={1,3,4}, [5]={1,3,2}, [6]={4,3,2}, [7]={4,3,1}, [8]={4,3,1}, [9]={2,3,1} },
		[3] = { [1]={4,2,3,5,6}, [2]={4,2,3,5,6}, [3]={1,4,3,5,6}, [4]={2,4,3,1}, [5]={1,2,3,4}, [6]={2,4,3,1}, [7]={1,4,3,5,6}, [8]={1,4,3,5,6}, [9]={2,1,3,4} },
		[4] = { [1]={2,4,3,5,6}, [2]={2,4,3,5,6}, [3]={1,4,3,5,6}, [4]={1,2,4,3,5,6}, [5]={1,2,4,3,5,6}, [6]={2,1,4,3,5,6}, [7]={1,4,3,5,6}, [8]={1,4,3,5,6}, [9]={2,1,4,3,5,6} },
	},
	TBC = {
		[1] = { [1]={4}, [2]={4}, [3]={3,1}, [4]={3,1}, [5]={3,2}, [6]={4}, [7]={4}, [8]={4}, [9]={4}, [10]={3,2} },
		[2] = { [1]={4,3,2}, [2]={4,3,2}, [3]={1,3,4}, [4]={1,3,4}, [5]={1,3,2}, [6]={4,3,2}, [7]={4,3,1}, [8]={4,3,1}, [9]={1,3,4}, [10]={2,3,1} },
		[3] = { [1]={4,2,3,5,6}, [2]={4,2,3,5,6}, [3]={1,4,3,5,6}, [4]={2,4,3,1}, [5]={1,2,3,4}, [6]={2,4,3,1}, [7]={1,4,3,5,6}, [8]={1,4,3,5,6}, [9]={2,4,3,1}, [10]={2,1,3,4} },
		[4] = { [1]={2,4,3,5,6}, [2]={2,4,3,5,6}, [3]={1,4,3,5,6}, [4]={1,2,4,3,5,6}, [5]={1,2,4,3,5,6}, [6]={2,1,4,3,5,6}, [7]={1,4,3,5,6}, [8]={1,4,3,5,6}, [9]={1,2,4,3,5,6}, [10]={2,1,4,3,5,6} },
	},
	Wrath = {
		[1] = { [1]={3}, [2]={3}, [3]={3}, [4]={3}, [5]={3}, [6]={3}, [7]={3}, [8]={3}, [9]={3}, [10]={3}, [11]={3} },
		[2] = { [1]={2,3}, [2]={2,3}, [3]={1,3}, [4]={1,3}, [5]={1,3}, [6]={2,3}, [7]={1,3}, [8]={1,3}, [9]={1,3}, [10]={2,3}, [11]={2,3} },
		[3] = { [1]={2,4,3}, [2]={2,4,3}, [3]={1,4,3}, [4]={1,2,3}, [5]={1,2,3}, [6]={2,1,3}, [7]={1,4,3}, [8]={1,4,3}, [9]={1,2,3}, [10]={2,4,3}, [11]={2,1,3} },
		[4] = { [1]={2,4,3}, [2]={2,4,3}, [3]={1,4,3}, [4]={1,2,4,3}, [5]={1,2,4,3}, [6]={2,1,4,3}, [7]={1,4,3}, [8]={1,4,3}, [9]={1,2,4,3}, [10]={2,4,3}, [11]={2,1,4,3} },
	},
}
local PP_AURA_PRECEDENCE = { 1, 3, 2, 4, 5, 6 }

local function PPSkillOf(name, blessingID)
	local info = ppSkills[name] and ppSkills[name][blessingID]
	if not info or (info.rank or 0) == 0 then
		return 0
	end
	if blessingID == 1 then
		return info.rank + (info.talent or 0) / 12
	end
	if blessingID == 2 then
		return info.rank + (info.talent or 0) / 10
	end
	return info.rank
end

function addon.PPPaladinList()
	addon.BuildRoster()
	local seen, list = {}, {}
	if myName then
		list[1] = myName
		seen[myName] = true
	end
	for _, entry in ipairs(roster) do
		if entry.class == "PALADIN" and not entry.pet and not entry.outsider and not seen[entry.name] then
			seen[entry.name] = true
			list[#list + 1] = entry.name
		end
	end
	-- Paladins heard over the wire but missing from our roster scan
	-- (only while they are still actually in the group).
	local units = PPInRaid() and raidUnits or partyUnits
	for name in pairs(ppSkills) do
		if not seen[name] then
			local inGroup = false
			for _, unit in ipairs(units) do
				if UnitExists(unit) and UnitName(unit) == name then
					inGroup = true
					break
				end
			end
			if inGroup then
				seen[name] = true
				list[#list + 1] = name
			end
		end
	end
	table.sort(list, function(a, b)
		if a == myName then
			return true
		end
		if b == myName then
			return false
		end
		return a < b
	end)
	return list
end

local function PPPresentClasses()
	local tbl = PPClassTable()
	local present = {}
	local units = PPInRaid() and raidUnits or partyUnits
	for _, unit in ipairs(units) do
		if UnitExists(unit) then
			local isPet = unit:find("pet") and true or false
			local id
			if isPet then
				id = tbl.PET
			else
				local _, class = UnitClass(unit)
				id = class and tbl[class]
			end
			if id then
				present[id] = true
			end
		end
	end
	return present
end

function addon.SuggestAssignments()
	if InCombatLockdown() or not myName then
		return false
	end
	if PPInGroup() and not IsRaidAssistant(myName) then
		return false
	end

	-- Like PallyPower, only synced paladins (skill info known) take part.
	local pallys = {}
	for _, name in ipairs(addon.PPPaladinList()) do
		if ppSkills[name] then
			pallys[#pallys + 1] = name
		end
	end
	if #pallys == 0 then
		return false, "nosync"
	end

	-- Clean slate, then apply and broadcast like PallyPower's AutoAssign.
	if PPInGroup() then
		PPSend("CLEAR")
	end
	ppMirror, ppNormal, ppAura = {}, {}, {}
	DB.assign = {}

	local flavor = PPFlavorGuess()
	local pc = math.min(#pallys, 4)
	local template = PP_TEMPLATES[flavor] and PP_TEMPLATES[flavor][pc]
	if template then
		local present = PPPresentClasses()
		for classID = 1, PP_MAX_CLASS do
			local prio = present[classID] and template[classID]
			if prio then
				local used = {}
				for _, blessing in ipairs(prio) do
					local best, bestSkill
					for _, name in ipairs(pallys) do
						if not used[name] then
							local skill = PPSkillOf(name, blessing)
							if skill > 0 and (not bestSkill or skill > bestSkill) then
								best, bestSkill = name, skill
							end
						end
					end
					if best then
						used[best] = true
						ppMirror[best] = ppMirror[best] or {}
						ppMirror[best][classID] = blessing
						if best == myName then
							DB.assign[classID] = blessing
							PPWriteThrough(classID, blessing)
						end
						PPSend("ASSIGN " .. best .. " " .. classID .. " " .. blessing)
					end
				end
			end
		end
	end

	local auraPallys = {}
	for _, name in ipairs(pallys) do
		auraPallys[#auraPallys + 1] = name
	end
	for _, auraID in ipairs(PP_AURA_PRECEDENCE) do
		local assignee, bestRank, bestTalent = nil, 0, 0
		for _, name in ipairs(auraPallys) do
			local info = ppAuraSkills[name] and ppAuraSkills[name][auraID]
			if info and info.rank >= bestRank and info.talent >= bestTalent then
				assignee, bestRank, bestTalent = name, info.rank, info.talent
			end
		end
		if assignee then
			for i = #auraPallys, 1, -1 do
				if auraPallys[i] == assignee then
					table.remove(auraPallys, i)
				end
			end
			ppAura[assignee] = auraID
			if assignee == myName then
				PPWriteThroughAura(auraID)
			end
			PPSend("AASSIGN " .. assignee .. " " .. auraID)
		end
	end

	addon.RefreshAssign()
	addon.QueueScan()
	return true
end

-- Setup UI (dark gamepad panel) ----------------------------------

local ROW_H = 30
local ROW_GAP = 3
local PANEL_W = 360
local setupButtons = {}
local setupLayout = {}   -- ordered headers/rows for the relayout pass
local setupCursorY = 0

local GOLD = { 0.95, 0.78, 0.28 }
local MUTED = { 0.62, 0.60, 0.56 }
local ONCOL = { 0.35, 0.85, 0.45 }
local OFFCOL = { 0.50, 0.48, 0.46 }
local ROW_IDLE = { 1, 1, 1, 0.045 }
local ROW_HOVER = { 0.95, 0.78, 0.28, 0.16 }

local TOGGLE_ICONS = {
	watchRF = "Interface\\Icons\\Spell_Holy_SealOfFury",
	selfWarn = "Interface\\Icons\\INV_Misc_PocketWatch_01",
	showSolo = "Interface\\Icons\\Spell_Holy_DevotionAura",
	watchPets = "Interface\\Icons\\Ability_Hunter_BeastTaming",
	watchOutsiders = "Interface\\Icons\\Spell_Holy_FistOfJustice",
	showHud = "Interface\\Icons\\Spell_Holy_HolyGuidance",
	hideHealthy = "Interface\\Icons\\Spell_Holy_PowerWordShield",
	sound = "Interface\\Icons\\Spell_Holy_Silence",
	centerText = "Interface\\Icons\\INV_Misc_Note_01",
	combatOnly = "Interface\\Icons\\Ability_Warrior_OffensiveStance",
	tankAggro = "Interface\\Icons\\Ability_Warrior_DefensiveStance",
	locked = "Interface\\Icons\\INV_Misc_Key_03",
	reset = "Interface\\Icons\\INV_Misc_Map_01",
	close = "Interface\\Icons\\Spell_Holy_HolyBolt",
	mode = "Interface\\Icons\\Spell_Magic_GreaterBlessingofKings",
	assign = "Interface\\Icons\\Spell_Holy_PrayerOfHealing02",
}

local function BlessingList()
	local list = {}
	for id, name in pairs(blessingNames) do
		if name then
			list[#list + 1] = { id = id, name = name }
		end
	end
	table.sort(list, function(a, b) return a.id < b.id end)
	return list
end

local function CycleBlessing(key)
	local list = BlessingList()
	if #list == 0 then
		return
	end
	local cur = DB[key]
	local idx = 1
	for i, v in ipairs(list) do
		if v.id == cur then
			idx = i
			break
		end
	end
	idx = idx + 1
	if idx > #list then
		idx = 1
	end
	DB[key] = list[idx].id
	addon.RefreshSetup()
	addon.RefreshAssign()
	addon.QueueScan()
end

local function CycleSelfWarn()
	local cur = SelfWarn()
	local idx = 0
	for i, v in ipairs(SELF_WARN_STEPS) do
		if v == cur then
			idx = i
			break
		end
	end
	idx = idx + 1
	if idx > #SELF_WARN_STEPS then
		idx = 1
	end
	DB.selfWarn = SELF_WARN_STEPS[idx]
	addon.RefreshSetup()
	addon.QueueScan()
end

local function Paint(tex, color)
	tex:SetColorTexture(unpack(color))
end

local function MakeHeader(parent, text)
	local label = parent:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
	label:SetPoint("TOPLEFT", 16, setupCursorY)
	label:SetText(text)
	label:SetTextColor(unpack(GOLD))
	setupCursorY = setupCursorY - 14
	local line = parent:CreateTexture(nil, "ARTWORK")
	line:SetHeight(1)
	line:SetPoint("TOPLEFT", 16, setupCursorY + 3)
	line:SetPoint("TOPRIGHT", -16, setupCursorY + 3)
	line:SetColorTexture(GOLD[1], GOLD[2], GOLD[3], 0.22)
	setupCursorY = setupCursorY - 4
	setupLayout[#setupLayout + 1] = { type = "header", label = label, line = line }
end

local function PaintFocus(btn, on)
	if not btn then
		return
	end
	Paint(btn.bg, on and ROW_HOVER or ROW_IDLE)
	btn.accent:SetColorTexture(GOLD[1], GOLD[2], GOLD[3], on and 0.95 or 0.0)
end

-- col: 0 full width, 1 left, 2 right (same row as previous left)
-- role: "tail" is the right-hand landing pad for a full-width control
local function MakeRow(parent, index, kind, key, title, col, role)
	col = col or 0
	role = role or "full"
	local width, x
	if col == 0 then
		width, x = PANEL_W - 32, 16
	elseif col == 1 then
		width, x = 160, 16
	else
		width, x = 160, 184
	end
	local btn = CreateFrame("Button", "PallyCueSetupBtn" .. index, parent)
	btn:SetSize(width, ROW_H)
	btn:SetPoint("TOPLEFT", x, setupCursorY)
	btn:EnableMouse(true)
	btn:RegisterForClicks("AnyUp")

	btn.bg = btn:CreateTexture(nil, "BACKGROUND")
	btn.bg:SetAllPoints()
	Paint(btn.bg, ROW_IDLE)

	btn.accent = btn:CreateTexture(nil, "BORDER")
	btn.accent:SetWidth(3)
	btn.accent:SetPoint("TOPLEFT")
	btn.accent:SetPoint("BOTTOMLEFT")
	btn.accent:SetColorTexture(GOLD[1], GOLD[2], GOLD[3], 0.0)

	btn.icon = btn:CreateTexture(nil, "ARTWORK")
	btn.icon:SetSize(22, 22)
	btn.icon:SetPoint("LEFT", 8, 0)
	btn.icon:SetTexCoord(0.08, 0.92, 0.08, 0.92)

	btn.label = btn:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
	btn.label:SetPoint("LEFT", btn.icon, "RIGHT", 8, 0)
	btn.label:SetPoint("RIGHT", col == 0 and -100 or -34, 0)
	btn.label:SetJustifyH("LEFT")
	btn.label:SetText(title)

	btn.value = btn:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
	btn.value:SetPoint("RIGHT", -10, 0)
	btn.value:SetJustifyH("RIGHT")

	btn.kind, btn.key, btn.title, btn.role = kind, key, title, role
	btn.OnCancelClick = function()
		parent:Hide()
	end
	btn:SetScript("OnEnter", function(self)
		PaintFocus(self, true)
		PaintFocus(self.pair, true)
	end)
	btn:SetScript("OnLeave", function(self)
		PaintFocus(self, false)
		PaintFocus(self.pair, false)
	end)
	btn:SetScript("OnClick", function()
		if kind == "cycle" then
			CycleBlessing(key)
		elseif kind == "warn" then
			CycleSelfWarn()
		elseif kind == "toggle" then
			DB[key] = not DB[key]
			if key == "locked" or key == "hideHealthy" then
				addon.ApplyPosition()
			end
			addon.RefreshSetup()
			addon.QueueScan()
		elseif kind == "mode" then
			DB.mode = (DB.mode == "advanced") and "simple" or "advanced"
			if DB.mode == "advanced" then
				addon.PPSeed()
				addon.PPRequestState()
			end
			addon.RefreshSetup()
			addon.QueueScan()
		elseif kind == "assign" then
			addon.ToggleAssign()
		elseif kind == "reset" then
			DB.point, DB.relPoint, DB.x, DB.y = "CENTER", "CENTER", 180, -40
			addon.ApplyPosition()
		elseif kind == "close" then
			parent:Hide()
		end
	end)

	if role == "tail" then
		btn.icon:Hide()
		btn.label:SetText("")
		btn.label:SetPoint("LEFT", 8, 0)
	end

	if col ~= 1 then
		setupCursorY = setupCursorY - ROW_H - ROW_GAP
	end
	if role ~= "tail" then
		setupControls[key or ("row" .. index)] = btn
		setupLayout[#setupLayout + 1] = { type = "row", btn = btn, x = x, col = col }
	end
	setupButtons[#setupButtons + 1] = btn
	return btn
end

-- Full-width control split into two column-aligned nodes so ConsolePort
-- D-pad down from either options column can land on it (center-based nav
-- treats a single wide row as sideways from a half-width button).
local function MakeSpanRow(parent, leadIndex, tailIndex, kind, key, title)
	local lead = MakeRow(parent, leadIndex, kind, key, title, 1, "lead")
	local tail = MakeRow(parent, tailIndex, kind, key, title, 2, "tail")
	lead.pair, tail.pair = tail, lead
	-- Merge into one layout row spanning both columns.
	local item = setupLayout[#setupLayout]
	item.btn, item.lead, item.tail = nil, lead, tail
	return lead, tail
end

function addon.SetupConsolePort()
	if not ConsolePort or not ConsolePort.AddInterfaceCursorFrame then
		return
	end

	-- Setup panel hooks (existing behavior)
	local f = PallyCueSetup
	if not f.cpHooked then
		f.cpHooked = true
		f:HookScript("OnShow", function(frame)
			if PallyCueSetupDim then
				PallyCueSetupDim:Show()
			end
			-- pcall: a ConsolePort error must never abort the Show().
			local ok, err = pcall(function()
				ConsolePort:AddInterfaceCursorFrame(frame)
				local first = addon.SetupFirstButton()
				if first then
					if ConsolePort.SetCursorNode then
						ConsolePort:SetCursorNode(first, nil, true)
					elseif ConsolePort.SetCursorNodeIfActive then
						ConsolePort:SetCursorNodeIfActive(first)
					end
				end
			end)
			if not ok then
				print("[PallyCue] ConsolePort setup hook error:", err)
			end
		end)
		f:HookScript("OnHide", function(frame)
			if PallyCueSetupDim then
				PallyCueSetupDim:Hide()
			end
			pcall(ConsolePort.RemoveInterfaceCursorFrame, ConsolePort, frame)
		end)
	end

	-- Assignments panel hooks (advanced mode)
	local fa = PallyCueAssign
	if fa and not fa.cpHooked then
		fa.cpHooked = true
		fa:HookScript("OnShow", function(frame)
			local ok, err = pcall(function()
				ConsolePort:AddInterfaceCursorFrame(frame)
				local first = addon.AssignFirstButton()
				if first then
					if ConsolePort.SetCursorNode then
						ConsolePort:SetCursorNode(first, nil, true)
					elseif ConsolePort.SetCursorNodeIfActive then
						ConsolePort:SetCursorNodeIfActive(first)
					end
				end
			end)
			if not ok then
				print("[PallyCue] ConsolePort assign hook error:", err)
			end
		end)
		fa:HookScript("OnHide", function(frame)
			pcall(ConsolePort.RemoveInterfaceCursorFrame, ConsolePort, frame)
		end)
	end

	-- Raid cursor integration is handled by RaidCursorUnit() in
	-- ArmButton (reads ConsolePortRaidCursor's "cursorunit" attribute
	-- every scan cycle) and the PreClick guard that skips
	-- SelectOrSelfBlessing() when the raid cursor is active.
end

function addon.BuildSetup()
	local f = PallyCueSetup
	if f.built then
		return
	end
	f.built = true
	f:SetSize(PANEL_W, 380)
	f:SetFrameLevel(20)
	wipe(setupButtons)
	wipe(setupLayout)
	setupCursorY = 0

	if not f.CloseButton then
		local close = CreateFrame("Button", "PallyCueSetupCloseButton", f)
		close:SetSize(22, 22)
		close:SetPoint("TOPRIGHT", -8, -8)
		close:EnableMouse(true)
		close:RegisterForClicks("AnyUp")
		close.bg = close:CreateTexture(nil, "BACKGROUND")
		close.bg:SetAllPoints()
		close.bg:SetColorTexture(1, 1, 1, 0.06)
		close.label = close:CreateFontString(nil, "OVERLAY", "GameFontNormal")
		close.label:SetPoint("CENTER", 0, 1)
		close.label:SetText("X")
		close.label:SetTextColor(unpack(GOLD))
		close:SetScript("OnEnter", function(self)
			self.bg:SetColorTexture(GOLD[1], GOLD[2], GOLD[3], 0.22)
			self.label:SetTextColor(1, 1, 1)
		end)
		close:SetScript("OnLeave", function(self)
			self.bg:SetColorTexture(1, 1, 1, 0.06)
			self.label:SetTextColor(unpack(GOLD))
		end)
		close:SetScript("OnClick", function()
			f:Hide()
		end)
		close.OnCancelClick = function()
			f:Hide()
		end
		f.CloseButton = close
	end

	if not _G.PallyCueSetupDim then
		local dim = CreateFrame("Frame", "PallyCueSetupDim", UIParent)
		dim:SetAllPoints()
		dim:SetFrameStrata("DIALOG")
		dim:SetFrameLevel(1)
		dim:EnableMouse(false)
		dim:Hide()
		local shade = dim:CreateTexture(nil, "BACKGROUND")
		shade:SetAllPoints()
		shade:SetColorTexture(0, 0, 0, 0.45)
	end

	local bg = f:CreateTexture(nil, "BACKGROUND")
	bg:SetAllPoints()
	bg:SetColorTexture(0.08, 0.08, 0.10, 0.97)

	local function Stroke(p1, p2, w, h)
		local t = f:CreateTexture(nil, "BORDER")
		t:SetColorTexture(GOLD[1], GOLD[2], GOLD[3], 0.75)
		t:SetPoint(p1)
		t:SetPoint(p2)
		if w then
			t:SetWidth(w)
		end
		if h then
			t:SetHeight(h)
		end
	end
	Stroke("TOPLEFT", "TOPRIGHT", nil, 2)
	Stroke("BOTTOMLEFT", "BOTTOMRIGHT", nil, 1)
	Stroke("TOPLEFT", "BOTTOMLEFT", 1, nil)
	Stroke("TOPRIGHT", "BOTTOMRIGHT", 1, nil)

	local title = f:CreateFontString(nil, "OVERLAY", "GameFontNormal")
	title:SetPoint("TOP", 0, -10)
	title:SetText("PallyCue")
	title:SetTextColor(unpack(GOLD))

	local sub = f:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
	sub:SetPoint("TOP", title, "BOTTOM", 0, 0)
	sub:SetText("Blessing setup")

	setupCursorY = -36

	-- Blessings section first; its content depends on the mode (set via
	-- visibility below): Simple shows the category rows, Advanced shows
	-- the entry into the full assignment UI. Mode lives right under it.
	-- Span rows only: ConsolePort's directional nav treats a full-width
	-- row as sideways when arriving from a half-width node.
	-- One BLESSINGS section: the Mode row, and the Assignments entry that
	-- always opens the second window — simple blessings in Simple mode,
	-- the full assignment UI in Advanced mode.
	MakeHeader(f, "BLESSINGS")
	MakeSpanRow(f, 22, 23, "mode", "mode", "Mode")
	MakeSpanRow(f, 24, 25, "assign", "assign", "Assignments")

	MakeHeader(f, "OPTIONS")
	MakeSpanRow(f, 14, 16, "warn", "selfWarn", "Self warn")
	MakeRow(f, 4, "toggle", "watchRF", "Righteous Fury", 1)
	MakeRow(f, 5, "toggle", "hideHealthy", "Hide if healthy", 2)
	MakeRow(f, 6, "toggle", "showSolo", "Show solo", 1)
	MakeRow(f, 7, "toggle", "sound", "Sound", 2)
	MakeRow(f, 8, "toggle", "watchPets", "Watch pets", 1)
	MakeRow(f, 9, "toggle", "centerText", "Center text", 2)
	MakeRow(f, 18, "toggle", "watchOutsiders", "Watch target", 1)
	MakeRow(f, 13, "toggle", "tankAggro", "Tank aggro", 2)

	MakeHeader(f, "HUD")
	MakeSpanRow(f, 20, 21, "toggle", "showHud", "Show HUD")
	MakeRow(f, 10, "toggle", "combatOnly", "Only in combat", 1)
	MakeRow(f, 11, "toggle", "locked", "Lock frame", 2)
	MakeSpanRow(f, 12, 15, "reset", "reset", "Reset HUD")

	setupCursorY = setupCursorY - 6
	local hint = f:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
	hint:SetPoint("TOP", 0, setupCursorY)
	hint:SetText("D-pad  ·  A change  ·  B close")
	f.hintText = hint

	f:SetHeight(24 - setupCursorY)

	addon.SetupConsolePort()
end

-- Reposition rows top-to-bottom so hidden rows leave no gaps. Half-width
-- rows created as col 1 + col 2 pairs share one visual line.
local function LayoutSetup()
	local f = PallyCueSetup
	local y = -36
	local i = 1
	while i <= #setupLayout do
		local item = setupLayout[i]
		if item.type == "header" then
			item.label:ClearAllPoints()
			item.label:SetPoint("TOPLEFT", 16, y)
			item.line:ClearAllPoints()
			item.line:SetPoint("TOPLEFT", 16, y - 11)
			item.line:SetPoint("TOPRIGHT", -16, y - 11)
			y = y - 18
		elseif item.lead then
			-- Span row: two halves, one line.
			item.lead:ClearAllPoints()
			item.lead:SetPoint("TOPLEFT", 16, y)
			item.tail:ClearAllPoints()
			item.tail:SetPoint("TOPLEFT", 184, y)
			y = y - ROW_H - ROW_GAP
		elseif item.col == 1 and setupLayout[i + 1] and setupLayout[i + 1].col == 2 then
			-- Paired half-width rows share one line.
			local other = setupLayout[i + 1]
			item.btn:ClearAllPoints()
			item.btn:SetPoint("TOPLEFT", 16, y)
			other.btn:ClearAllPoints()
			other.btn:SetPoint("TOPLEFT", 184, y)
			y = y - ROW_H - ROW_GAP
			i = i + 1
		else
			item.btn:ClearAllPoints()
			item.btn:SetPoint("TOPLEFT", item.x, y)
			y = y - ROW_H - ROW_GAP
		end
		i = i + 1
	end
	y = y - 6
	if f.hintText then
		f.hintText:ClearAllPoints()
		f.hintText:SetPoint("TOP", 0, y)
	end
	f:SetHeight(24 - y)
end

function addon.SetupFirstButton()
	for _, btn in ipairs(setupButtons) do
		if btn:IsShown() then
			return btn
		end
	end
	return setupButtons[1]
end

function addon.RefreshSetup()
	if not PallyCueSetup.built then
		return
	end
	for _, btn in ipairs(setupButtons) do
		local tail = btn.role == "tail"
		local lead = btn.role == "lead"
		if btn.kind == "cycle" then
			btn.label:SetText(tail and "" or btn.title)
			btn.value:SetText((tail or not lead) and (blessingNames[DB[btn.key]] or "?") or "")
			btn.value:SetTextColor(unpack(GOLD))
			btn.icon:SetTexture(blessingIcons[DB[btn.key]] or "Interface\\Icons\\INV_Misc_QuestionMark")
		elseif btn.kind == "warn" then
			btn.label:SetText(tail and "" or btn.title)
			btn.value:SetText((tail or not lead) and (SelfWarn() .. "s") or "")
			btn.value:SetTextColor(unpack(GOLD))
			btn.icon:SetTexture(TOGGLE_ICONS.selfWarn)
		elseif btn.kind == "toggle" then
			local on = DB[btn.key]
			btn.label:SetText(tail and "" or btn.title)
			btn.value:SetText((tail or not lead) and (on and "ON" or "OFF") or "")
			btn.value:SetTextColor(unpack(on and ONCOL or OFFCOL))
			btn.icon:SetTexture(TOGGLE_ICONS[btn.key] or "Interface\\Icons\\INV_Misc_QuestionMark")
		elseif btn.kind == "mode" then
			btn.label:SetText(tail and "" or btn.title)
			btn.value:SetText((tail or not lead) and addon.PPStatusText() or "")
			btn.value:SetTextColor(unpack(DB.mode == "advanced" and ONCOL or OFFCOL))
			btn.icon:SetTexture(TOGGLE_ICONS.mode)
		elseif btn.kind == "assign" then
			btn.label:SetText(tail and "" or btn.title)
			btn.value:SetText((tail or not lead) and "Open" or "")
			btn.value:SetTextColor(unpack(GOLD))
			btn.icon:SetTexture(TOGGLE_ICONS.assign)
		elseif btn.kind == "reset" then
			btn.label:SetText(tail and "" or "Reset HUD")
			btn.value:SetText("")
			btn.icon:SetTexture(TOGGLE_ICONS.reset)
		elseif btn.kind == "close" then
			btn.label:SetText("Close")
			btn.value:SetText("")
			btn.icon:SetTexture(TOGGLE_ICONS.close)
		end
		if tail then
			btn.icon:Hide()
		end
	end
	LayoutSetup()
end

function addon.ToggleSetup()
	addon.BuildSetup()
	if PallyCueSetup:IsShown() then
		PallyCueSetup:Hide()
	else
		PallyCueAssign:Hide()
		addon.RefreshSetup()
		PallyCueSetup:Show()
		if PallyCueSetupDim then
			PallyCueSetupDim:Show()
		end
		addon.SetupConsolePort()
	end
end

-- Assignments menu (advanced mode) -------------------------------
-- Pad-native replacement for the PallyPower grid. One paladin per page
-- (a list, never a grid): cycle blessings per class, broadcast live.
-- Leaders also edit other paladins' pages and run Suggest, a faithful
-- port of PallyPower's AutoAssign. Works standalone.

local assignRows = {}    -- [classID] = { btn, count }
local assignSimpleRows = {} -- mode "simple": category blessing rows
local assignBuilt = false
local assignCursorY = 0
local assignSub
local assignStatus
local assignHint
local assignPallyRow
local assignSuggestRow
local assignPallys = {}  -- ordered paladin names for the page switcher
local assignPage = 1

local function AssignReverseTable()
	local reverse = {}
	for token, id in pairs(PPClassTable()) do
		reverse[id] = token
	end
	return reverse
end

local function AssignClassLabel(classID)
	local token = AssignReverseTable()[classID]
	if token == "PET" then
		return "Pets"
	end
	if token and LOCALIZED_CLASS_NAMES_MALE then
		return LOCALIZED_CLASS_NAMES_MALE[token] or token
	end
	return "Class " .. tostring(classID)
end

local function AssignClassColor(classID)
	local token = AssignReverseTable()[classID]
	local c = token and RAID_CLASS_COLORS and RAID_CLASS_COLORS[token]
	if c then
		return { c.r, c.g, c.b }
	end
	return { 0.55, 0.55, 0.55 }
end

local function AssignCurrentPally()
	return assignPallys[assignPage] or myName
end

local function AssignCanLead()
	return (not PPInGroup()) or IsRaidAssistant(myName) or false
end

-- Editing another paladin's rows: mirror + broadcast only (their own
-- addon is the source of truth for them); self goes through
-- SetClassAssignment, which also persists and writes through.
function addon.SetPaladinAssignment(pally, classID, id)
	if not pally or not classID then
		return
	end
	if pally == myName then
		return addon.SetClassAssignment(classID, id)
	end
	if InCombatLockdown() or not CanEditPaladin(pally) then
		return
	end
	id = (id and id > 0) and id or 0
	ppMirror[pally] = ppMirror[pally] or {}
	ppMirror[pally][classID] = id
	PPSend("ASSIGN " .. pally .. " " .. classID .. " " .. id)
	addon.RefreshAssign()
	addon.QueueScan()
end

local function CycleAssignmentFor(pally, classID)
	if InCombatLockdown() or not pally then
		return
	end
	if not CanEditPaladin(pally) then
		return
	end
	-- Only offer blessings this paladin can cast (when synced);
	-- unknown paladins get the full list, optimistic but harmless.
	local skills = ppSkills[pally]
	local order = { 0 }
	for _, v in ipairs(BlessingList()) do
		if not skills or (skills[v.id] and skills[v.id].rank > 0) then
			order[#order + 1] = v.id
		end
	end
	local cur = (ppMirror[pally] or {})[classID] or 0
	local idx = 1
	for i, id in ipairs(order) do
		if id == cur then
			idx = i
			break
		end
	end
	idx = idx + 1
	if idx > #order then
		idx = 1
	end
	if pally == myName then
		addon.SetClassAssignment(classID, order[idx])
	else
		addon.SetPaladinAssignment(pally, classID, order[idx])
	end
end

local function CycleAssignPage()
	if #assignPallys == 0 then
		return
	end
	assignPage = assignPage % #assignPallys + 1
	addon.BuildAssign()
	addon.RefreshAssign()
end

local function AssignGoBack()
	PallyCueAssign:Hide()
	addon.ToggleSetup()
end

local function NewAssignButton(parent, name)
	local btn = CreateFrame("Button", name, parent)
	btn:SetSize(PANEL_W - 32, ROW_H)
	btn:EnableMouse(true)
	btn:RegisterForClicks("AnyUp")

	btn.bg = btn:CreateTexture(nil, "BACKGROUND")
	btn.bg:SetAllPoints()
	Paint(btn.bg, ROW_IDLE)

	btn.accent = btn:CreateTexture(nil, "BORDER")
	btn.accent:SetWidth(3)
	btn.accent:SetPoint("TOPLEFT")
	btn.accent:SetPoint("BOTTOMLEFT")
	btn.accent:SetColorTexture(GOLD[1], GOLD[2], GOLD[3], 0.9)

	btn.icon = btn:CreateTexture(nil, "ARTWORK")
	btn.icon:SetSize(22, 22)
	btn.icon:SetPoint("LEFT", 8, 0)
	btn.icon:SetTexCoord(0.08, 0.92, 0.08, 0.92)

	btn.label = btn:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
	btn.label:SetPoint("LEFT", btn.icon, "RIGHT", 8, 0)
	btn.label:SetPoint("RIGHT", -140, 0)
	btn.label:SetJustifyH("LEFT")

	btn.value = btn:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
	btn.value:SetPoint("RIGHT", -10, 0)
	btn.value:SetJustifyH("RIGHT")

	btn:SetScript("OnEnter", function(self)
		Paint(self.bg, ROW_HOVER)
	end)
	btn:SetScript("OnLeave", function(self)
		Paint(self.bg, ROW_IDLE)
	end)
	-- ConsolePort cancel (B) goes back, same as the Back row.
	btn.OnCancelClick = AssignGoBack
	return btn
end

local function MakeAssignRow(parent, classID)
	local btn = NewAssignButton(parent, "PallyCueAssignBtn" .. classID)
	btn.accent:SetColorTexture(unpack(AssignClassColor(classID)))
	btn.label:SetText(AssignClassLabel(classID))
	btn.classID = classID
	btn:SetScript("OnClick", function()
		CycleAssignmentFor(AssignCurrentPally(), classID)
	end)
	return btn
end

function addon.BuildAssign()
	local f = PallyCueAssign

	if not assignBuilt then
		assignBuilt = true

		-- Same chrome as the setup panel: dark bg, gold strokes, title.
		local bg = f:CreateTexture(nil, "BACKGROUND")
		bg:SetAllPoints()
		bg:SetColorTexture(0.08, 0.08, 0.10, 0.97)

		local function Stroke(p1, p2, w, h)
			local t = f:CreateTexture(nil, "BORDER")
			t:SetColorTexture(GOLD[1], GOLD[2], GOLD[3], 0.75)
			t:SetPoint(p1)
			t:SetPoint(p2)
			if w then
				t:SetWidth(w)
			end
			if h then
				t:SetHeight(h)
			end
		end
		Stroke("TOPLEFT", "TOPRIGHT", nil, 2)
		Stroke("BOTTOMLEFT", "BOTTOMRIGHT", nil, 1)
		Stroke("TOPLEFT", "BOTTOMLEFT", 1, nil)
		Stroke("TOPRIGHT", "BOTTOMRIGHT", 1, nil)

		local title = f:CreateFontString(nil, "OVERLAY", "GameFontNormal")
		title:SetPoint("TOP", 0, -10)
		title:SetText("PallyCue")
		title:SetTextColor(unpack(GOLD))

		assignSub = f:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
		assignSub:SetPoint("TOP", title, "BOTTOM", 0, 0)
		assignSub:SetText("Raid assignments")

		assignStatus = f:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
		assignStatus:SetPoint("TOPRIGHT", -34, -12)
		assignStatus:SetJustifyH("RIGHT")

		if not f.CloseButton then
			local close = CreateFrame("Button", "PallyCueAssignCloseButton", f)
			close:SetSize(22, 22)
			close:SetPoint("TOPRIGHT", -8, -8)
			close:EnableMouse(true)
			close:RegisterForClicks("AnyUp")
			close.bg = close:CreateTexture(nil, "BACKGROUND")
			close.bg:SetAllPoints()
			close.bg:SetColorTexture(1, 1, 1, 0.06)
			close.label = close:CreateFontString(nil, "OVERLAY", "GameFontNormal")
			close.label:SetPoint("CENTER", 0, 1)
			close.label:SetText("X")
			close.label:SetTextColor(unpack(GOLD))
			close:SetScript("OnEnter", function(self)
				self.bg:SetColorTexture(GOLD[1], GOLD[2], GOLD[3], 0.22)
				self.label:SetTextColor(1, 1, 1)
			end)
			close:SetScript("OnLeave", function(self)
				self.bg:SetColorTexture(1, 1, 1, 0.06)
				self.label:SetTextColor(unpack(GOLD))
			end)
			close:SetScript("OnClick", AssignGoBack)
			close.OnCancelClick = AssignGoBack
			f.CloseButton = close
		end

		-- Back control in the header, matching the X button's style.
		if not f.BackButton then
			local back = CreateFrame("Button", "PallyCueAssignBackButton", f)
			back:SetSize(22, 22)
			back:SetPoint("TOPLEFT", 8, -8)
			back:EnableMouse(true)
			back:RegisterForClicks("AnyUp")
			back.bg = back:CreateTexture(nil, "BACKGROUND")
			back.bg:SetAllPoints()
			back.bg:SetColorTexture(1, 1, 1, 0.06)
			back.label = back:CreateFontString(nil, "OVERLAY", "GameFontNormal")
			back.label:SetPoint("CENTER", 0, 1)
			back.label:SetText("<")
			back.label:SetTextColor(unpack(GOLD))
			back:SetScript("OnEnter", function(self)
				self.bg:SetColorTexture(GOLD[1], GOLD[2], GOLD[3], 0.22)
				self.label:SetTextColor(1, 1, 1)
			end)
			back:SetScript("OnLeave", function(self)
				self.bg:SetColorTexture(1, 1, 1, 0.06)
				self.label:SetTextColor(unpack(GOLD))
			end)
			back:SetScript("OnClick", AssignGoBack)
			back.OnCancelClick = AssignGoBack
			f.BackButton = back
		end

		-- If the panel disappears without going through Back (Esc), take
		-- the dim layer down with it unless setup is showing.
		f:HookScript("OnHide", function()
			if PallyCueSetupDim and not PallyCueSetup:IsShown() then
				PallyCueSetupDim:Hide()
			end
		end)

		assignPallyRow = NewAssignButton(f, "PallyCueAssignPally")
		assignPallyRow.icon:SetTexture(TOGGLE_ICONS.mode)
		assignPallyRow.label:SetText("Paladin")
		assignPallyRow:SetScript("OnClick", CycleAssignPage)

		assignSuggestRow = NewAssignButton(f, "PallyCueAssignSuggest")
		assignSuggestRow.icon:SetTexture(TOGGLE_ICONS.assign)
		assignSuggestRow.label:SetText("Suggest assignments")
		assignSuggestRow:SetScript("OnClick", function()
			local ok, reason = addon.SuggestAssignments()
			if not ok and reason == "nosync" then
				print("PallyCue: Suggest needs synced paladins — waiting for their PallyPower/PallyCue state.")
			end
		end)

		-- Simple-mode content: the four category blessing rows.
		local simpleDefs = {
			{ "melee", "Melee" },
			{ "caster", "Caster" },
			{ "tank", "Tank" },
			{ "healer", "Healer" },
		}
		for _, def in ipairs(simpleDefs) do
			local btn = NewAssignButton(f, "PallyCueAssignSimple" .. def[1])
			btn.key = def[1]
			btn.label:SetText(def[2])
			btn:SetScript("OnClick", function()
				CycleBlessing(def[1])
			end)
			assignSimpleRows[#assignSimpleRows + 1] = btn
		end
	end

	if DB.mode == "simple" then
		-- Simple window: category blessings only.
		assignPallyRow:Hide()
		assignSuggestRow:Hide()
		for i = 1, PP_MAX_CLASS do
			local btn = _G["PallyCueAssignBtn" .. i]
			if btn then
				btn:Hide()
			end
		end
		wipe(assignRows)
		assignCursorY = -36
		for _, btn in ipairs(assignSimpleRows) do
			btn:ClearAllPoints()
			btn:SetPoint("TOPLEFT", 16, assignCursorY)
			btn:Show()
			assignCursorY = assignCursorY - ROW_H - ROW_GAP
		end
	else
		-- Advanced window: the full assignment UI.
		for _, btn in ipairs(assignSimpleRows) do
			btn:Hide()
		end

		local tbl = PPClassTable()
		assignPallys = addon.PPPaladinList()
		if assignPage > #assignPallys then
			assignPage = 1
		end

		local counts = {}
		local units = PPInRaid() and raidUnits or partyUnits
		for _, unit in ipairs(units) do
			if UnitExists(unit) then
				local isPet = unit:find("pet") and true or false
				local id
				if isPet then
					id = tbl.PET
				else
					local _, class = UnitClass(unit)
					id = class and tbl[class]
				end
				if id then
					counts[id] = (counts[id] or 0) + 1
				end
			end
		end

		local ordered = {}
		for id in pairs(counts) do
			ordered[#ordered + 1] = id
		end
		if #ordered == 0 then
			-- Solo: let the player pre-assign every class of this flavor.
			for token, id in pairs(tbl) do
				if token ~= "PET" or DB.watchPets then
					ordered[#ordered + 1] = id
				end
			end
		end
		table.sort(ordered)

		assignCursorY = -36
		assignPallyRow:ClearAllPoints()
		assignPallyRow:SetPoint("TOPLEFT", 16, assignCursorY)
		assignPallyRow:Show()
		assignCursorY = assignCursorY - ROW_H - ROW_GAP

		wipe(assignRows)
		for _, classID in ipairs(ordered) do
			local btn = _G["PallyCueAssignBtn" .. classID] or MakeAssignRow(f, classID)
			btn:ClearAllPoints()
			btn:SetPoint("TOPLEFT", 16, assignCursorY)
			btn:Show()
			assignRows[classID] = { btn = btn, count = counts[classID] }
			assignCursorY = assignCursorY - ROW_H - ROW_GAP
		end
		-- Hide rows from a previous (larger) group that no longer apply.
		for i = 1, PP_MAX_CLASS do
			local btn = _G["PallyCueAssignBtn" .. i]
			if btn and not assignRows[i] then
				btn:Hide()
			end
		end

		if AssignCanLead() then
			assignSuggestRow:ClearAllPoints()
			assignSuggestRow:SetPoint("TOPLEFT", 16, assignCursorY)
			assignSuggestRow:Show()
			assignCursorY = assignCursorY - ROW_H - ROW_GAP
		else
			assignSuggestRow:Hide()
		end
	end

	if not assignHint then
		assignHint = f:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
	end
	if DB.mode == "simple" then
		assignHint:SetText("A change · B back to setup")
	else
		local pally = AssignCurrentPally()
		assignHint:SetText(pally == myName
			and "A change · B back to setup · changes broadcast to the raid"
			or (CanEditPaladin(pally) and "Editing " .. pally .. " · changes broadcast" or pally .. " · read-only"))
	end
	assignHint:ClearAllPoints()
	assignHint:SetPoint("TOP", 0, assignCursorY - 2)
	assignCursorY = assignCursorY - 16

	f:SetFrameLevel(20)
	f:SetHeight(24 - assignCursorY)
end

function addon.RefreshAssign()
	if not assignBuilt then
		return
	end
	local simple = DB.mode == "simple"
	if assignSub then
		assignSub:SetText(simple and "Blessings" or "Raid assignments")
	end
	if assignStatus then
		assignStatus:SetText(simple and "" or addon.PPStatusText())
	end
	if simple then
		for _, btn in ipairs(assignSimpleRows) do
			local id = DB[btn.key]
			btn.value:SetText(blessingNames[id] or "?")
			btn.value:SetTextColor(unpack(GOLD))
			btn.icon:SetTexture(blessingIcons[id] or "Interface\\Icons\\INV_Misc_QuestionMark")
		end
		return
	end
	local pally = AssignCurrentPally()
	if assignPallyRow then
		local editable = CanEditPaladin(pally)
		local text = pally == myName and "You" or pally
		if #assignPallys > 1 then
			text = text .. string.format("  (%d/%d)", assignPage, #assignPallys)
		end
		assignPallyRow.value:SetText(text)
		assignPallyRow.value:SetTextColor(unpack(editable and GOLD or OFFCOL))
	end
	for classID, row in pairs(assignRows) do
		local btn = row.btn
		if btn:IsShown() then
			local id = (ppMirror[pally] or {})[classID] or 0
			local text = id > 0 and (blessingNames[id] or "?") or "None"
			if row.count and row.count > 0 then
				text = text .. "  ·  " .. row.count
			end
			btn.value:SetText(text)
			btn.value:SetTextColor(unpack(id > 0 and GOLD or OFFCOL))
			btn.icon:SetTexture(id > 0 and blessingIcons[id] or "Interface\\Icons\\INV_Misc_QuestionMark")
		end
	end
end

function addon.AssignFirstButton()
	if DB and DB.mode == "simple" then
		for _, btn in ipairs(assignSimpleRows) do
			if btn:IsShown() then
				return btn
			end
		end
	end
	if assignPallyRow and assignPallyRow:IsShown() then
		return assignPallyRow
	end
	for classID = 1, PP_MAX_CLASS do
		local row = assignRows[classID]
		if row and row.btn:IsShown() then
			return row.btn
		end
	end
	return nil
end

function addon.ToggleAssign()
	addon.BuildSetup() -- idempotent; guarantees the dim layer exists
	addon.BuildAssign()
	if PallyCueAssign:IsShown() then
		PallyCueAssign:Hide()
	else
		-- One panel at a time: the cursor should only see one surface.
		PallyCueSetup:Hide()
		addon.RefreshAssign()
		PallyCueAssign:Show()
		if PallyCueSetupDim then
			PallyCueSetupDim:Show()
		end
		addon.SetupConsolePort()
	end
end

-- Events ---------------------------------------------------------

local events = CreateFrame("Frame")
events:RegisterEvent("ADDON_LOADED")
events:SetScript("OnEvent", function(self, event, ...)
	addon[event](addon, ...)
end)

function addon:ADDON_LOADED(name)
	if name ~= "PallyCue" then
		return
	end
	PallyCueDB = CopyDefaults(defaults, PallyCueDB)
	DB = PallyCueDB
	addon.InitSpells()
	events:RegisterEvent("PLAYER_LOGIN")
	events:RegisterEvent("PLAYER_ENTERING_WORLD")
	events:RegisterEvent("GROUP_ROSTER_UPDATE")
	events:RegisterEvent("PLAYER_REGEN_ENABLED")
	events:RegisterEvent("PLAYER_REGEN_DISABLED")
	events:RegisterEvent("UNIT_AURA")
	events:RegisterEvent("UNIT_SPELLCAST_SUCCEEDED")
	events:RegisterEvent("SPELLS_CHANGED")
	events:RegisterEvent("UPDATE_BINDINGS")
	pcall(events.RegisterEvent, events, "PLAYER_ROLES_ASSIGNED")
	events:RegisterEvent("UNIT_TARGET")
	events:RegisterEvent("PLAYER_TARGET_CHANGED")
	events:RegisterEvent("UPDATE_MOUSEOVER_UNIT")
	pcall(events.RegisterEvent, events, "PLAYER_FOCUS_CHANGED")
	pcall(events.RegisterEvent, events, "UNIT_THREAT_SITUATION_UPDATE")
	events:RegisterEvent("CHAT_MSG_ADDON")
	if RegisterAddonMessagePrefix then
		pcall(RegisterAddonMessagePrefix, PP_PREFIX)
	end
end

function addon:PLAYER_LOGIN()
	myName = UnitName("player")
	enabled = select(2, UnitClass("player")) == "PALADIN"
	addon.PPScanSelf()
	addon.PPSeed()
	addon.PPRequestState()
	addon.ApplyPosition()
	addon.BindKeys()
	if enabled then
		PallyCueRebuff:SetScript("PreClick", function()
			if InCombatLockdown() then
				return
			end
			-- Recompute the blessing for the unit the button will
			-- actually cast on (raid cursor target wins).  This keeps
			-- buff and target in sync even if the last scan armed a
			-- spell for someone else.
			local unit = RaidCursorUnit() or armed.unit
			if unit and unit ~= "player" and not IsSelectUnit(unit) and CanBless(unit) then
				local _, class = UnitClass(unit)
				local id = BlessingIdFor(class, unit)
				local spell = BestSpell(id, unit, false)
				if spell then
					ArmButton({
						kind = "blessing",
						unit = unit,
						spell = spell,
						blessingId = id,
						state = "ok",
					})
					return
				end
			end
			if not RaidCursorUnit() and (not armed.spell or armed.unit == "player" or IsSelectUnit(armed.unit)) then
				ArmButton(SelectOrSelfBlessing())
			end
		end)
		HookRaidCursor()
		addon.QueueScan()
		C_Timer.NewTicker(1, function()
			if enabled then
				addon.Scan()
			end
		end)
	else
		PallyCueFrame:Hide()
		PallyCuePip:Hide()
	end
end

function addon:PLAYER_ENTERING_WORLD()
	zoneAt = GetTime()
	addon.QueueScan()
end

function addon:GROUP_ROSTER_UPDATE()
	local grouped = PPInGroup()
	if grouped and not lastGrouped then
		addon.PPRequestState()
	end
	lastGrouped = grouped
	addon.QueueScan()
end

function addon:PLAYER_REGEN_ENABLED()
	addon.Scan()
	addon.BindKeys()
	addon.ApplyPosition()
end

function addon:PLAYER_REGEN_DISABLED()
	addon.Scan()
end

function addon:UNIT_AURA(unit)
	if not unit then
		return
	end
	if unit == "player" or unit:find("^party") or unit:find("^raid") or unit:find("pet") then
		addon.QueueScan()
		return
	end
	if DB and DB.watchOutsiders and (unit == "target" or unit == "focus" or unit == "mouseover") then
		addon.QueueScan()
	end
end

function addon:UNIT_SPELLCAST_SUCCEEDED(unit)
	if unit == "player" then
		addon.QueueScan()
	end
end

function addon:SPELLS_CHANGED()
	addon.PPScanSelf()
	addon.QueueScan()
end

function addon:UPDATE_BINDINGS()
	addon.BindKeys()
end

function addon:PLAYER_ROLES_ASSIGNED()
	addon.QueueScan()
end

function addon:UNIT_TARGET()
	if DB and (DB.tankAggro or DB.watchOutsiders) then
		addon.QueueScan()
	end
end

function addon:PLAYER_TARGET_CHANGED()
	if DB and DB.watchOutsiders then
		addon.QueueScan()
	end
end

function addon:UPDATE_MOUSEOVER_UNIT()
	if DB and DB.watchOutsiders then
		addon.QueueScan()
	end
end

function addon:PLAYER_FOCUS_CHANGED()
	if DB and DB.watchOutsiders then
		addon.QueueScan()
	end
end

function addon:UNIT_THREAT_SITUATION_UPDATE()
	if DB and DB.tankAggro then
		addon.QueueScan()
	end
end

SLASH_PALLYCUE1 = "/pallycue"
SLASH_PALLYCUE2 = "/pc"
SlashCmdList.PALLYCUE = function(msg)
	msg = (msg or ""):gsub("^%s+", ""):gsub("%s+$", ""):lower()
	if msg == "scan" then
		addon.Scan()
	elseif msg == "assign" then
		addon.ToggleAssign()
	elseif msg == "status" then
		local assigned = 0
		for _, id in pairs(DB and DB.assign or {}) do
			if id and id > 0 then
				assigned = assigned + 1
			end
		end
		print("PallyCue enabled=", tostring(enabled),
			"mode=", DB and DB.mode,
			"sync=", addon.PPStatusText(),
			"assignedClasses=", assigned,
			"watchOutsiders=", DB and tostring(DB.watchOutsiders),
			"armed=", armed.spell, "on", armed.unit,
			"raidCursor=", RaidCursorUnit(),
			"macro=", armed.macro,
			"btnShown=", PallyCueRebuff and PallyCueRebuff:IsShown(),
			"attr=", PallyCueRebuff and PallyCueRebuff:GetAttribute("macrotext"))
	elseif msg == "reset" then
		DB.point, DB.relPoint, DB.x, DB.y = "CENTER", "CENTER", 180, -40
		addon.ApplyPosition()
	else
		addon.ToggleSetup()
	end
end
