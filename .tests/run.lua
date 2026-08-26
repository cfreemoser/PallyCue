-- Tiny busted-compatible runner so the specs can be executed with stock Lua
-- when busted itself is not installed. CI uses real busted.

local passed, failed = 0, 0
local befores = {}
local prefix = ""
local failures = {}

local function deep_equal(a, b)
	if a == b then
		return true
	end
	if type(a) ~= "table" or type(b) ~= "table" then
		return false
	end
	for k, v in pairs(a) do
		if not deep_equal(v, b[k]) then
			return false
		end
	end
	for k in pairs(b) do
		if a[k] == nil then
			return false
		end
	end
	return true
end

local function dump(v)
	if type(v) == "string" then
		return string.format("%q", v)
	end
	return tostring(v)
end

_G.describe = function(name, fn)
	local prev = prefix
	local prevBefores = befores
	prefix = (prefix ~= "" and (prefix .. " / ") or "") .. name
	befores = {}
	for _, b in ipairs(prevBefores) do
		befores[#befores + 1] = b
	end
	fn()
	prefix = prev
	befores = prevBefores
end

_G.context = _G.describe

_G.before_each = function(fn)
	befores[#befores + 1] = fn
end

_G.it = function(name, fn)
	for _, b in ipairs(befores) do
		b()
	end
	local ok, err = xpcall(fn, debug.traceback)
	local label = prefix .. " / " .. name
	if ok then
		passed = passed + 1
		io.write("  ok  " .. label .. "\n")
	else
		failed = failed + 1
		failures[#failures + 1] = label .. "\n" .. tostring(err)
		io.write("  FAIL  " .. label .. "\n")
	end
end

local function fail(msg)
	error(msg, 3)
end

_G.assert = {}
_G.assert.are = {}
function _G.assert.are.equal(expected, actual)
	if expected ~= actual then
		fail("expected " .. dump(expected) .. ", got " .. dump(actual))
	end
end
function _G.assert.are.same(expected, actual)
	if not deep_equal(expected, actual) then
		fail("tables differ")
	end
end
function _G.assert.is_true(v)
	if v ~= true then
		fail("expected true, got " .. dump(v))
	end
end
function _G.assert.is_false(v)
	if v ~= false then
		fail("expected false, got " .. dump(v))
	end
end
function _G.assert.is_nil(v)
	if v ~= nil then
		fail("expected nil, got " .. dump(v))
	end
end
function _G.assert.is_not_nil(v)
	if v == nil then
		fail("expected a value, got nil")
	end
end

package.path = ".tests/?.lua;" .. package.path

local specs = {
	".tests/plpwr_spec.lua",
	".tests/rebuff_spec.lua",
	".tests/autoassign_spec.lua",
}

for _, spec in ipairs(specs) do
	io.write("\n" .. spec .. "\n")
	dofile(spec)
end

io.write(string.format("\n%d passed, %d failed\n", passed, failed))
if failed > 0 then
	io.write("\n")
	for _, f in ipairs(failures) do
		io.write(f .. "\n\n")
	end
	os.exit(1)
end
