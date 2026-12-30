--!strict
return function(t: any)
	local ReplicatedStorage = game:GetService("ReplicatedStorage")
	local Shared = ReplicatedStorage:WaitForChild("Shared")
	local HeroCatalog = require(Shared:WaitForChild("HeroCatalog") :: any)
	local HeroVisuals = require(Shared:WaitForChild("HeroVisuals") :: any)

	local existing = workspace:FindFirstChild("HeroShowcase")
	if existing then
		existing:Destroy()
	end
	local showcase = Instance.new("Folder")
	showcase.Name = "HeroShowcase"
	showcase.Parent = workspace

	local rarities = { "Common", "Uncommon", "Rare", "Epic", "Legendary", "Mythic" }
	local spacing = 4.8
	local z = -20
	local facing = CFrame.Angles(0, math.pi, 0)

	for i, rarity in rarities do
		local pool = HeroCatalog.getByRarity(rarity)
		local hero = pool and pool[1]
		if hero then
			local x = (i - 3.5) * spacing
			local y = if math.abs(x) < 11.2 then 0.18 else 0
			HeroVisuals.create(showcase, CFrame.new(x, y, z) * facing, hero)
		end
	end

	t.wait(0.2)

	-- 1. Front 3/4 view showing all 6 rarities side-by-side on the Start Hub avenue
	t.look(Vector3.new(0, 4.5, -4), Vector3.new(0, 3.0, -20))
	t.see("1. R6 Hero Lineup (Common to Mythic)")

	-- 2. Closer portrait shot focused on Epic, Legendary, and Mythic (X = +2.4 to +12)
	t.look(Vector3.new(9.2, 4.0, -12.0), Vector3.new(7.2, 2.9, -20))
	t.see("2. R6 Hero Close-up (Epic, Legendary, Mythic)")
end
