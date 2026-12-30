--!strict
local function looksPurchased(label: string?): boolean
	if not label then
		return false
	end
	local lower = string.lower(label)
	return string.find(lower, "bought", 1, true) ~= nil
		or string.find(lower, "owned", 1, true) ~= nil
		or string.find(lower, "recruited", 1, true) ~= nil
		or string.find(lower, "placed", 1, true) ~= nil
end

return function(t: any)
	-- 1. Locate Plot 1's relocated Floating Rune Stone dynamically and verify left-side nav + prompt
	t.wait(0.4)
	local world = workspace:WaitForChild("World", 5)
	assert(world, "workspace.World missing")
	local plots = world:WaitForChild("Plots", 5)
	assert(plots, "workspace.World.Plots missing")
	local plot1 = plots:WaitForChild("Plot1", 5)
	assert(plot1, "Plot1 missing")
	local summonRuneStone = plot1:WaitForChild("SummonRuneStone", 5)
	assert(summonRuneStone, "Plot1.SummonRuneStone missing")
	local floatingRuneStone = summonRuneStone:WaitForChild("FloatingRuneStone", 5)
	assert(floatingRuneStone, "Plot1.SummonRuneStone.FloatingRuneStone missing")
	local runeCore = floatingRuneStone:WaitForChild("RuneCore", 5)
	assert(runeCore, "Plot1.SummonRuneStone.FloatingRuneStone.RuneCore missing")

	local runeCorePos: Vector3
	if runeCore:IsA("BasePart") then
		runeCorePos = runeCore.Position
	elseif runeCore:IsA("Model") then
		runeCorePos = runeCore:GetPivot().Position
	else
		error("Plot1.SummonRuneStone.FloatingRuneStone.RuneCore must be a BasePart or Model", 0)
	end

	local character = t.player.Character
	assert(character, "Player character missing")
	-- Stand ~7 studs from RuneCore on the far side from the plot centerline and camera sightline
	local sideZ = if runeCorePos.Z <= 60 then -5 else 5
	local standPos = Vector3.new(runeCorePos.X - 5, 4.75, runeCorePos.Z + sideZ)
	local atRune = CFrame.new(standPos, Vector3.new(runeCorePos.X, standPos.Y, runeCorePos.Z))
	character:PivotTo(atRune)
	t.wait(0.2)

	assert(t.can("RosterButton"), "Expected left-side RosterButton to be active")
	assert(t.can("IndexButton"), "Expected left-side IndexButton to be active")
	assert(t.can("Summon Hero"), "Expected Floating Rune Stone SummonPrompt to be active")
	t.look(Vector3.new(-36, 16, 78), Vector3.new(-74, 4, 54))
	t.see("1. Base Label, Left Nav & Rune Stone")

	-- 2. Walk up to the free roll, close its card and return to the same hero.
	t.press("Summon Hero")
	t.wait(2.4)
	local circle1 = plot1:WaitForChild("SummoningCircles"):WaitForChild("SummoningCircle1")
	local pad1 = circle1:WaitForChild("SummonPad") :: BasePart
	local atCircle = CFrame.new(pad1.Position + Vector3.new(5, 3.55, 0), pad1.Position)
	character:PivotTo(atCircle)
	t.wait(0.25)
	assert(not t.can("Inspect Hero"), "Summoning circles should have no inspect prompt")
	assert(t.can("BuyHeroButton"), "Walking to Circle 1 should open its hero card")
	assert(not t.can("SummonAgainButton"), "Roll Again should only be available at the Rune Stone")
	assert(not t.can("CloseRevealButton"), "Skip/Pass button should be removed")
	t.press("ExitRevealButton")
	t.wait(0.2)
	assert(not t.can("BuyHeroButton"), "X should keep the card closed on the same circle")
	assert(
		circle1:FindFirstChild("SummonShowcase") ~= nil,
		"Rolled hero must persist on the summoning circle after pressing X"
	)
	character:PivotTo(CFrame.new(pad1.Position + Vector3.new(12, 3.55, 0), pad1.Position))
	t.wait(0.2)
	character:PivotTo(atCircle)
	t.wait(0.25)
	assert(t.can("BuyHeroButton"), "Returning to Circle 1 should reopen the card")
	t.look(Vector3.new(-72, 9, 72), Vector3.new(-92, 4.5, 60))
	t.see("2. Free Roll Reveal & Buy Button")

	-- 3. Buy the revealed hero (re-roll if an unaffordable hero happened to land) and inspect the grid
	t.press("BuyHeroButton")
	t.wait(0.4)
	local retries = 0
	while t.can("BuyHeroButton") and retries < 5 do
		if looksPurchased(t.label("BuyHeroButton")) then
			break
		end
		retries += 1
		character:PivotTo(atRune)
		t.wait(0.2)
		t.press("Summon Hero")
		t.wait(2.4)
		character:PivotTo(atCircle)
		t.wait(0.25)
		assert(t.can("BuyHeroButton"), "Returning to Circle 1 should open the new hero card")
		t.press("BuyHeroButton")
		t.wait(0.4)
	end
	if t.can("ExitRevealButton") then
		t.press("ExitRevealButton")
		t.wait(0.2)
	end
	t.look(Vector3.new(-46, 16, 76), Vector3.new(-78, 3.5, 60))
	t.see("3. Bought Hero Placed on Grid")

	-- 4. Spawn 6 diverse heroes so all 5 starting slots fill across Front / Middle / Back and 2 spill into Stored.
	local admin = game:GetService("ReplicatedStorage"):WaitForChild("AdminRequest") :: RemoteEvent
	local placed = plot1:WaitForChild("PlacedHeroes")
	assert(placed:GetChildren()[1], "The first purchase should occupy a formation slot")
	for _, id in
		{
			"sun_cleric",
			"iron_vanguard",
			"obsidian_bastion",
			"moonlight_priestess",
			"astral_oracle",
			"tavern_bard",
		}
	do
		admin:FireServer("SpawnHero", id)
	end
	t.wait(0.3)

	local function getDeployedUids(): { [string]: boolean }
		local uids: { [string]: boolean } = {}
		for _, model in placed:GetChildren() do
			local uid = model:GetAttribute("Uid")
			if type(uid) == "string" then
				uids[uid] = true
			end
		end
		return uids
	end

	local function isGuiVisible(instance: Instance): boolean
		local current: Instance? = instance
		while current do
			if current:IsA("GuiObject") and not current.Visible then
				return false
			elseif current:IsA("ScreenGui") and not current.Enabled then
				return false
			end
			current = current.Parent
		end
		return true
	end

	local playerGui = t.player:WaitForChild("PlayerGui", 5)
	assert(playerGui, "PlayerGui missing")

	local function findHeroCard(deployed: { [string]: boolean }, wantDeployed: boolean): string?
		for _, desc in playerGui:GetDescendants() do
			if desc:IsA("GuiButton") and string.sub(desc.Name, 1, 9) == "HeroCard_" then
				local uid = string.sub(desc.Name, 10)
				local isDeployed = deployed[uid] == true
				if isDeployed == wantDeployed and isGuiVisible(desc) and t.can(desc.Name) then
					return desc.Name
				end
			end
		end
		return nil
	end

	assert(
		#placed:GetChildren() == 5,
		"Expected all 5 starting slots filled automatically, got " .. #placed:GetChildren()
	)
	local deployedUids = getDeployedUids()

	t.press("RosterButton")
	t.wait(0.25)
	assert(not t.can("BuySlotButton"), "BuySlotButton should be removed from Guild Heroes modal")
	assert(t.can("DeployFrontButton"), "Expected DeployFrontButton in Guild Heroes modal")
	assert(t.can("DeployMiddleButton"), "Expected DeployMiddleButton in Guild Heroes modal")
	assert(t.can("DeployBackButton"), "Expected DeployBackButton in Guild Heroes modal")

	-- Move a deployed hero to Stored via StoreHeroButton, then deploy a Stored hero back via Inspector.
	if not t.can("StoreHeroButton") then
		local deployedCard =
			assert(findHeroCard(deployedUids, true), "Expected a Deployed hero card")
		t.press(deployedCard)
		t.wait(0.1)
	end
	assert(t.can("StoreHeroButton"), "Expected StoreHeroButton for selected Deployed hero")
	t.press("StoreHeroButton")
	t.wait(0.2)
	assert(
		#placed:GetChildren() == 4,
		"Storing a deployed hero must reduce PlacedHeroes from 5 to 4, got "
			.. #placed:GetChildren()
	)

	deployedUids = getDeployedUids()
	local storedCard = assert(findHeroCard(deployedUids, false), "Expected a Stored hero card")
	t.press(storedCard)
	t.wait(0.1)
	assert(t.can("DeployBackButton"), "Expected DeployBackButton for selected Stored hero")
	t.press("DeployBackButton")
	t.wait(0.2)
	assert(
		#placed:GetChildren() == 5,
		"Deploying a Stored hero must restore PlacedHeroes to 5, got " .. #placed:GetChildren()
	)

	t.see("4. Heroes Inventory (Front, Mid, Back & Stored)")
	t.press("CloseRosterButton")
	t.wait(0.2)

	-- 5. Open Hero Index modal (no Rates tab or recruit prices)
	t.press("IndexButton")
	t.wait(0.25)
	assert(not t.can("RatesTabButton"), "Rates tab button should be removed from Hero Index")
	assert(
		not t.can("IndexCollectionTabButton"),
		"Redundant Collection tab button should be removed from Hero Index"
	)
	t.press("HeroCard_village_squire")
	t.see("5. Hero Index Collection")

	-- 6. Inspect an undiscovered hero in the Hero Index
	t.press("HeroCard_novice_pyromancer")
	t.wait(0.15)
	t.see("6. Hero Index Undiscovered")
end
