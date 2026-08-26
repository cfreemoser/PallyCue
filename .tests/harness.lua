-- Load the real addon against the mocked client and expose test helpers.

local wow = require("wow_api")

local function repo_root()
	local candidates = { "PallyCue.lua", "../PallyCue.lua" }
	for _, path in ipairs(candidates) do
		local fh = io.open(path, "r")
		if fh then
			fh:close()
			if path == "PallyCue.lua" then
				return "."
			end
			return ".."
		end
	end
	error("cannot find PallyCue.lua; run busted from the repository root")
end

local harness = {
	wow = wow,
	root = repo_root(),
}

local function load_addon()
	_G.PallyCue = nil
	_G.PallyCueDB = nil
	dofile(harness.root .. "/PallyCue.lua")
end

local function healthy_self_buffs()
	wow.add_aura("player", { name = "Devotion Aura" })
	wow.add_aura("player", { name = "Seal of Righteousness" })
	wow.add_blessing("player", wow.BLESSING.Might, { greater = true })
end

function harness.setup(opts)
	opts = opts or {}
	wow.install()
	wow.reset()
	wow.apply_project(opts.project or "wrath")
	load_addon()

	local player = opts.player or {}
	wow.set_player({
		name = player.name or "Freemoser",
		class = player.class or "PALADIN",
		level = player.level or 80,
		role = player.role,
	})

	if opts.raid then
		wow.set_raid(opts.raid)
	elseif opts.party then
		wow.set_party(opts.party)
	end

	if opts.symbols ~= nil then
		wow.set_symbols(opts.symbols)
	end
	if opts.known then
		wow.set_known(opts.known)
	end

	if opts.db then
		_G.PallyCueDB = opts.db
	end

	PallyCue:ADDON_LOADED("PallyCue")

	local db = _G.PallyCueDB
	db.watchRF = opts.watchRF or false
	if opts.watchOutsiders ~= nil then
		db.watchOutsiders = opts.watchOutsiders
	else
		db.watchOutsiders = false
	end
	if opts.mode then
		db.mode = opts.mode
	end
	if opts.assign then
		db.assign = opts.assign
	end

	if opts.healthy ~= false then
		healthy_self_buffs()
	end

	PallyCue:PLAYER_LOGIN()
	return PallyCue, db
end

function harness.receive(message, sender, distribution)
	PallyCue:CHAT_MSG_ADDON("PLPWR", message, distribution or "RAID", sender or "Alice")
end

function harness.problems()
	PallyCue.BuildRoster()
	return PallyCue.CollectProblems()
end

function harness.blessing_problems(problems)
	problems = problems or harness.problems()
	local out = {}
	for _, p in ipairs(problems) do
		if p.kind == "blessing" or p.kind == "greater" then
			out[#out + 1] = p
		end
	end
	return out
end

function harness.find(problems, pred)
	for _, p in ipairs(problems) do
		if pred(p) then
			return p
		end
	end
	return nil
end

function harness.self_message(skills, assign)
	-- skills: 6x two-char rank/talent, assign: up to 11 class chars
	skills = skills or "919191919191"
	assign = assign or string.rep("n", 11)
	return "SELF " .. skills .. "@" .. assign
end

function harness.aself_message(skills, assign)
	skills = skills or "10101010101010"
	assign = assign or "0"
	return "ASELF " .. skills .. "@" .. assign
end

return harness
