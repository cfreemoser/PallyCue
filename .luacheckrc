std = "lua51"
max_line_length = false
exclude_files = {
	".tests/",
	".luacheckrc",
}

-- Keep 111/113 live: those are the typo-in-API-name checks.
-- The rest matches the WeakAuras / BigWigs addon baseline.
ignore = {
	"11./SLASH_.*",
	"11./BINDING_.*",
	"211", -- unused local
	"212", -- unused argument
	"213", -- unused loop variable
	"231", -- set but never accessed
	"241", -- mutated but never accessed
	"311", -- unused assigned value
	"42.", -- shadowing
	"43.", -- upvalue shadowing
	"542", -- empty if branch
}

globals = {
	"_G",
	"PallyCue",
	"PallyCueDB",
	"BINDING_HEADER_PALLYCUE",
	"BINDING_NAME_PALLYCUE_REBUFF",
	"SLASH_PALLYCUE1",
	"SLASH_PALLYCUE2",
	"SlashCmdList",
	-- XML frames / optional PallyPower tables the addon writes fields on
	"PallyCueSetup",
	"PallyCueAssign",
	"PallyPower_Assignments",
	"PallyPower_AuraAssignments",
}

read_globals = {
	-- Lua / FrameXML helpers
	"bit",
	"wipe",
	"strsplit",
	"tinsert",
	"unpack",
	"LibStub",

	-- Project / flavor
	"WOW_PROJECT_ID",
	"WOW_PROJECT_CLASSIC",
	"WOW_PROJECT_BURNING_CRUSADE_CLASSIC",
	"WOW_PROJECT_WRATH_CLASSIC",
	"MAX_PARTY_MEMBERS",
	"MAX_RAID_MEMBERS",
	"RAID_CLASS_COLORS",
	"LOCALIZED_CLASS_NAMES_MALE",
	"SOUNDKIT",
	"ChatTypeInfo",

	-- Frames created by PallyCue.xml (or by the addon at runtime)
	"UIParent",
	"UISpecialFrames",
	"UIErrorsFrame",
	"RaidWarningFrame",
	"PallyCueFrame",
	"PallyCueRebuff",
	"PallyCueRebuffIcon",
	"PallyCueRebuffBorder",
	"PallyCueRebuffCount",
	"PallyCueLabel",
	"PallyCueTimer",
	"PallyCuePip",
	"PallyCueSetupDim",
	"ConsolePort",
	"ConsolePortRaidCursor",

	-- C_* namespaces
	"C_Timer",

	-- WoW API used by PallyCue.lua
	"CreateFrame",
	"GetSpellInfo",
	"IsSpellKnown",
	"GetItemCount",
	"GetTime",
	"GetRealmName",
	"GetBindingKey",
	"GetUnitName",
	"GetNumGroupMembers",
	"GetNumPartyMembers",
	"GetNumRaidMembers",
	"GetRaidRosterInfo",
	"GetPartyAssignment",
	"GetPartyLeaderIndex",
	"ClearOverrideBindings",
	"SetOverrideBindingClick",
	"InCombatLockdown",
	"IsInGroup",
	"IsInRaid",
	"IsInInstance",
	"IsSpellInRange",
	"PlaySound",
	"UIFrameFlash",
	"RaidNotice_AddMessage",
	"RegisterAddonMessagePrefix",
	"SendAddonMessage",
	"UnitAffectingCombat",
	"UnitAura",
	"UnitCanAssist",
	"UnitCanAttack",
	"UnitClass",
	"UnitExists",
	"UnitGUID",
	"UnitGroupRolesAssigned",
	"UnitInParty",
	"UnitInRaid",
	"UnitIsConnected",
	"UnitIsDead",
	"UnitIsDeadOrGhost",
	"UnitIsFriend",
	"UnitIsGroupLeader",
	"UnitIsPartyLeader",
	"UnitIsPlayer",
	"UnitIsUnit",
	"UnitLevel",
	"UnitName",
	"UnitThreatSituation",
}
