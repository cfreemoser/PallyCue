local harness = require("harness")

local function blessings()
	return harness.blessing_problems()
end

describe("rebuff target selection", function()
	local function member(class, unit)
		return harness.find(blessings(), function(p)
			return p.kind == "blessing" and p.class == class and (not unit or p.unit == unit)
		end)
	end

	it("picks Blessing of Wisdom on a mage with no blessing", function()
		harness.setup({
			party = { { name = "Archmage", class = "MAGE" } },
		})
		local mage = member("MAGE", "party1")
		assert.is_not_nil(mage)
		assert.are.equal(1, mage.blessingId)
		assert.are.equal("missing", mage.state)
	end)

	it("picks Blessing of Might on a non-tank warrior", function()
		harness.setup({
			party = { { name = "Arms", class = "WARRIOR" } },
		})
		local warrior = member("WARRIOR")
		assert.is_not_nil(warrior)
		assert.are.equal(2, warrior.blessingId)
	end)

	it("picks Blessing of Kings on a tank warrior", function()
		harness.setup({
			party = { { name = "Prot", class = "WARRIOR", role = "TANK" } },
		})
		local warrior = member("WARRIOR")
		assert.is_not_nil(warrior)
		assert.are.equal(3, warrior.blessingId)
	end)

	it("picks Blessing of Wisdom on a priest healer", function()
		harness.setup({
			party = { { name = "Holy", class = "PRIEST" } },
		})
		local priest = member("PRIEST")
		assert.is_not_nil(priest)
		assert.are.equal(1, priest.blessingId)
	end)

	it("does not cue a blessing that is already present", function()
		harness.setup({
			party = { { name = "Archmage", class = "MAGE" } },
		})
		harness.wow.add_blessing("party1", 1, { greater = true, remain = 1500 })
		assert.are.equal(0, #blessings())
	end)

	it("flags an expiring greater blessing", function()
		harness.setup({
			party = { { name = "Archmage", class = "MAGE" } },
		})
		harness.wow.add_blessing("party1", 1, { greater = true, remain = 60 })
		local mage = harness.find(blessings(), function(p)
			return p.kind == "blessing" and p.class == "MAGE"
		end)
		assert.is_not_nil(mage)
		assert.are.equal("expiring", mage.state)
	end)

	it("skips dead units as a cast target", function()
		harness.setup({
			party = { { name = "Archmage", class = "MAGE", dead = true } },
		})
		local list = blessings()
		assert.are.equal(0, #list)
	end)

	it("marks out-of-range members instead of arming a cast", function()
		harness.setup({
			party = { { name = "Archmage", class = "MAGE" } },
		})
		harness.wow.set_out_of_range("party1")
		local list = blessings()
		assert.are.equal(1, #list)
		assert.are.equal("range", list[1].state)
	end)

	it("promotes a class-wide Greater when several members need it", function()
		harness.setup({
			party = {
				{ name = "MageA", class = "MAGE" },
				{ name = "MageB", class = "MAGE" },
			},
		})
		local list = blessings()
		local greater = harness.find(list, function(p)
			return p.kind == "greater"
		end)
		assert.is_not_nil(greater)
		assert.are.equal("MAGE", greater.class)
		assert.are.equal(2, greater.count)
	end)

	it("uses the advanced class assignment instead of the heuristic", function()
		harness.setup({
			mode = "advanced",
			party = { { name = "Archmage", class = "MAGE" } },
		})
		PallyCue.SetClassAssignment(7, 2) -- mages → Might
		local mage = harness.find(blessings(), function(p)
			return p.kind == "blessing" and p.class == "MAGE"
		end)
		assert.is_not_nil(mage)
		assert.are.equal(2, mage.blessingId)
	end)

	it("falls back to the simple heuristic for an unassigned class", function()
		harness.setup({
			mode = "advanced",
			party = { { name = "Archmage", class = "MAGE" } },
		})
		local mage = harness.find(blessings(), function(p)
			return p.kind == "blessing" and p.class == "MAGE"
		end)
		assert.is_not_nil(mage)
		assert.are.equal(1, mage.blessingId)
	end)

	it("applies a per-player NASSIGN over the class assignment", function()
		harness.setup({
			mode = "advanced",
			raid = {
				{ name = "Alice", class = "PALADIN", rank = 1 },
				{ name = "Archmage", class = "MAGE" },
			},
		})
		harness.receive("ASSIGN Freemoser 7 1", "Alice")
		harness.receive("NASSIGN Freemoser 7 Archmage 3", "Alice")
		local mage = harness.find(harness.problems(), function(p)
			return p.kind == "blessing" and p.class == "MAGE"
		end)
		assert.is_not_nil(mage)
		assert.are.equal(3, mage.blessingId)
	end)

	it("includes a watched outsider who is not in the group", function()
		harness.setup({
			watchOutsiders = true,
			party = { { name = "Arms", class = "WARRIOR" } },
		})
		harness.wow.add_blessing("party1", 2, { greater = true, remain = 1500 })
		harness.wow.set_unit("target", {
			name = "Visitor",
			class = "MAGE",
			isPlayer = true,
		})
		local list = blessings()
		local outsider = harness.find(list, function(p)
			return p.unit == "target"
		end)
		assert.is_not_nil(outsider)
		assert.are.equal(1, outsider.blessingId)
		assert.is_true(outsider.priority == nil or outsider.priority >= 10)
	end)
end)
