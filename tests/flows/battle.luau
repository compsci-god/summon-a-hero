--!strict
local STARTER_HEROES = {
	"iron_vanguard", -- Front (Tank)
	"village_squire", -- Front (Melee)
	"tavern_bard", -- Middle (Support)
	"field_herbalist", -- Back (Healer)
	"novice_pyromancer", -- Back (Mage)
}

local NUMBER_SUFFIXES: { [string]: number } = {
	K = 1e3,
	M = 1e6,
	B = 1e9,
	T = 1e12,
	Qa = 1e15,
}

local function hasText(label: string?, needle: string): boolean
	if not label then
		return false
	end
	return string.find(string.lower(label), string.lower(needle), 1, true) ~= nil
end

local function readGold(playerGui: Instance): number?
	local zoneGui = playerGui:FindFirstChild("ZoneIndicator")
	local wallet = if zoneGui then zoneGui:FindFirstChild("Wallet") else nil
	local goldLabel = if wallet then wallet:FindFirstChild("Gold") else nil
	if not goldLabel or not goldLabel:IsA("TextLabel") then
		return nil
	end
	local cleaned = string.gsub(goldLabel.Text, ",", "")
	local numText, suffix = string.match(cleaned, "(%d+%.?%d*)%s*(%a*)")
	local amount = if numText then tonumber(numText) else nil
	if not amount then
		return nil
	end
	if suffix and suffix ~= "" then
		local multiplier = NUMBER_SUFFIXES[suffix]
		if multiplier then
			amount *= multiplier
		end
	end
	return amount
end

local function findBattleFolder(world: Instance, userId: number): Instance?
	local battles = world:FindFirstChild("Battles")
	if not battles then
		return nil
	end
	return battles:FindFirstChild("Battle_" .. tostring(userId))
end

local function isAliveModel(model: Model): boolean
	if model:GetAttribute("Alive") == false then
		return false
	end
	local hp = model:GetAttribute("HP")
	if type(hp) == "number" and hp <= 0 then
		return false
	end
	local health = model:GetAttribute("Health")
	if type(health) == "number" and health <= 0 then
		return false
	end
	local humanoid = model:FindFirstChildOfClass("Humanoid")
	if humanoid and humanoid.Health <= 0 then
		return false
	end
	return true
end

local function hasModelAncestorWithin(instance: Instance, root: Instance): boolean
	local parent = instance.Parent
	while parent and parent ~= root do
		if parent:IsA("Model") then
			return true
		end
		parent = parent.Parent
	end
	return false
end

local function getBattlefrontZ(battleFolder: Instance): (number?, number)
	local totalZ = 0
	local count = 0
	for _, item in battleFolder:GetDescendants() do
		if
			item:IsA("Model")
			and not hasModelAncestorWithin(item, battleFolder)
			and isAliveModel(item)
			and item:FindFirstChildWhichIsA("BasePart", true) ~= nil
		then
			local ok, pivot = pcall(function()
				return item:GetPivot()
			end)
			if ok then
				totalZ += pivot.Position.Z
				count += 1
			end
		end
	end
	if count == 0 then
		return nil, 0
	end
	return totalZ / count, count
end

local function assertBattlefront(world: Instance, userId: number, context: string): number
	local battleFolder = assert(
		findBattleFolder(world, userId),
		"Expected workspace.World.Battles.Battle_" .. tostring(userId) .. " during " .. context
	)
	local avgZ, count = getBattlefrontZ(battleFolder)
	assert(
		avgZ ~= nil and count > 0,
		"Expected active living models in Battle_" .. tostring(userId) .. " during " .. context
	)
	return count
end

local function assertBattleCamera(context: string)
	local camera = workspace.CurrentCamera
	assert(
		camera.CameraType == Enum.CameraType.Scriptable,
		"Expected battle camera to be Scriptable during " .. context
	)
	local look = camera.CFrame.LookVector
	assert(
		look.X < -0.4 and look.Y < -0.35 and look.Z < -0.35,
		string.format(
			"Expected elevated right-angled battle camera during %s, got LookVector (%.2f, %.2f, %.2f)",
			context,
			look.X,
			look.Y,
			look.Z
		)
	)
end

return function(t: any)
	-- 1. Guild base with 5 diverse heroes across Front / Middle / Back and Fight / Auto buttons
	t.wait(0.4)
	local world = workspace:WaitForChild("World", 5)
	assert(world, "workspace.World missing")
	local plots = world:WaitForChild("Plots", 5)
	assert(plots, "workspace.World.Plots missing")
	local plot1 = plots:WaitForChild("Plot1", 5)
	assert(plot1, "Plot1 missing")
	local placed = plot1:WaitForChild("PlacedHeroes", 5)
	assert(placed, "Plot1.PlacedHeroes missing")
	local playerGui = t.player:WaitForChild("PlayerGui", 5)
	assert(playerGui, "PlayerGui missing")

	local admin = game:GetService("ReplicatedStorage"):WaitForChild("AdminRequest") :: RemoteEvent
	for _, heroId in STARTER_HEROES do
		admin:FireServer("SpawnHero", heroId)
	end
	t.wait(0.3)

	assert(
		#placed:GetChildren() == #STARTER_HEROES,
		"Expected " .. tostring(#STARTER_HEROES) .. " deployed heroes on Plot1"
	)
	assert(t.can("FightButton"), "Expected FightButton to be visible at guild base")
	assert(t.can("AutoFightButton"), "Expected AutoFightButton to be visible at guild base")
	assert(
		hasText(t.label("FightButton"), "fight"),
		"Expected FightButton label to show FIGHT at guild base, got: "
			.. tostring(t.label("FightButton"))
	)
	assert(
		hasText(t.label("AutoFightButton"), "off"),
		"Expected AutoFightButton label to show OFF initially, got: "
			.. tostring(t.label("AutoFightButton"))
	)
	t.look(Vector3.new(-36, 16, 78), Vector3.new(-74, 4, 54))
	t.see("1. Guild Base With Fight & Auto Buttons")

	-- 2. Start manual fight and verify heroes clash with Stage 1 enemies
	local userId = t.player.UserId
	local startGold = readGold(playerGui)
	t.press("FightButton")
	t.wait(1.5)

	assert(
		hasText(t.label("FightButton"), "retreat"),
		"Expected FightButton label to change to RETREAT while fighting, got: "
			.. tostring(t.label("FightButton"))
	)
	assertBattlefront(world, userId, "manual fight engagement")
	assertBattleCamera("manual fight")
	t.look()
	t.see("2. Manual Fight Engaged in Stage 1")

	-- 3. Let combat run long enough for Rage Abilities (5+ attacks) and enemy kills
	t.wait(4.5)
	assert(
		hasText(t.label("FightButton"), "retreat"),
		"Expected FightButton label to remain RETREAT during combat, got: "
			.. tostring(t.label("FightButton"))
	)
	local midFightGold = readGold(playerGui)
	if startGold ~= nil and midFightGold ~= nil then
		assert(
			midFightGold >= startGold,
			"Expected gold not to drop during combat ("
				.. tostring(startGold)
				.. " -> "
				.. tostring(midFightGold)
				.. ")"
		)
	end
	assertBattlefront(world, userId, "deeper combat")
	t.look()
	t.see("3. Deeper Combat, Rage & Gold Rewards")

	-- 4. Retreat back to guild base and verify cleanup + hero restoration
	t.press("FightButton")
	t.wait(0.4)

	local character = assert(t.player.Character, "Player character missing")
	local pos = character:GetPivot().Position
	assert(
		pos.X < -30 and pos.Z > 30,
		string.format(
			"Expected player to return near Plot 1 on retreat, got (%.1f, %.1f, %.1f)",
			pos.X,
			pos.Y,
			pos.Z
		)
	)
	assert(
		hasText(t.label("FightButton"), "fight"),
		"Expected FightButton label to return to FIGHT after retreat, got: "
			.. tostring(t.label("FightButton"))
	)
	local retreatedFolder = findBattleFolder(world, userId)
	if retreatedFolder then
		local _, remainingModels = getBattlefrontZ(retreatedFolder)
		assert(
			remainingModels == 0,
			"Expected Battle_"
				.. tostring(userId)
				.. " models to be cleaned up after retreat, found: "
				.. tostring(remainingModels)
		)
	end
	assert(
		#placed:GetChildren() == #STARTER_HEROES,
		"Expected all "
			.. tostring(#STARTER_HEROES)
			.. " display heroes restored on Plot1 after retreat, got: "
			.. tostring(#placed:GetChildren())
	)
	assert(
		workspace.CurrentCamera.CameraType == Enum.CameraType.Custom,
		"Expected camera to return to Custom after retreat"
	)
	t.look(Vector3.new(-36, 16, 78), Vector3.new(-74, 4, 54))
	t.see("4. Retreat Back to Guild Base")

	-- 5. Enable Auto Fight and verify battle resumes automatically
	t.press("AutoFightButton")
	t.wait(1.6)

	assert(
		hasText(t.label("AutoFightButton"), "on"),
		"Expected AutoFightButton label to include ON, got: "
			.. tostring(t.label("AutoFightButton"))
	)
	assert(
		hasText(t.label("FightButton"), "retreat"),
		"Expected FightButton label to include RETREAT while auto-fighting, got: "
			.. tostring(t.label("FightButton"))
	)
	assertBattlefront(world, userId, "auto fight")
	assertBattleCamera("auto fight")
	t.look()
	t.see("5. Auto Fight Active")
end
