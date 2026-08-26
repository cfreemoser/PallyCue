local harness = require("harness")

local function blessing_for(class, unit)
	local problems = harness.problems()
	local p = harness.find(problems, function(row)
		return row.kind == "blessing" and row.class == class and (not unit or row.unit == unit)
	end)
	return p
end

describe("PLPWR message parsing", function()
	local addon

	before_each(function()
		addon = harness.setup({
			mode = "advanced",
			raid = {
				{ name = "Alice", class = "PALADIN", rank = 1 },
				{ name = "Bob", class = "MAGE" },
			},
		})
	end)

	it("ignores a different addon prefix", function()
		addon:CHAT_MSG_ADDON("NOTPLPWR", "SELF 91nnnnnnnnnn@33333333333", "RAID", "Alice")
		assert.are.equal("Advanced · standalone", addon.PPStatusText())
	end)

	it("ignores whispers", function()
		addon:CHAT_MSG_ADDON("PLPWR", "SELF 91nnnnnnnnnn@33333333333", "WHISPER", "Alice")
		assert.are.equal("Advanced · standalone", addon.PPStatusText())
	end)

	it("ignores the player's own broadcasts", function()
		addon:CHAT_MSG_ADDON("PLPWR", "SELF 91nnnnnnnnnn@33333333333", "RAID", "Freemoser")
		assert.are.equal("Advanced · standalone", addon.PPStatusText())
	end)

	it("records a peer SELF snapshot", function()
		harness.receive(harness.self_message("919191nnnnnn", "n2n1n3nnnnn"), "Alice")
		assert.are.equal("Advanced · synced (1)", addon.PPStatusText())
	end)

	it("does not crash on a truncated SELF payload", function()
		harness.receive("SELF ", "Alice")
		harness.receive("SELF not-a-payload", "Alice")
		assert.are.equal("Advanced · standalone", addon.PPStatusText())
	end)

	it("applies ASSIGN from the sender to that paladin", function()
		harness.receive("ASSIGN Alice 7 1", "Alice")
		-- Alice assigned herself Wisdom on mages; our own cue is unchanged.
		assert.are.equal("Advanced · synced (1)", addon.PPStatusText())
	end)

	it("applies ASSIGN from an assistant onto the player", function()
		harness.receive("ASSIGN Freemoser 7 2", "Alice")
		local mage = blessing_for("MAGE", "raid3")
		assert.is_not_nil(mage)
		assert.are.equal(2, mage.blessingId)
	end)

	it("rejects ASSIGN from a non-assistant editing someone else", function()
		harness.setup({
			mode = "advanced",
			raid = {
				{ name = "Alice", class = "PALADIN", rank = 0 },
				{ name = "Bob", class = "MAGE" },
			},
		})
		harness.receive("ASSIGN Freemoser 7 2", "Alice")
		local mage = blessing_for("MAGE", "raid3")
		assert.is_not_nil(mage)
		assert.are.equal(1, mage.blessingId) -- simple-mode caster fallback
	end)

	it("FREEASSIGN YES lets a non-assistant edit that paladin", function()
		harness.setup({
			mode = "advanced",
			raid = {
				{ name = "Alice", class = "PALADIN", rank = 0 },
				{ name = "Bob", class = "MAGE" },
			},
		})
		harness.receive("FREEASSIGN YES", "Alice")
		harness.receive("ASSIGN Alice 7 4", "Mallory")
		assert.are.equal("Advanced · synced (1)", PallyCue.PPStatusText())
	end)

	it("MASSIGN writes every class for that paladin", function()
		harness.receive("MASSIGN Alice 2", "Alice")
		assert.are.equal("Advanced · synced (1)", addon.PPStatusText())
	end)

	it("NASSIGN overrides the class blessing for one player", function()
		harness.receive("ASSIGN Freemoser 7 1", "Alice")
		harness.receive("NASSIGN Freemoser 7 Bob 3", "Alice")
		local mage = blessing_for("MAGE", "raid3")
		assert.is_not_nil(mage)
		assert.are.equal(3, mage.blessingId)
	end)

	it("CLEAR from an assistant wipes the mirror", function()
		harness.receive(harness.self_message(nil, "33333333333"), "Alice")
		harness.receive("ASSIGN Freemoser 7 2", "Alice")
		assert.are.equal("Advanced · synced (1)", addon.PPStatusText())
		harness.receive("CLEAR", "Alice")
		assert.are.equal("Advanced · standalone", addon.PPStatusText())
		local mage = blessing_for("MAGE", "raid3")
		assert.is_not_nil(mage)
		assert.are.equal(1, mage.blessingId)
	end)

	it("CLEAR from a non-assistant is ignored", function()
		harness.setup({
			mode = "advanced",
			raid = {
				{ name = "Alice", class = "PALADIN", rank = 0 },
				{ name = "Bob", class = "MAGE" },
			},
		})
		harness.receive(harness.self_message(nil, "33333333333"), "Alice")
		assert.are.equal("Advanced · synced (1)", PallyCue.PPStatusText())
		harness.receive("CLEAR", "Alice")
		assert.are.equal("Advanced · synced (1)", PallyCue.PPStatusText())
	end)

	it("REQ is answered with SELF and ASELF", function()
		harness.wow.messages() -- already captured login traffic
		local before = #harness.wow.plpwr()
		harness.receive("REQ", "Alice")
		local sent = harness.wow.plpwr()
		local selfMsg, aselfMsg
		for i = before + 1, #sent do
			if sent[i]:find("^SELF ") then
				selfMsg = sent[i]
			elseif sent[i]:find("^ASELF ") then
				aselfMsg = sent[i]
			end
		end
		assert.is_not_nil(selfMsg)
		assert.is_not_nil(aselfMsg)
		assert.is_not_nil(selfMsg:match("^SELF ([0-9n]*)@([0-9n]*)"))
	end)

	it("AASSIGN from an assistant cues that aura on us", function()
		harness.receive("AASSIGN Freemoser 3", "Alice")
		local problems = harness.problems()
		local aura = harness.find(problems, function(p)
			return p.kind == "aura"
		end)
		assert.is_not_nil(aura)
		assert.are.equal("Concentration Aura", aura.spell)
		assert.are.equal("missing", aura.state)
	end)

	it("SetClassAssignment broadcasts ASSIGN", function()
		addon.SetClassAssignment(7, 2)
		assert.is_not_nil(harness.wow.sent("ASSIGN Freemoser 7 2"))
		local mage = blessing_for("MAGE", "raid3")
		assert.are.equal(2, mage.blessingId)
	end)
end)
