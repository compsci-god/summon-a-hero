--!strict
local MapConfig = {}

MapConfig.spawn = CFrame.new(0, 0.5, 28)
MapConfig.entranceZ = -92
MapConfig.stageLength = 240
MapConfig.laneHalfWidth = 28
MapConfig.stages = {
	"Emerald Meadow",
	"Sunbaked Dunes",
	"Frostpeak Pass",
	"Shadowfen Ruins",
	"Ember Citadel",
}

-- Plot-local offsets. +Z faces the avenue, including on the mirrored plots.
MapConfig.gridCenterZ = 6.5
MapConfig.runeOffset = Vector3.new(12, 0, -9.5)
local circleZ = -22.5
MapConfig.summonLayouts = {
	{ Vector3.new(0, 0, circleZ) },
	{ Vector3.new(-8.5, 0, circleZ), Vector3.new(8.5, 0, circleZ) },
	{ Vector3.new(-15.5, 0, circleZ), Vector3.new(0, 0, circleZ), Vector3.new(15.5, 0, circleZ) },
}

function MapConfig.getSummonOffsets(count: number): { Vector3 }
	local clamped = math.clamp(math.floor(count), 1, #MapConfig.summonLayouts)
	return MapConfig.summonLayouts[clamped]
end

MapConfig.plots = {
	{ x = -72, z = 60, color = Color3.fromHex("ec4540") },
	{ x = 72, z = 60, color = Color3.fromHex("2388ed") },
	{ x = -72, z = 0, color = Color3.fromHex("16b571") },
	{ x = 72, z = 0, color = Color3.fromHex("ffa42b") },
	{ x = -72, z = -60, color = Color3.fromHex("9954ed") },
	{ x = 72, z = -60, color = Color3.fromHex("f6559b") },
}

function MapConfig.getZoneAtZ(z: number): string
	if z > MapConfig.entranceZ then
		return "Hub"
	end
	local stage = math.floor((MapConfig.entranceZ - z) / MapConfig.stageLength) + 1
	stage = math.min(stage, #MapConfig.stages)
	return string.format("Stage %d  •  %s", stage, MapConfig.stages[stage])
end

return MapConfig
