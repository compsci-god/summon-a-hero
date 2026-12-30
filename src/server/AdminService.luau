--!strict
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")

local Catalog = require(ReplicatedStorage.Shared.HeroCatalog)
local Config = require(ReplicatedStorage.Shared.MapConfig)
type SummonService = typeof(require(script.Parent.SummonService))

local AdminService = {}
-- Add individual user IDs here for the group-owned live place.
local adminAllowlist: { [number]: boolean } = {}

local function isAdmin(player: Player): boolean
	return RunService:IsStudio()
		or (game.CreatorType == Enum.CreatorType.User and player.UserId == game.CreatorId)
		or adminAllowlist[player.UserId] == true
end

local function markAdmin(player: Player)
	if isAdmin(player) then
		player:SetAttribute("IsAdmin", true)
	end
end

local function teleport(player: Player, hub: SpawnLocation, stage: number)
	if stage % 1 ~= 0 or stage < 0 or stage > #Config.stages then
		return
	end
	local character = player.Character
	local root = character and character:FindFirstChild("HumanoidRootPart")
	if not character or not root or not root:IsA("BasePart") then
		return
	end
	local destination = if stage == 0
		then hub.CFrame * CFrame.new(0, 4, 0)
		else CFrame.new(0, 4, Config.entranceZ - (stage - 0.5) * Config.stageLength)
	root.AssemblyLinearVelocity = Vector3.zero
	root.AssemblyAngularVelocity = Vector3.zero
	character:PivotTo(destination)
end

function AdminService.start(world: Folder, summons: SummonService)
	local hub = world:WaitForChild("Hub"):WaitForChild("HubSpawn") :: SpawnLocation
	local request = ReplicatedStorage:WaitForChild("AdminRequest") :: RemoteEvent
	local limits: { [Player]: { resetAt: number, remaining: number } } = {}
	Players.PlayerAdded:Connect(markAdmin)
	Players.PlayerRemoving:Connect(function(player)
		limits[player] = nil
	end)
	for _, player in Players:GetPlayers() do
		markAdmin(player)
	end

	request.OnServerEvent:Connect(function(player: Player, action: unknown, value: unknown)
		-- IsAdmin is only a UI hint. Every command acts on the authenticated sender.
		if not isAdmin(player) or type(action) ~= "string" then
			return
		end
		local now = os.clock()
		local limit = limits[player]
		if not limit or now >= limit.resetAt then
			limits[player] = { resetAt = now + 1, remaining = 12 }
			limit = limits[player]
		end
		local cost = if action == "SpawnAll" then 6 else 1
		if limit.remaining < cost then
			return
		end
		limit.remaining -= cost

		if
			action == "GrantGold"
			and type(value) == "number"
			and (value == 1000 or value == 10000 or value == 1000000)
		then
			summons.grantGold(player, value)
		elseif action == "SetGold" and value == 0 then
			summons.setGold(player, 0)
		elseif action == "ForceRarity" and type(value) == "string" then
			for _, rarity: Catalog.Rarity in Catalog.orderedRarities do
				if value == rarity then
					summons.forceSummonRarity(player, rarity)
					break
				end
			end
		elseif action == "SpawnHero" and type(value) == "string" then
			summons.grantHeroById(player, value)
		elseif action == "SpawnAll" then
			summons.spawnAllHeroes(player)
		elseif action == "ClearHeroes" then
			summons.clearHeroes(player)
		elseif
			action == "SetCircles"
			and type(value) == "number"
			and Config.summonLayouts[value]
		then
			summons.setSummonCircles(player, value)
		elseif action == "Teleport" and type(value) == "number" then
			teleport(player, hub, value)
		end
	end)
end

return AdminService
