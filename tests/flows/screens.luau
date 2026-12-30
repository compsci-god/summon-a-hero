--!strict
return function(t: any)
	local shared = game:GetService("ReplicatedStorage"):WaitForChild("Shared")
	local config = require(shared:WaitForChild("MapConfig") :: any)
	local entrance = config.entranceZ
	local length = config.stageLength
	local frost = entrance - 2 * length
	local fen = frost - length
	local keep = entrance - #config.stages * length

	-- Keep the zone indicator in sync with the view and the player clear of plot prompts.
	local character = assert(t.player.Character, "Missing player character")
	local function standAt(z: number, floorY: number?)
		-- The preview rig's feet are three studs below its pivot. Pavers top out at 0.21.
		character:PivotTo(CFrame.new(0, 3 + (floorY or 0.21), z))
		t.wait(0.2)
	end

	standAt(config.spawn.Z, 1)
	t.look(Vector3.new(0, 145, 148), Vector3.new(0, 4, -6), 57)
	t.see("Start Hub and Plots Overview")

	t.look(Vector3.new(-36, 42, 12), Vector3.new(-71, 2, 0), 57)
	t.see("Guild Plot, Summoning Circle and Rune Stone")

	standAt(entrance - 4)
	t.look(Vector3.new(0, 18, entrance + 24), Vector3.new(0, 4, entrance - length / 3), 53)
	t.see("Hallway Entrance and Stage 1 Meadow")

	standAt(frost + length / 3)
	t.look(Vector3.new(14, 52, frost + length / 3), Vector3.new(0, 6, frost - 16), 56)
	t.see("Stages 2 and 3, Sunbaked Dunes into Frostpeak Pass")

	standAt(fen - 4)
	t.look(Vector3.new(-9, 24, fen + 5), Vector3.new(0, 11, fen - length / 3), 58)
	t.see("Stage 4 Shadowfen Ruins")

	standAt(keep + length * 0.6)
	t.look(Vector3.new(0, 14, keep + length * 0.52), Vector3.new(0, 27, keep), 55)
	t.see("Stage 5 Ember Citadel and Boss Keep")
end
