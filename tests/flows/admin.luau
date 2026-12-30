--!strict
return function(t: any)
	-- 1. Wait for initial sync & IsAdmin attribute, then open the Admin Panel over Plot 1
	t.wait(0.4)
	t.look(Vector3.new(-42, 16, 80), Vector3.new(-80, 3, 60))
	t.press("AdminButton")
	t.wait(0.2)
	assert(t.can("AdminGold1mButton"), "Expected AdminGold1mButton in Admin Panel")
	assert(t.can("AdminSpawnAllButton"), "Expected AdminSpawnAllButton in Admin Panel")
	t.see("1. Admin Panel Open")

	-- 2. Switch to 2 centered summoning circles and inspect Plot 1's rear summoning terrace
	t.press("AdminCircles2Button")
	t.wait(0.3)
	t.press("CloseAdminButton")
	t.wait(0.2)
	t.look(Vector3.new(-46, 26, 74), Vector3.new(-88, 2, 60))
	t.see("2. Two Centered Summoning Circles")

	-- 3. Walk between the two Mythic offers and check the portrait on each card.
	t.press("AdminButton")
	t.wait(0.2)
	t.press("AdminRarityMythicButton")
	t.wait(2.4)
	local plot1 = workspace:WaitForChild("World"):WaitForChild("Plots"):WaitForChild("Plot1")
	local circles = plot1:WaitForChild("SummoningCircles")
	local circle1 = circles:WaitForChild("SummoningCircle1")
	local circle2 = circles:WaitForChild("SummoningCircle2")
	assert(circle1:FindFirstChild("SummonShowcase") ~= nil, "Expected Mythic showcase on Circle 1")
	assert(circle2:FindFirstChild("SummonShowcase") ~= nil, "Expected Mythic showcase on Circle 2")
	local character = assert(t.player.Character, "Player character missing")
	local function visit(circle: Instance)
		local pad = circle:WaitForChild("SummonPad") :: BasePart
		character:PivotTo(CFrame.new(pad.Position + Vector3.new(5, 3.55, 0), pad.Position))
		t.wait(0.25)
		assert(not t.can("Inspect Hero"), "Unexpected inspect prompt at " .. circle.Name)
		assert(t.can("BuyHeroButton"), "Expected automatic hero card at " .. circle.Name)
		local anchor = assert(circle:FindFirstChild("InspectAnchor", true))
		local preview = t.player.PlayerGui.Summoning.Reveal.Stage.HeroPreview
		local portrait =
			assert(preview:FindFirstChildOfClass("WorldModel"):FindFirstChildOfClass("Model"))
		assert(portrait:GetAttribute("HeroId") == anchor:GetAttribute("HeroId"), "Wrong hero card")
		return portrait
	end

	local first = visit(circle1)
	t.look(Vector3.new(-74, 12, 74), Vector3.new(-94, 4.5, 60))
	t.see("3a. Circle 1 Mythic")
	assert(visit(circle2) ~= first, "Switch cards even when both circles roll the same hero")
	t.see("3b. Circle 2 Mythic")

	-- 4. Close the inspect card (verifying both Mythic heroes persist on their circles) and spawn the 3 Wizard Hats
	t.press("ExitRevealButton")
	t.wait(0.2)
	assert(not t.can("BuyHeroButton"), "X should close the Mythic card")
	assert(
		circle1:FindFirstChild("SummonShowcase") ~= nil
			and circle2:FindFirstChild("SummonShowcase") ~= nil,
		"Rolled Mythic heroes must persist on their circles after pressing X"
	)
	t.see("3c. Card Closed, Both Mythics Remain")

	local ReplicatedStorage = game:GetService("ReplicatedStorage")
	local Shared = ReplicatedStorage:WaitForChild("Shared")
	local HeroCatalog = require(Shared:WaitForChild("HeroCatalog") :: any)
	local HeroVisuals = require(Shared:WaitForChild("HeroVisuals") :: any)

	local existing = workspace:FindFirstChild("WizardHatShowcase")
	if existing then
		existing:Destroy()
	end
	local showcase = Instance.new("Folder")
	showcase.Name = "WizardHatShowcase"
	showcase.Parent = workspace

	local wizards = {}
	for _, rarity in HeroCatalog.orderedRarities do
		for _, hero in HeroCatalog.getByRarity(rarity) do
			if hero.visual.headgear == "wizardHat" then
				table.insert(wizards, hero)
			end
		end
	end

	local offsets = { -4.5, 0, 4.5 }
	local facing = CFrame.Angles(0, math.pi, 0)
	for i, hero in wizards do
		local x = offsets[i]
		if x ~= nil then
			HeroVisuals.create(showcase, CFrame.new(x, 0.18, -20) * facing, hero)
		end
	end

	t.wait(0.2)
	t.look(Vector3.new(0, 4.8, -10.5), Vector3.new(0, 4.3, -20))
	t.see("4. Remodeled Wizard Hats Close-up")
end
