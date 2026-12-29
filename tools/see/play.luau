--!strict
-- lune run tools/see/play.luau <pictures.json> <screen,screen> <map place or -> <part,part or -> <flow file> ...
-- Plays each flow on each screen and saves what every picture has to show. The parts are ones that
-- Features.luau has switched off and that are on here.
local Client = require("./client")
local fs = require("@lune/fs")
local process = require("@lune/process")
local serde = require("@lune/serde")

local out, sizes = process.args[1], process.args[2]
local map = if process.args[3] ~= "-" then process.args[3] else nil
local parts = if process.args[4] ~= "-" then string.split(process.args[4], ",") else nil
local shots: { any } = {}
local failed: { string } = {}
local skipped: { string } = {}
for i = 5, #process.args do
	local file = process.args[i]
	local source = fs.readFile(file)
	local name = string.match(file, "([^/\\]+)%.luau$") or file
	for size in string.gmatch(sizes, "[^,]+") do
		local ok, result = pcall(Client.play, source, name, size, shots, map, parts)
		if not ok then
			table.insert(failed, name .. " on " .. size .. ": " .. tostring(result))
		elseif result then
			table.insert(skipped, name .. " on " .. size .. ": " .. result)
		end
	end
end
fs.writeFile(
	out,
	serde.encode("json" :: any, { shots = shots, failed = failed, skipped = skipped })
)
