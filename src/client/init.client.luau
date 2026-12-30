--!strict
local Players = game:GetService("Players")

local AdminUI = require(script.AdminUI)
local BattleUI = require(script.BattleUI)
local HeroIdleAnimator = require(script.HeroIdleAnimator)
local SummonUI = require(script.SummonUI)
local player = Players.LocalPlayer
if not player then
	return
end

local gui = Instance.new("ScreenGui")
gui.Name = "ZoneIndicator"
gui.ResetOnSpawn = false
gui.ZIndexBehavior = Enum.ZIndexBehavior.Sibling
gui.Parent = player:WaitForChild("PlayerGui")

HeroIdleAnimator.start()
SummonUI.start(player, gui)
local adminOverlay = AdminUI.start()
BattleUI.start(gui, adminOverlay)
