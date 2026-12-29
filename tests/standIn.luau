--!strict
-- The stand-in for Roblox moves, copies and loads models the way Roblox does.
local Engine = require("../tools/see/engine")
local Place = require("../tools/see/place")
local fs = require("@lune/fs")
local roblox = require("@lune/roblox")
local V, C = roblox.Vector3.new, roblox.CFrame.new

local function near(a: any, b: any, what: string)
	assert((a - b).Magnitude < 1e-3, what .. ": " .. tostring(a) .. " is not " .. tostring(b))
end

local place = roblox.Instance.new("DataModel")
local world = place:GetService("Workspace")
local cart = roblox.Instance.new("Model")
cart.Name = "Cart"
for i, x in { 10, 14 } do
	local wheel = roblox.Instance.new("Part") :: any
	wheel.Name = "Wheel" .. i
	wheel.Size = V(2, 2, 2)
	wheel.CFrame = C(x, 1, 0)
	wheel.Material = roblox.Enum.Material.Neon
	wheel.Parent = cart
end
(cart :: any).PrimaryPart = cart:FindFirstChild("Wheel1")
cart:SetAttribute("Owner", 7)
cart.Parent = world
fs.writeDir(".cache")
fs.writeFile(".cache/stand-in.rbxl", roblox.serializePlace(place))

local engine: any = Engine.new()
engine.base.game = {
	GetService = function(_, name)
		engine.services[name] = engine.services[name] or engine.new(name)
		return engine.services[name]
	end,
}
Place.load(engine, ".cache/stand-in.rbxl", {})
local workspace = engine.services.Workspace
local loaded = workspace:FindFirstChild("Cart")
assert(loaded:GetAttribute("Owner") == 7 and loaded.PrimaryPart == loaded.Wheel1)
assert(loaded.Wheel1.Material == engine.base.Enum.Material.Neon)
assert(loaded.Wheel1.CanCollide == true and loaded.Wheel1.Transparency == 0, "Roblox's defaults")

local seen = {}
workspace.DescendantAdded:Connect(function(item)
	table.insert(seen, item.Name)
end)
local copy = loaded:Clone()
assert(copy.PrimaryPart == copy.Wheel1 and copy.Wheel1 ~= loaded.Wheel1, "A copy keeps to itself")
copy.Parent = workspace
assert(table.concat(seen, " ") == "Cart Wheel1 Wheel2")

copy:PivotTo(C(0, 5, 0) * roblox.CFrame.Angles(0, math.pi / 2, 0))
near(copy.Wheel1.Position, V(0, 5, 0), "The pivot")
near(copy.Wheel2.Position, V(0, 5, -4), "What turns with it")
near(loaded.Wheel2.Position, V(14, 1, 0), "The other model")
copy:ScaleTo(0.5)
near(copy.Wheel2.Position, V(0, 5, -2), "A scaled distance")
near(copy.Wheel2.Size, V(1, 1, 1), "A scaled part")
near(select(2, loaded:GetBoundingBox()), V(6, 2, 2), "The box around it")
