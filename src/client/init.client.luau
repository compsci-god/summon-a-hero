--!strict
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")

local Config = require(ReplicatedStorage.Shared.MapConfig)
local player = Players.LocalPlayer
if not player then
	return
end

local gui = Instance.new("ScreenGui")
gui.Name = "ZoneIndicator"
gui.ResetOnSpawn = false
gui.Parent = player:WaitForChild("PlayerGui")

local label = Instance.new("TextLabel")
label.Name = "Zone"
label.AnchorPoint = Vector2.new(0.5, 0)
label.Position = UDim2.new(0.5, 0, 0, 8)
label.Size = UDim2.fromOffset(0, 32)
label.AutomaticSize = Enum.AutomaticSize.X
label.Font = Enum.Font.GothamBold
label.TextSize = 15
label.TextColor3 = Color3.fromHex("fff1bc")
label.BackgroundColor3 = Color3.fromHex("20243b")
label.BackgroundTransparency = 0.1
label.Visible = false
label.Parent = gui

local corners = Instance.new("UICorner")
corners.CornerRadius = UDim.new(0.5, 0)
corners.Parent = label
local border = Instance.new("UIStroke")
border.ApplyStrokeMode = Enum.ApplyStrokeMode.Border
border.Color = Color3.fromHex("ffbc32")
border.Thickness = 2
border.Parent = label
local padding = Instance.new("UIPadding")
padding.PaddingLeft = UDim.new(0, 16)
padding.PaddingRight = UDim.new(0, 16)
padding.Parent = label

local elapsed = 0
RunService.Heartbeat:Connect(function(delta: number)
	elapsed += delta
	if elapsed < 0.15 then
		return
	end
	elapsed = 0
	local character = player.Character
	local root = character and character:FindFirstChild("HumanoidRootPart")
	if root and root:IsA("BasePart") then
		local zone = Config.getZoneAtZ(root.Position.Z)
		if label.Text ~= zone then
			label.Text = zone
		end
		label.Visible = true
	else
		label.Visible = false
	end
end)
