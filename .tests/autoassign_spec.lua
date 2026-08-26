local harness = require("harness")

local function assigns_for(name)
	local found = {}
	for _, msg in ipairs(harness.wow.plpwr()) do
		local who, classID, blessing = msg:match("^ASSIGN (%S+) (%d+) (%d+)$")
		if who == name then
			found[tonumber(classID)] = tonumber(blessing)
		end
	end
	return found
end

local function auras()
	local found = {}
	for _, msg in ipairs(harness.wow.plpwr()) do
		local who, auraID = msg:match("^AASSIGN (%S+) (%d+)$")
		if who then
			found[who] = tonumber(auraID)
		end
	end
	return found
end

describe("AutoAssign port", function()
	it("assigns Kings to every present class with one Wrath paladin", function()
		local addon = harness.setup({
			mode = "advanced",
			raid = {
				{ name = "Tank", class = "WARRIOR", role = "TANK" },
				{ name = "Boomkin", class = "DRUID" },
				{ name = "Archmage", class = "MAGE" },
			},
		})
		local ok, reason = addon.SuggestAssignments()
		assert.is_true(ok)
		assert.is_nil(reason)
		local mine = assigns_for("Freemoser")
		-- Wrath 1-paladin template: every class → Kings (3)
		assert.are.equal(3, mine[1])  -- WARRIOR
		assert.are.equal(3, mine[4])  -- DRUID
		assert.are.equal(3, mine[5])  -- PALADIN (us)
		assert.are.equal(3, mine[7])  -- MAGE
		assert.is_nil(mine[2])        -- no rogue present
		assert.are.equal(3, _G.PallyCueDB.assign[7])
	end)

	it("splits the Wrath 2-paladin template by skill, myName first", function()
		local addon = harness.setup({
			mode = "advanced",
			raid = {
				{ name = "Alice", class = "PALADIN", rank = 0 },
				{ name = "Arms", class = "WARRIOR" },
				{ name = "Archmage", class = "MAGE" },
			},
		})
		-- Match our scanned ranks (greater Wisdom/Might = 5, Kings/Sanc = 1)
		-- so equal-skill ties go to myName, who is first in the paladin list.
		harness.receive(harness.self_message("50501010nnnn", "nnnnnnnnnnn"), "Alice")
		harness.receive(harness.aself_message(), "Alice")
		assert.is_true(addon.SuggestAssignments())

		local me = assigns_for("Freemoser")
		local her = assigns_for("Alice")
		-- Wrath 2: warrior {Might, Kings}, mage {Wisdom, Kings}
		-- Equal skill → first paladin (us) takes the first blessing.
		assert.are.equal(2, me[1])
		assert.are.equal(3, her[1])
		assert.are.equal(1, me[7])
		assert.are.equal(3, her[7])
	end)

	it("gives Wisdom to the paladin with the higher Wisdom rank", function()
		local addon = harness.setup({
			mode = "advanced",
			raid = {
				{ name = "Alice", class = "PALADIN", rank = 0 },
				{ name = "Archmage", class = "MAGE" },
			},
		})
		-- Alice rank 9 Wisdom, we report ~5 from known greater ranks.
		harness.receive(harness.self_message("91nnnnnnnnnn", "nnnnnnnnnnn"), "Alice")
		harness.receive(harness.aself_message(), "Alice")
		-- Wait, 91 is rank 9 talent 1 for blessing 1 only; rest nn.
		-- She should still beat us on Wisdom. Might/Kings she has no skill.
		assert.is_true(addon.SuggestAssignments())
		local me = assigns_for("Freemoser")
		local her = assigns_for("Alice")
		assert.are.equal(1, her[7]) -- mage Wisdom → Alice
		assert.are.equal(3, me[7])  -- mage Kings → us
	end)

	it("distributes auras Devotion then Concentration then Retribution", function()
		local addon = harness.setup({
			mode = "advanced",
			raid = {
				{ name = "Alice", class = "PALADIN", rank = 0 },
			},
		})
		harness.receive(harness.self_message(), "Alice")
		harness.receive(harness.aself_message(), "Alice")
		assert.is_true(addon.SuggestAssignments())
		local a = auras()
		-- Equal rank/talent: the later paladin in the list wins each aura.
		-- List is Freemoser, Alice → Alice takes Devotion (1), we take Concentration (3).
		assert.are.equal(1, a.Alice)
		assert.are.equal(3, a.Freemoser)
	end)

	it("gives a solo paladin Devotion", function()
		local addon = harness.setup({
			mode = "advanced",
			party = { { name = "Archmage", class = "MAGE" } },
		})
		assert.is_true(addon.SuggestAssignments())
		assert.are.equal(1, auras().Freemoser)
	end)

	it("broadcasts CLEAR before the new plan when grouped", function()
		local addon = harness.setup({
			mode = "advanced",
			raid = { { name = "Archmage", class = "MAGE" } },
		})
		local before = #harness.wow.plpwr()
		assert.is_true(addon.SuggestAssignments())
		local msgs = harness.wow.plpwr()
		assert.are.equal("CLEAR", msgs[before + 1])
	end)

	it("refuses to run without raid assist while grouped", function()
		local addon = harness.setup({
			mode = "advanced",
			raid = { { name = "Alice", class = "PALADIN", rank = 2 } },
		})
		-- Make us rank 0: rebuild as a follow-up by swapping leader.
		-- UnitIsGroupLeader("player") is rank>=2 on our roster row.
		-- Re-setup with us not leading is easier via a fresh raid where we
		-- overwrite roster rank after setup.
		harness.wow.state().roster[1].rank = 0
		local ok = addon.SuggestAssignments()
		assert.is_false(ok)
	end)

	it("refuses to run in combat lockdown", function()
		local addon = harness.setup({ mode = "advanced" })
		harness.wow.set_combat_lockdown(true)
		assert.is_false(addon.SuggestAssignments())
	end)

	it("uses the Vanilla 1-paladin template when that flavor is loaded", function()
		local addon = harness.setup({
			project = "vanilla",
			mode = "advanced",
			raid = {
				{ name = "Arms", class = "WARRIOR" },
				{ name = "Holy", class = "PRIEST" },
				{ name = "Archmage", class = "MAGE" },
			},
		})
		assert.is_true(addon.SuggestAssignments())
		local me = assigns_for("Freemoser")
		-- Vanilla 1: warrior {4 Salvation}, priest {3 Kings, 1 Wisdom}, mage {4}
		assert.are.equal(4, me[1])
		assert.are.equal(3, me[3])
		assert.are.equal(4, me[7])
	end)
end)
