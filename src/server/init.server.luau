--!strict
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local AdminService = require(script.AdminService)
local BattleService = require(script.BattleService)
local Config = require(ReplicatedStorage.Shared.MapConfig)
local MapBuilder = require(script.MapBuilder)
local SummonService = require(script.SummonService)

local hubSpawn, world = MapBuilder.build(workspace)
SummonService.start(world)
BattleService.start(world, SummonService)
AdminService.start(world, SummonService)
local owners: { [number]: Player } = {}
local connections: { [Player]: RBXScriptConnection } = {}

local function spawnFor(player: Player): SpawnLocation
	local index = player:GetAttribute("PlotIndex")
	local plots = world:FindFirstChild("Plots")
	local plot = if plots and typeof(index) == "number"
		then plots:FindFirstChild("Plot" .. index)
		else nil
	local target = plot and plot:FindFirstChild("PlotSpawn")
	return if target and target:IsA("SpawnLocation") then target else hubSpawn
end

local function positionCharacter(player: Player, character: Model)
	local root = character:WaitForChild("HumanoidRootPart", 10)
	if not root then
		return
	end
	-- CharacterAdded can fire before Roblox places the character in Workspace.
	repeat
		task.wait()
		if not connections[player] or player.Character ~= character or root.Parent ~= character then
			return
		end
	until character:IsDescendantOf(workspace)
	character:PivotTo(spawnFor(player).CFrame * CFrame.new(0, 3.5, 0))
end

local function join(player: Player)
	if connections[player] then
		return
	end
	for index = 1, #Config.plots do
		if not owners[index] then
			owners[index] = player
			player:SetAttribute("PlotIndex", index)
			MapBuilder.setPlotOwner(world, index, player.Name)
			break
		end
	end
	SummonService.join(player)
	BattleService.join(player)
	player.RespawnLocation = spawnFor(player)
	connections[player] = player.CharacterAdded:Connect(function(character)
		positionCharacter(player, character)
	end)
	if player.Character then
		task.spawn(positionCharacter, player, player.Character)
	end
end

local function leave(player: Player)
	BattleService.leave(player)
	SummonService.leave(player)
	local connection = connections[player]
	if connection then
		connection:Disconnect()
		connections[player] = nil
	end
	for index, owner in owners do
		if owner == player then
			owners[index] = nil
			player:SetAttribute("PlotIndex", nil)
			MapBuilder.setPlotOwner(world, index, nil)
			for candidate in connections do
				if candidate:GetAttribute("PlotIndex") == nil then
					owners[index] = candidate
					candidate:SetAttribute("PlotIndex", index)
					MapBuilder.setPlotOwner(world, index, candidate.Name)
					candidate.RespawnLocation = spawnFor(candidate)
					SummonService.assignPlot(candidate, index)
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
