-- Headless WoW Classic API used by PallyCue tests.
-- Enough FrameXML / unit / comms surface to load PallyCue.lua and drive
-- PLPWR, rebuff selection, and AutoAssign without the game client.

local wow = {}

local state

local SPELLS = {
	[19742] = "Blessing of Wisdom",
	[19740] = "Blessing of Might",
	[20217] = "Blessing of Kings",
	[20911] = "Blessing of Sanctuary",
	[1038] = "Blessing of Salvation",
	[19977] = "Blessing of Light",
	[25894] = "Greater Blessing of Wisdom",
	[25782] = "Greater Blessing of Might",
	[25898] = "Greater Blessing of Kings",
	[25899] = "Greater Blessing of Sanctuary",
	[25895] = "Greater Blessing of Salvation",
	[25890] = "Greater Blessing of Light",
	[25780] = "Righteous Fury",
	[465] = "Devotion Aura",
	[7294] = "Retribution Aura",
	[19746] = "Concentration Aura",
	[19876] = "Shadow Resistance Aura",
	[19888] = "Frost Resistance Aura",
	[19891] = "Fire Resistance Aura",
	[20218] = "Sanctity Aura",
	[32223] = "Crusader Aura",
	[20164] = "Seal of Justice",
	[20165] = "Seal of Light",
	[20166] = "Seal of Wisdom",
	[21084] = "Seal of Righteousness",
	[21082] = "Seal of the Crusader",
	[20375] = "Seal of Command",
	[31801] = "Seal of Vengeance",
	[31892] = "Seal of Blood",
	[348700] = "Seal of the Martyr",
	[348704] = "Seal of Corruption",
	-- rank variants used by BestSpell / PPRankOf
	[48936] = "Blessing of Wisdom",
	[48935] = "Blessing of Wisdom",
	[27142] = "Blessing of Wisdom",
	[25290] = "Blessing of Wisdom",
	[19854] = "Blessing of Wisdom",
	[19853] = "Blessing of Wisdom",
	[19852] = "Blessing of Wisdom",
	[19850] = "Blessing of Wisdom",
	[48932] = "Blessing of Might",
	[48931] = "Blessing of Might",
	[27140] = "Blessing of Might",
	[25291] = "Blessing of Might",
	[19838] = "Blessing of Might",
	[19837] = "Blessing of Might",
	[19836] = "Blessing of Might",
	[19835] = "Blessing of Might",
	[19834] = "Blessing of Might",
	[48938] = "Greater Blessing of Wisdom",
	[48937] = "Greater Blessing of Wisdom",
	[27143] = "Greater Blessing of Wisdom",
	[25918] = "Greater Blessing of Wisdom",
	[48934] = "Greater Blessing of Might",
	[48933] = "Greater Blessing of Might",
	[27141] = "Greater Blessing of Might",
	[25916] = "Greater Blessing of Might",
	[27144] = "Blessing of Light",
	[19979] = "Blessing of Light",
	[19978] = "Blessing of Light",
	[27168] = "Blessing of Sanctuary",
	[20914] = "Blessing of Sanctuary",
	[20913] = "Blessing of Sanctuary",
	[20912] = "Blessing of Sanctuary",
	[27145] = "Greater Blessing of Light",
	[27169] = "Greater Blessing of Sanctuary",
}

wow.SPELLS = SPELLS
wow.BLESSING = {
	Wisdom = 1,
	Might = 2,
	Kings = 3,
	Sanctuary = 4,
}
wow.BLESSING_NAME = {
	[1] = "Blessing of Wisdom",
	[2] = "Blessing of Might",
	[3] = "Blessing of Kings",
	[4] = "Blessing of Sanctuary",
}
wow.GREATER_NAME = {
	[1] = "Greater Blessing of Wisdom",
	[2] = "Greater Blessing of Might",
	[3] = "Greater Blessing of Kings",
	[4] = "Greater Blessing of Sanctuary",
}

local function unpack_compat(...)
	if unpack then
		return unpack(...)
	end
	return table.unpack(...)
end

local function new_state()
	return {
		time = 100000,
		realm = "Testrealm",
		combat_lockdown = false,
		in_instance = false,
		instance_type = "none",
		in_group = false,
		in_raid = false,
		symbols = 20,
		known = nil, -- nil = all spells known
		range = {}, -- [unit] = false to force out of range
		units = {},
		auras = {},
		roster = {}, -- raid/party info for GetRaidRosterInfo
		messages = {},
		timers = {},
		tickers = {},
		project = "wrath",
	}
end

local function guid_for(kind, name)
	return string.format("%s-0-0-0-0-%s", kind, tostring(name or "x"):gsub("%W", ""))
end

local methods = {}

function methods:Show()
	self._shown = true
end

function methods:Hide()
	self._shown = false
end

function methods:IsShown()
	return self._shown and true or false
end

function methods:SetParent(parent)
	self._parent = parent
end

function methods:GetParent()
	return self._parent
end

function methods:SetAlpha(a)
	self._alpha = a
end

function methods:SetScale(s)
	self._scale = s
end

function methods:SetSize(w, h)
	self._w, self._h = w, h
end

function methods:SetWidth(w)
	self._w = w
end

function methods:SetHeight(h)
	self._h = h
end

function methods:SetFrameLevel()
end

function methods:SetFrameStrata()
end

function methods:EnableMouse()
end

function methods:SetMovable(v)
	self._movable = v
end

function methods:SetClampedToScreen()
end

function methods:RegisterForDrag()
end

function methods:RegisterForClicks()
end

function methods:ClearAllPoints()
	self._points = {}
end

function methods:SetPoint(point, rel, relPoint, x, y)
	self._points[1] = { point, rel, relPoint, x, y }
end

function methods:GetPoint()
	local p = self._points[1] or { "CENTER", nil, "CENTER", 0, 0 }
	return p[1], p[2], p[3], p[4], p[5]
end

function methods:SetAllPoints()
end

function methods:SetAttribute(key, value)
	self._attr[key] = value
end

function methods:GetAttribute(key)
	return self._attr[key]
end

function methods:SetScript(hook, fn)
	self._scripts[hook] = fn
end

function methods:GetScript(hook)
	return self._scripts[hook]
end

function methods:HookScript(hook, fn)
	local prev = self._scripts[hook]
	self._scripts[hook] = function(...)
		if prev then
			prev(...)
		end
		fn(...)
	end
end

function methods:RegisterEvent(event)
	self._events[event] = true
end

function methods:UnregisterEvent(event)
	self._events[event] = nil
end

function methods:StartMoving()
end

function methods:StopMovingOrSizing()
end

function methods:SetText(text)
	self._text = text
end

function methods:GetText()
	return self._text
end

function methods:SetTextColor()
end

function methods:SetJustifyH()
end

function methods:SetTexture(tex)
	self._texture = tex
end

function methods:SetVertexColor()
end

function methods:SetTexCoord()
end

function methods:SetColorTexture()
end

function methods:CreateFontString(name)
	return wow.frame(name)
end

function methods:CreateTexture(name)
	return wow.frame(name)
end

function methods:Click()
	local fn = self._scripts.OnClick or self._scripts.PreClick
	if fn then
		fn(self)
	end
end

local frame_mt = { __index = methods }

function wow.frame(name, parent)
	local f = {
		_name = name,
		_parent = parent,
		_shown = false,
		_alpha = 1,
		_scale = 1,
		_w = 0,
		_h = 0,
		_points = {},
		_attr = {},
		_scripts = {},
		_events = {},
		_text = "",
	}
	setmetatable(f, frame_mt)
	if name then
		_G[name] = f
	end
	return f
end

local function unit(u)
	return state.units[u]
end

local function install_api()
	_G.unpack = _G.unpack or table.unpack

	_G.WOW_PROJECT_CLASSIC = 2
	_G.WOW_PROJECT_BURNING_CRUSADE_CLASSIC = 5
	_G.WOW_PROJECT_WRATH_CLASSIC = 11
	_G.MAX_PARTY_MEMBERS = 4
	_G.MAX_RAID_MEMBERS = 40

	-- Use 255ths so `string.format("%02x", c.r * 255)` is an integer on Lua 5.4+.
	local function rgb(r, g, b)
		return { r = r / 255, g = g / 255, b = b / 255 }
	end
	_G.RAID_CLASS_COLORS = {
		WARRIOR = rgb(199, 156, 110),
		PALADIN = rgb(245, 140, 186),
		HUNTER = rgb(171, 212, 115),
		ROGUE = rgb(255, 245, 105),
		PRIEST = rgb(255, 255, 255),
		DEATHKNIGHT = rgb(196, 31, 59),
		SHAMAN = rgb(0, 112, 222),
		MAGE = rgb(64, 199, 235),
		WARLOCK = rgb(135, 135, 237),
		DRUID = rgb(255, 125, 10),
	}
	_G.LOCALIZED_CLASS_NAMES_MALE = {
		WARRIOR = "Warrior",
		PALADIN = "Paladin",
		HUNTER = "Hunter",
		ROGUE = "Rogue",
		PRIEST = "Priest",
		DEATHKNIGHT = "Death Knight",
		SHAMAN = "Shaman",
		MAGE = "Mage",
		WARLOCK = "Warlock",
		DRUID = "Druid",
	}

	_G.SlashCmdList = _G.SlashCmdList or {}
	_G.UISpecialFrames = _G.UISpecialFrames or {}
	_G.ChatTypeInfo = { RAID_WARNING = { r = 1, g = 0.2, b = 0.2 } }
	_G.SOUNDKIT = { RAID_WARNING = 8959 }

	function _G.wipe(t)
		for k in pairs(t) do
			t[k] = nil
		end
		return t
	end

	function _G.strsplit(delimiter, str)
		local results = {}
		local startAt = 1
		while true do
			local i, j = string.find(str, delimiter, startAt, true)
			if not i then
				results[#results + 1] = string.sub(str, startAt)
				break
			end
			results[#results + 1] = string.sub(str, startAt, i - 1)
			startAt = j + 1
		end
		return unpack_compat(results)
	end

	function _G.tinsert(t, ...)
		return table.insert(t, ...)
	end

	function _G.CreateFrame(_, name, parent)
		return wow.frame(name, parent)
	end

	function _G.GetSpellInfo(id)
		if type(id) == "string" then
			return id, nil, "Interface\\Icons\\INV_Misc_QuestionMark"
		end
		local name = SPELLS[id]
		if name then
			return name, nil, "Interface\\Icons\\Spell_Holy_HolyBolt"
		end
		if not id then
			return nil
		end
		return "Spell" .. tostring(id), nil, "Interface\\Icons\\INV_Misc_QuestionMark"
	end

	function _G.IsSpellKnown(id)
		if not id then
			return false
		end
		if state.known then
			return state.known[id] and true or false
		end
		return true
	end

	function _G.GetItemCount(id)
		if id == 21177 then
			return state.symbols
		end
		return 0
	end

	function _G.GetTime()
		return state.time
	end

	function _G.GetRealmName()
		return state.realm
	end

	function _G.GetBindingKey()
		return nil
	end

	function _G.ClearOverrideBindings()
	end

	function _G.SetOverrideBindingClick()
	end

	function _G.InCombatLockdown()
		return state.combat_lockdown
	end

	function _G.IsInGroup()
		return state.in_group
	end

	function _G.IsInRaid()
		return state.in_raid
	end

	function _G.IsInInstance()
		return state.in_instance, state.instance_type
	end

	function _G.GetNumGroupMembers()
		if not state.in_group then
			return 0
		end
		return #state.roster
	end

	function _G.GetNumRaidMembers()
		if not state.in_raid then
			return 0
		end
		return #state.roster
	end

	function _G.GetNumPartyMembers()
		if not state.in_group or state.in_raid then
			return math.max(0, #state.roster - 1)
		end
		return math.max(0, #state.roster - 1)
	end

	function _G.GetRaidRosterInfo(i)
		local row = state.roster[i]
		if not row then
			return nil
		end
		return row.name, row.rank or 0, row.subgroup or 1, row.level or 80, row.className, row.class
	end

	function _G.GetPartyAssignment(assignment, u)
		local info = unit(u)
		return info and info.assignment == assignment or false
	end

	function _G.GetPartyLeaderIndex()
		if state.in_raid then
			return 0
		end
		for i, row in ipairs(state.roster) do
			if (row.rank or 0) >= 2 then
				if row.unit == "player" then
					return 0
				end
				local idx = row.unit and row.unit:match("^party(%d+)$")
				return tonumber(idx) or 0
			end
		end
		return 0
	end

	function _G.UnitExists(u)
		local info = unit(u)
		return info and info.exists ~= false
	end

	function _G.UnitName(u)
		local info = unit(u)
		return info and info.name or nil
	end

	function _G.GetUnitName(u)
		return _G.UnitName(u)
	end

	function _G.UnitClass(u)
		local info = unit(u)
		if not info or not info.class then
			return nil
		end
		local loc = _G.LOCALIZED_CLASS_NAMES_MALE[info.class] or info.class
		return loc, info.class
	end

	function _G.UnitLevel(u)
		local info = unit(u)
		return info and info.level or 1
	end

	function _G.UnitGUID(u)
		local info = unit(u)
		return info and info.guid or nil
	end

	function _G.UnitIsDead(u)
		local info = unit(u)
		return info and info.dead or false
	end

	function _G.UnitIsDeadOrGhost(u)
		return _G.UnitIsDead(u)
	end

	function _G.UnitIsConnected(u)
		local info = unit(u)
		if not info then
			return false
		end
		return info.connected ~= false
	end

	function _G.UnitIsPlayer(u)
		local info = unit(u)
		return info and info.isPlayer ~= false and not info.pet
	end

	function _G.UnitIsFriend(_, u)
		local info = unit(u)
		return info and not info.hostile
	end

	function _G.UnitCanAttack(_, u)
		local info = unit(u)
		return info and info.hostile or false
	end

	function _G.UnitCanAssist(_, u)
		local info = unit(u)
		return info and not info.hostile and info.exists ~= false
	end

	function _G.UnitIsUnit(a, b)
		if a == b then
			return true
		end
		local ua, ub = unit(a), unit(b)
		if not ua or not ub then
			return false
		end
		return ua.guid ~= nil and ua.guid == ub.guid
	end

	function _G.UnitInParty(u)
		if not state.in_group then
			return false
		end
		local me = unit("player")
		local info = unit(u)
		if u == "player" or (info and me and info.guid == me.guid) then
			return true
		end
		return unit(u) and unit(u).inGroup or false
	end

	function _G.UnitInRaid(u)
		if not state.in_raid then
			return nil
		end
		local info = unit(u)
		if not info then
			return nil
		end
		for i, row in ipairs(state.roster) do
			if row.name == info.name then
				return i
			end
		end
		return nil
	end

	function _G.UnitAffectingCombat(u)
		local info = unit(u)
		return info and info.combat or false
	end

	function _G.UnitGroupRolesAssigned(u)
		local info = unit(u)
		return info and info.role or "NONE"
	end

	function _G.UnitIsGroupLeader(u)
		local info = unit(u)
		if not info then
			return false
		end
		for _, row in ipairs(state.roster) do
			if row.name == info.name then
				return (row.rank or 0) >= 2
			end
		end
		return false
	end

	function _G.UnitIsPartyLeader(u)
		return _G.UnitIsGroupLeader(u)
	end

	function _G.UnitThreatSituation()
		return 0
	end

	function _G.IsSpellInRange(_, u)
		if state.range[u] == false then
			return 0
		end
		return 1
	end

	-- Official Classic clients use the modern UnitAura layout (no rank slot),
	-- which is what PallyCue unpacks: name, _, icon, _, duration, expiration.
	function _G.UnitAura(u, index)
		local list = state.auras[u] or {}
		local a = list[index]
		if not a then
			return nil
		end
		return a.name, a.icon, a.count or 1, a.dispelType, a.duration or 0,
			a.expiration or 0, a.caster, a.stealable, a.nameplateShowPersonal,
			a.spellId
	end

	function _G.PlaySound()
	end

	function _G.UIFrameFlash()
	end

	function _G.RaidNotice_AddMessage()
	end

	function _G.RegisterAddonMessagePrefix()
		return true
	end

	function _G.SendAddonMessage(prefix, message, distribution)
		state.messages[#state.messages + 1] = {
			prefix = prefix,
			message = message,
			distribution = distribution,
		}
	end

	_G.C_Timer = {
		After = function(_, fn)
			state.timers[#state.timers + 1] = fn
		end,
		NewTicker = function(_, fn)
			local ticker = { fn = fn, cancelled = false }
			ticker.Cancel = function()
				ticker.cancelled = true
			end
			state.tickers[#state.tickers + 1] = ticker
			return ticker
		end,
	}

	if not _G.UIParent then
		wow.frame("UIParent"):Show()
	end
	if not _G.UIErrorsFrame then
		local err = wow.frame("UIErrorsFrame")
		function err:AddMessage()
		end
	end
	if not _G.RaidWarningFrame then
		wow.frame("RaidWarningFrame")
	end
end

function wow.install()
	if not state then
		state = new_state()
	end
	install_api()
	wow.apply_project(state.project)
	return wow
end

function wow.apply_project(project)
	project = project or "wrath"
	state.project = project
	if project == "vanilla" then
		_G.WOW_PROJECT_ID = _G.WOW_PROJECT_CLASSIC
	elseif project == "tbc" then
		_G.WOW_PROJECT_ID = _G.WOW_PROJECT_BURNING_CRUSADE_CLASSIC
	else
		_G.WOW_PROJECT_ID = _G.WOW_PROJECT_WRATH_CLASSIC
	end
end

function wow.reset()
	state = new_state()
	install_api()
	wow.apply_project("wrath")
	wow.create_xml_frames()
	return state
end

function wow.state()
	return state
end

function wow.create_xml_frames()
	local names = {
		"PallyCueFrame",
		"PallyCueRebuff",
		"PallyCueRebuffIcon",
		"PallyCueRebuffBorder",
		"PallyCueRebuffCount",
		"PallyCueLabel",
		"PallyCueTimer",
		"PallyCuePip",
		"PallyCueSetup",
		"PallyCueAssign",
	}
	for _, name in ipairs(names) do
		local f = wow.frame(name, _G.UIParent)
		f:Hide()
	end
	_G.PallyCueRebuff:Show()
end

function wow.set_unit(token, spec)
	spec = spec or {}
	local info = {
		name = spec.name or token,
		class = spec.class,
		level = spec.level or 80,
		exists = spec.exists ~= false,
		dead = spec.dead or false,
		connected = spec.connected ~= false,
		hostile = spec.hostile or false,
		pet = spec.pet or false,
		isPlayer = spec.isPlayer,
		combat = spec.combat or false,
		role = spec.role or "NONE",
		assignment = spec.assignment,
		inGroup = spec.inGroup or false,
		guid = spec.guid or guid_for(spec.pet and "Pet" or "Player", spec.name or token),
	}
	if info.isPlayer == nil then
		info.isPlayer = not info.pet
	end
	state.units[token] = info
	state.auras[token] = state.auras[token] or {}
	return info
end

function wow.add_aura(token, aura)
	state.auras[token] = state.auras[token] or {}
	aura.icon = aura.icon or "Interface\\Icons\\Spell_Holy_HolyBolt"
	state.auras[token][#state.auras[token] + 1] = aura
end

function wow.clear_auras(token)
	state.auras[token] = {}
end

function wow.add_blessing(token, id, opts)
	opts = opts or {}
	local name = opts.greater and wow.GREATER_NAME[id] or wow.BLESSING_NAME[id]
	local remain = opts.remain
	local expiration = 0
	if remain then
		expiration = state.time + remain
	end
	wow.add_aura(token, {
		name = name,
		duration = opts.greater and 1800 or 600,
		expiration = expiration,
	})
end

function wow.set_player(spec)
	spec = spec or {}
	spec.name = spec.name or "Freemoser"
	spec.class = spec.class or "PALADIN"
	spec.inGroup = true
	local info = wow.set_unit("player", spec)
	return info
end

function wow.set_party(members)
	state.in_group = true
	state.in_raid = false
	state.roster = {
		{ name = state.units.player.name, rank = 2, class = "PALADIN", className = "Paladin", unit = "player" },
	}
	for i, spec in ipairs(members or {}) do
		local token = spec.unit or ("party" .. i)
		spec.inGroup = true
		wow.set_unit(token, spec)
		state.roster[#state.roster + 1] = {
			name = spec.name,
			rank = spec.rank or 0,
			class = spec.class,
			className = spec.class,
			unit = token,
		}
	end
end

function wow.set_raid(members)
	state.in_group = true
	state.in_raid = true
	state.roster = {}
	-- raid1 is the player
	local me = state.units.player
	wow.set_unit("raid1", {
		name = me.name,
		class = me.class,
		level = me.level,
		guid = me.guid,
		inGroup = true,
		role = me.role,
	})
	state.roster[1] = {
		name = me.name,
		rank = 2,
		class = me.class,
		className = me.class,
		unit = "raid1",
	}
	for i, spec in ipairs(members or {}) do
		local token = spec.unit or ("raid" .. (i + 1))
		spec.inGroup = true
		wow.set_unit(token, spec)
		state.roster[#state.roster + 1] = {
			name = spec.name,
			rank = spec.rank or 0,
			class = spec.class,
			className = spec.class,
			unit = token,
		}
	end
end

function wow.set_symbols(n)
	state.symbols = n
end

function wow.set_known(ids)
	state.known = {}
	for _, id in ipairs(ids) do
		state.known[id] = true
	end
end

function wow.set_out_of_range(token)
	state.range[token] = false
end

function wow.set_combat_lockdown(v)
	state.combat_lockdown = v and true or false
end

function wow.now()
	return state.time
end

function wow.advance(dt)
	state.time = state.time + (dt or 1)
end

function wow.flush()
	local timers = state.timers
	state.timers = {}
	for _, fn in ipairs(timers) do
		fn()
	end
end

function wow.messages()
	return state.messages
end

function wow.sent(needle)
	for _, m in ipairs(state.messages) do
		if m.message == needle or (needle and m.message:find(needle, 1, true)) then
			return m
		end
	end
	return nil
end

function wow.plpwr()
	local out = {}
	for _, m in ipairs(state.messages) do
		if m.prefix == "PLPWR" then
			out[#out + 1] = m.message
		end
	end
	return out
end

return wow
