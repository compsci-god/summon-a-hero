--!strict
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Config = require(ReplicatedStorage.Shared.MapConfig)
local MapBuilder = require(script.MapBuilder)

local hubSpawn = MapBuilder.build(workspace)
local owners: { [number]: Player } = {}
local connections: { [Player]: RBXScriptConnection } = {}

local function positionCharacter(character: Model)
	local root = character:WaitForChild("HumanoidRootPart", 10)
	if root and root.Parent == character then
		character:PivotTo(hubSpawn.CFrame * CFrame.new(0, 4, 0))
	end
end

local function join(player: Player)
	if connections[player] then
		return
	end
	for index = 1, #Config.plots do
		if not owners[index] then
			owners[index] = player
			player:SetAttribute("PlotIndex", index)
			break
		end
	end
	player.RespawnLocation = hubSpawn
	connections[player] = player.CharacterAdded:Connect(positionCharacter)
	if player.Character then
		task.spawn(positionCharacter, player.Character)
	end
end

local function leave(player: Player)
	local connection = connections[player]
	if connection then
		connection:Disconnect()
		connections[player] = nil
	end
	for index, owner in owners do
		if owner == player then
			owners[index] = nil
			player:SetAttribute("PlotIndex", nil)
			for candidate in connections do
				if candidate:GetAttribute("PlotIndex") == nil then
					owners[index] = candidate
					candidate:SetAttribute("PlotIndex", index)
					break
				end
			end
			break
		end
	end
end

Players.PlayerAdded:Connect(join)
Players.PlayerRemoving:Connect(leave)
for _, player in Players:GetPlayers() do
	join(player)
end
