--!strict
local CollectionService = game:GetService("CollectionService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local BattleConfig = require(ReplicatedStorage.Shared.BattleConfig)
local HeroCatalog = require(ReplicatedStorage.Shared.HeroCatalog)

local HeroIdleAnimator = {}
local tag = "HeroModel"
local battleTag = "AnimatedHero"
local cf = CFrame.new
local sin, cos = math.sin, math.cos
local degree = math.pi / 180

type Joint = { motor: Motor6D, basis: CFrame }
type Bow = { draw: Motor6D, strings: { Motor6D } }
type Rig = {
	root: Joint,
	neck: Joint,
	leftArm: Joint,
	rightArm: Joint,
	leftHip: Joint,
	rightHip: Joint,
	weapon: string?,
	twoHanded: boolean,
	crossbow: boolean,
	bow: Bow?,
	gear: { [string]: Motor6D },
	stance: { left: CFrame, right: CFrame }?,
	idle: (Rig, number) -> (),
	scale: number,
	phase: number,
	speed: number,
	age: number,
	weight: number,
	visualCFrame: CFrame?,
	motionTarget: CFrame?,
	moveSpeed: number,
	visualSpeed: number,
	stridePhase: number,
}

local function turn(pitch: number, yaw: number, roll: number): CFrame
	return CFrame.Angles(pitch * degree, yaw * degree, roll * degree)
end

local function ease(x: number): number
	local a = math.clamp(x, 0, 1)
	return a * a * (3 - 2 * a)
end

-- One gesture per cycle, with an independently timed attack, hold and recovery.
local function gesture(t: number, period: number, up: number, hold: number, down: number): number
	local beat = t % period
	return ease(beat / up) - ease((beat - up - hold) / down)
end

local function blend(rig: Rig, pose: CFrame): CFrame
	return if rig.weight < 1 then pose:Lerp(CFrame.identity, 1 - rig.weight) else pose
end

-- Transform is relative to C0. Work in torso axes, preserving each shoulder's
-- original weapon lift and rotating about the joint instead of the limb center.
local function move(j: Joint, delta: CFrame)
	j.motor.Transform = j.basis:ToObjectSpace(delta) * j.basis
end

local function upper(rig: Rig, neck: CFrame, left: CFrame, right: CFrame)
	move(rig.neck, blend(rig, neck))
	move(rig.leftArm, blend(rig, left))
	move(rig.rightArm, blend(rig, right))
end

-- A rigid R6 leg pivots about the center of its top face. When planted, set
-- the lowest corner exactly three studs below the root, even in a wide lunge.
local function leg(x: number, scale: number, tilt: CFrame, planted: boolean): CFrame
	local lift = 0
	if planted then
		local halfWidth = 0.5 * (math.abs(tilt.RightVector.Y) + math.abs(tilt.LookVector.Y))
		lift = (2 * tilt.UpVector.Y + halfWidth - 2) * scale
	end
	return cf(x, lift - scale, 0) * tilt * cf(-x, scale, 0)
end

local function stand(
	rig: Rig,
	shift: number,
	rise: number,
	tilt: CFrame,
	spread: number,
	stride: number
)
	local scale = rig.scale
	local body = blend(rig, cf(shift * scale, rise * scale, 0) * tilt)
	move(rig.root, body)

	-- Lock the feet in root space while the torso breathes, turns or crouches.
	-- The stance stops changing after the initial blend.
	local left, right
	if rig.stance then
		left, right = rig.stance.left, rig.stance.right
	else
		local roll, step = spread * rig.weight, stride * rig.weight
		left = leg(-0.5 * scale, scale, turn(-step, 0, -roll), true)
		right = leg(0.5 * scale, scale, turn(step, 0, roll), true)
		if rig.weight == 1 then
			rig.stance = { left = left, right = right }
		end
	end
	local counter = body:Inverse()
	move(rig.leftHip, counter * left)
	move(rig.rightHip, counter * right)
end

local function hover(
	rig: Rig,
	shift: number,
	height: number,
	tilt: CFrame,
	left: CFrame,
	right: CFrame
)
	local scale = rig.scale
	move(rig.root, blend(rig, cf(shift * scale, height * scale, 0) * tilt))
	move(rig.leftHip, leg(-0.5 * scale, scale, blend(rig, left), false))
	move(rig.rightHip, leg(0.5 * scale, scale, blend(rig, right), false))
end

-- All Commons share this breathing cycle, regardless of weapon or role.
local function breathe(rig: Rig, t: number)
	local breath = sin(2 * t)
	local sway = sin(2 * t - 0.6)
	local pitch = 1.6 * sway
	stand(rig, 0, 0.035 * (breath - 1), turn(pitch, 0, 0), 0, 0)
	-- Let the grip travel with the breath while keeping the Scout's rail level.
	local right = if rig.crossbow
		then cf(0, 0, -0.045 * sway * rig.scale) * turn(-pitch, 0, 0)
		else turn(2 * sway, 0, breath)
	upper(rig, turn(-1.8 * sway, 0, 0), turn(2 * sway, 0, -breath), right)
end

local idles: { [string]: (Rig, number) -> () } = {}

-- Uncommon
function idles.iron_vanguard(rig: Rig, t: number)
	local brace = gesture(t, 4.2, 0.55, 0.85, 1.1)
	local weight = sin(1.8 * t)
	stand(rig, -0.1 * brace, -0.08 - 0.07 * brace, turn(-3 - 4 * brace, -9, 1.5 * weight), 12, 6)
	upper(
		rig,
		turn(2 + 3 * brace, 8 + 5 * weight, 0),
		turn(3 + 12 * brace, -3 * brace, -3),
		turn(2 * weight + 6 * brace, 7 - 2 * brace, 2 + 4 * brace)
	)
end

local function drawBow(bow: Bow, pull: number)
	local draw = cf(-pull, 0, 0)
	bow.draw.Transform = draw
	-- All three pivots use the riser's axes. Follow the nock from each fixed cap.
	for _, thread in bow.strings do
		local before = bow.draw.C0.Position - thread.C0.Position
		local after = before + draw.Position
		local bend = math.atan2(before:Cross(after).Z, before:Dot(after))
		thread.Transform = CFrame.Angles(0, 0, bend)
	end
end

function idles.sylvan_ranger(rig: Rig, t: number)
	local scan = sin(2 * math.pi * t / 4.8)
	local aim = gesture(t, 4.8, 1.05, 0.8, 1.35)
	local breath = sin(2.7 * t)
	-- Scan with the head. Raise the riser on a straight path to keep the shaft on target.
	local lift = rig.scale * (0.15 * aim + 0.025 * breath)
	local pull = 0.22 * rig.scale * aim
	stand(rig, 0.05 * scan, -0.09 + 0.035 * breath, CFrame.identity, 7, -10)
	upper(
		rig,
		turn(-3 + 4 * aim, (20 - 17 * aim) * scan, -2 * scan),
		cf(0, lift, -pull * 0.5),
		cf(0, lift, pull * 0.5)
	)
	if rig.bow then
		drawBow(rig.bow, pull * rig.weight)
	end
end

function idles.wandering_ronin(rig: Rig, t: number)
	local cycle = 4.6
	local phase = 2 * math.pi * t / cycle
	local breath = sin(phase)
	local shift = sin(phase - 0.8)
	local poise = sin(phase - 1.3)
	local grip = gesture(t, cycle, 1.15, 0.24, 1.5)
	stand(
		rig,
		-0.04 + 0.055 * shift,
		-0.13 + 0.055 * breath,
		turn(-5 + 2 * breath, 12 + 3 * shift - 4 * grip, -1.5 * shift),
		9,
		-11
	)
	upper(
		rig,
		turn(-3 + 2 * shift + 4 * grip, -12 - 6 * poise, -2 + shift),
		turn(-5 + 3 * shift + 4 * grip, -6 - 2 * poise, -6 - 2 * breath),
		turn(-3 + 2 * shift + 11 * grip, -7 + 2 * poise, -4 + 8 * grip - 2 * breath)
	)
end

-- The left hand rests on the neck in the baked pose. Sweep the right arm
-- perpendicular to the strings, compensating for the arc of the R6 shoulder.
local function strum(rig: Rig, neck: CFrame, stroke: number, flourish: number)
	local reach = cf(0, 0, 0.15 * stroke * rig.scale)
	local sweep = turn(13 * stroke + 48 * flourish, -7 * stroke - 21 * flourish, 12 * flourish)
	upper(rig, neck, CFrame.identity, reach * sweep)
end

function idles.tavern_bard(rig: Rig, t: number)
	local beat = math.pi * t
	local sway = sin(beat)
	local bounce = -cos(2 * beat)
	local swing = sin(beat - 0.46)
	local tap = cos(2 * beat - 0.34)
	stand(rig, 0.12 * sway, -0.09 + 0.06 * bounce, turn(1.8 * bounce, 7 * swing, -4 * sway), 8, 6)
	strum(rig, turn(3 - 6 * tap, -9 * sway, 5 * swing), sin(4 * beat - 0.34), 0)
end

function idles.sun_cleric(rig: Rig, t: number)
	local prayer = gesture(t, 5.6, 1.65, 0.6, 2)
	local sway = sin(1.4 * t)
	stand(rig, 0.07 * sway, -0.08 + 0.07 * prayer, turn(-2 + 5 * prayer, 0, -3 * sway), 3, 0)
	upper(
		rig,
		turn(-9 + 23 * prayer, 4 * sway, 0),
		turn(26 + 23 * prayer, -18, 7),
		turn(3 + 17 * prayer, -5, 4 * sway)
	)
end

-- Rare
function idles.azure_dragoon(rig: Rig, t: number)
	local salute = gesture(t, 3.2, 0.7, 0.26, 0.32)
	local plant = gesture(t - 1.18, 3.2, 0.15, 0, 0.48)
	local chest = sin(2.3 * t)
	stand(rig, 0.035 * chest, -0.03 - 0.085 * plant, turn(4 + chest - 4 * plant, 6, 0), 6, 4)
	upper(
		rig,
		turn(5 + 3 * salute - 6 * plant, -8, 0),
		turn(-9 - 7 * salute, 0, -7),
		turn(2 + 22 * salute, -6 * salute, 3 + 5 * salute - 5 * plant)
	)
end

function idles.shadow_shinobi(rig: Rig, t: number)
	local dart = 2 * gesture(t, 2.6, 0.22, 1.05, 0.24) - 1
	local bounce = sin(6.8 * t)
	local cut = sin(3.4 * t)
	stand(
		rig,
		0.095 * cut,
		-0.29 + 0.075 * bounce,
		turn(-17 + 2 * bounce, 10 * cut, 3 * cut),
		18,
		-12
	)
	upper(
		rig,
		turn(11 - 3 * bounce, 21 * dart, 0),
		turn(-5 + 16 * cut, 9 * bounce, -7 + 19 * cut),
		turn(-5 - 16 * cut, -9 * bounce, 7 + 19 * cut)
	)
end

function idles.moonlight_priestess(rig: Rig, t: number)
	local tide = 1.04 * t
	local lift = 0.5 - 0.5 * cos(tide)
	local bow = 0.5 - 0.5 * cos(tide - 0.82)
	local drift = sin(tide)
	-- Clear the robe before drawing the free hand inward during the initial blend.
	local fold = bow * ease((rig.weight - 0.45) / 0.55)
	stand(rig, 0.04 * drift, -0.09 + 0.08 * lift, turn(2 * lift - 4 * bow, -6 * drift, drift), 4, 3)
	upper(
		rig,
		turn(5 + 8 * lift - 22 * bow, -9 * lift + 4 * drift, -3 * bow),
		cf(0, 0, -0.14 * bow * rig.scale) * turn(0, -33 * fold, 0) * turn(25 + 48 * bow, 0, -7),
		cf(0, 0.13 * lift * rig.scale, 0) * turn(3 + 14 * lift, 3 * drift, -4 - 3 * drift)
	)
end

function idles.runeblade_knight(rig: Rig, t: number)
	local heft = gesture(t, 5.4, 1.45, 1, 1.6)
	local nod = gesture(t - 2.15, 5.4, 0.35, 0.1, 0.65)
	local breath = sin(1.45 * t)
	-- Carry both hands through the same lift, keeping the lower hand on the pommel.
	local lift = cf(0, (0.15 * heft + 0.025 * breath) * rig.scale, -0.06 * heft * rig.scale)
		* turn(-3 + 7 * heft + breath, 0, 0)
	stand(
		rig,
		0.085 * heft,
		-0.12 + 0.085 * heft,
		turn(-4 + 6 * heft, -6 + 10 * heft, -2 * breath),
		11,
		-5
	)
	upper(rig, turn(-2 - 8 * nod, 6 - 13 * heft, -2 * heft), lift, lift)
end

function idles.frost_arcanist(rig: Rig, t: number)
	local orbit = 1.85 * t
	local pulse = sin(2 * orbit)
	stand(rig, 0.045 * sin(orbit), -0.07 + 0.045 * pulse, turn(-2, 5 * cos(orbit), 0), 5, 5)
	upper(
		rig,
		turn(-4 + 4 * cos(orbit), 10 + 6 * sin(orbit), 0),
		turn(0, -35 + 15 * sin(orbit), 0) * turn(57 + 16 * cos(orbit), 0, -5),
		turn(8 + 7 * pulse, 0, -3 + 5 * cos(orbit))
	)
end

-- Epic
function idles.crimson_shogun(rig: Rig, t: number)
	local sweep = gesture(t, 5.2, 1.05, 0.65, 1.9)
	local survey = sin(1.05 * t)
	stand(rig, -0.08 * sweep, -0.09 - 0.07 * sweep, turn(2 - 4 * sweep, -10 + 18 * sweep, 0), 16, 4)
	upper(
		rig,
		turn(7 - 4 * sweep, 16 * survey, 0),
		turn(-6 + 4 * sweep, -5, -10 - 5 * sweep),
		turn(6 + 2 * survey - 10 * sweep, 4 - 7 * sweep, -6 + 15 * sweep)
	)
end

function idles.phantom_reaper(rig: Rig, t: number)
	local drift = sin(1.23 * t)
	local pendulum = sin(1.23 * t - 1.25)
	stand(rig, 0.17 * drift, -0.13 + 0.05 * cos(2.46 * t), turn(-12, -7 * drift, 5 * drift), 7, -5)
	upper(
		rig,
		turn(5 - 4 * pendulum, 12 * drift, 14 - 6 * drift),
		turn(8 - 10 * pendulum, 0, -12 + 6 * drift),
		turn(24 + 4 * drift, 6 * drift, -4 + 14 * pendulum)
	)
end

function idles.obsidian_bastion(rig: Rig, t: number)
	local brace = gesture(t, 6.7, 1.05, 1.65, 2.1)
	local heave = sin(1.68 * t)
	local scan = sin(0.82 * t)
	-- Set the shield out front, then settle behind it without moving either foot.
	stand(
		rig,
		-0.035 - 0.095 * brace,
		-0.17 + 0.03 * heave - 0.09 * brace,
		turn(-4 + 1.5 * heave - 5 * brace, -8 - 7 * brace, 1.5 * brace),
		15,
		-10
	)
	upper(
		rig,
		turn(2 - heave + 3 * brace, 8 + 7 * brace + 9 * scan, -brace),
		cf(0, 0, -0.17 * brace * rig.scale) * turn(4 + 10 * brace - heave, -5 * brace, -2 * scan),
		turn(4 + 3 * heave - 6 * brace, 5 + 7 * brace, 4 - 6 * brace + 2 * scan)
	)
end

function idles.storm_valkyrie(rig: Rig, t: number)
	local lift = sin(2.95 * t)
	local kick = sin(2.95 * t - 1.15)
	local bank = sin(1.48 * t)
	hover(
		rig,
		0.09 * bank,
		0.62 + 0.19 * lift,
		turn(-10 + 3 * kick, 9 * bank, -6 * bank),
		turn(-22 - 10 * kick, 0, -8),
		turn(19 + 8 * kick, 0, 5)
	)
	upper(
		rig,
		turn(4 - 4 * kick, -8 * bank, 4 * bank),
		turn(-23 + 7 * kick, 0, -26 - 7 * lift),
		turn(25 + 7 * lift, 6, -8 + 5 * bank)
	)
end

function idles.starlight_archmage(rig: Rig, t: number)
	local weave = sin(1.42 * t)
	local arc = cos(1.42 * t)
	local spread = 24 + 12 * arc
	hover(
		rig,
		0.11 * arc,
		0.51 + 0.13 * weave,
		turn(2 * weave, 7 * arc, 0),
		turn(-6 + 4 * arc, 0, -5),
		turn(-6 - 4 * arc, 0, 5)
	)
	upper(
		rig,
		turn(9 + 6 * weave, 9 * arc, -3 * arc),
		turn(50 + 17 * weave, 9 * arc, -spread),
		turn(18 + 12 * weave, -9 * arc, -6 + 6 * arc)
	)
end

-- Legendary
function idles.solar_paladin(rig: Rig, t: number)
	local oath = gesture(t, 5.8, 1.12, 1.05, 1.6)
	local guard = gesture(t + 0.38, 5.8, 0.85, 1.3, 1.35)
	local breath = sin(1.9 * t)
	stand(
		rig,
		-0.045 * guard,
		-0.07 + 0.035 * breath + 0.03 * oath,
		turn(3 + 2 * breath, -5, 0),
		11,
		6
	)
	upper(
		rig,
		turn(3 + 7 * oath, 5 - 10 * oath, 0),
		turn(3 + 12 * guard, -5 * guard, 3 * guard),
		turn(2 + 8 * oath, 3 + 2 * oath, 8 + 7 * oath)
	)
end

function idles.eclipse_blade_saint(rig: Rig, t: number)
	local cycle = 4.1
	local phase = 2 * math.pi * t / cycle
	local breath = sin(phase)
	local coil = sin(phase - 1.1)
	local sway = sin(phase - 1.7)
	-- Lead with the hips, lift the hilt, then bring the edge into guard.
	local drive = gesture(t, cycle, 0.7, 0, 1.1)
	local gaze = gesture(t - 0.08, cycle, 0.7, 0, 1.15)
	local draw = gesture(t - 0.13, cycle, 0.65, 0, 1.1)
	local follow = gesture(t - 0.29, cycle, 0.7, 0, 1.15)
	stand(
		rig,
		0.055 * coil + 0.13 * drive,
		-0.25 + 0.05 * breath + 0.11 * drive,
		turn(-9 + 2 * breath + 5 * drive, -8 + 3 * coil + 16 * drive, -3 + 2 * sway + 5 * drive),
		15,
		-12
	)
	upper(
		rig,
		turn(8 - 2 * coil - 4 * gaze, 13 - 5 * sway - 19 * gaze, 3 - 2 * breath),
		turn(13 + 4 * sway - 20 * draw, -6 + 4 * coil, -5 - 3 * breath - 10 * follow),
		cf(0, 0, -0.26 * rig.scale)
			* turn(
				1 + 2 * sway + 13 * draw,
				3 + 2 * coil - 7 * drive,
				-2 - 2 * breath + 14 * follow
			)
	)
end

function idles.glacier_empress(rig: Rig, t: number)
	local wave = sin(1.22 * t)
	local turnAway = gesture(t, 6.2, 1.4, 1.5, 1.7)
	hover(
		rig,
		0,
		0.46 + 0.09 * sin(1.65 * t),
		turn(2, 7 - 10 * turnAway, 0),
		turn(-5 - 3 * wave, 0, -2),
		turn(7 + 3 * wave, 0, 2)
	)
	upper(
		rig,
		turn(6, 13 - 33 * turnAway, -2),
		turn(-6, 0, -8 + 2 * wave),
		turn(14 + 6 * cos(1.22 * t), 9 * wave, -6 + 11 * wave)
	)
end

function idles.bloodmoon_berserker(rig: Rig, t: number)
	local stomp = gesture(t, 1.55, 0.16, 0.06, 0.5)
	local heave = gesture(t + 0.8, 3.1, 0.7, 0.18, 1.1)
	local roll = sin(4.05 * t)
	local shake = gesture(t - 0.3, 3.1, 0.18, 0.44, 0.3) * sin(14 * t)
	stand(
		rig,
		0.1 * roll,
		-0.14 - 0.145 * stomp,
		turn(-10 + 6 * heave, 8 * roll, -4 * roll),
		17,
		-10
	)
	upper(
		rig,
		turn(3 - 7 * stomp, 14 * shake, 4 * roll),
		turn(13 - 11 * roll, -5, -16 - 9 * stomp),
		turn(5 + 9 * heave - 2 * stomp, -6 * roll - 5, 13 + 2 * heave - 2 * roll)
	)
end

-- Mythic
function idles.seraphim_dawnbreaker(rig: Rig, t: number)
	local blessing = 0.5 - 0.5 * cos(1.08 * t)
	local sway = sin(1.08 * t)
	hover(
		rig,
		0.13 * sway,
		0.87 + 0.16 * sin(1.08 * t - 1.1),
		turn(4, 6 * sway, -3 * sway),
		turn(-12 - 6 * blessing, 0, -6),
		turn(-4 + 6 * blessing, 0, 6)
	)
	upper(
		rig,
		turn(3 + 10 * blessing, -5 * sway, 2 * sway),
		turn(14 + 10 * blessing, 0, -20 - 29 * blessing),
		turn(2 + 5 * blessing, -4 * sway, 3 + 11 * blessing)
	)
end

function idles.chrono_sovereign(rig: Rig, t: number)
	-- Two gentle pulses per revolution, with the staff tracing a figure eight.
	local orbit = 1.1 * t
	local phase = orbit + 0.06 * sin(2 * orbit)
	local bob = sin(2 * phase)
	local drift = sin(phase)
	local gaze = phase - 0.26
	local hand = phase - 0.48
	local staff = phase - 0.72
	hover(
		rig,
		0.1 * drift,
		0.63 + 0.13 * bob,
		turn(2 * cos(2 * phase), 8 * drift, 3 * cos(phase)),
		turn(18 + 5 * sin(2 * gaze), 0, -11 - 2 * drift),
		turn(-13 - 5 * sin(2 * hand), 0, 9 - 2 * drift)
	)
	upper(
		rig,
		turn(-5 + 3 * cos(2 * gaze), -13 * sin(gaze), -2 * cos(gaze)),
		turn(42 - 10 * sin(2 * hand), -18 + 6 * cos(hand), -12 - 7 * sin(hand)),
		turn(17 + 8 * sin(2 * staff), 8 * cos(staff), -6 + 13 * sin(staff))
	)
end

function idles.astral_oracle(rig: Rig, t: number)
	local arc = 0.93 * t
	local drift = sin(arc)
	local rise = -cos(arc)
	local trail = sin(arc - 0.7)
	local open = 0.5 - 0.5 * cos(arc - 0.48)
	-- Bank the wings, then sweep the free palm out from the heart at the crest.
	hover(
		rig,
		0.17 * drift,
		0.79 + 0.23 * rise,
		turn(3 + 3 * rise, -10 * drift, -5 * trail),
		turn(-14 + 6 * trail, 0, -5 - 4 * open),
		turn(8 - 5 * trail, 0, 4 + 3 * open)
	)
	upper(
		rig,
		turn(2 + 8 * rise, 6 * drift + 9 * open, 4 * trail),
		turn(0, -29 + 61 * open, 0) * turn(54 - 17 * open, 0, -4 - 28 * open),
		cf(0, 0.12 * open * rig.scale, 0)
			* turn(16 + 9 * rise, 6 * trail, -7 - 7 * drift + 3 * trail)
	)
end

function idles.celestial_dragonlord(rig: Rig, t: number)
	local surge = sin(1.64 * t)
	local flourish = gesture(t, 4.9, 0.76, 0.35, 1.65)
	local sweep = sin(1.64 * t - 0.7)
	hover(
		rig,
		0.11 * sweep,
		0.8 + 0.2 * surge,
		turn(-6 + 5 * surge, -13 + 25 * flourish, -4 * sweep),
		turn(9 + 8 * sweep, 0, -14),
		turn(-20 - 9 * sweep, 0, 12)
	)
	upper(
		rig,
		turn(-6 - 5 * surge, 14 - 24 * flourish, 3 * sweep),
		turn(-9 + 12 * surge, -8, -25 - 13 * flourish),
		turn(8 + 22 * flourish, -12 + 23 * flourish, -16 + 16 * flourish + 5 * sweep)
	)
end

local function motorFor(parent: Instance, name: string): Motor6D?
	local motor = parent:FindFirstChild(name)
	if motor and motor:IsA("Motor6D") and motor.Part0 == parent and motor.Part1 then
		return motor
	end
	return nil
end

local function joint(parent: Instance, name: string, includePivot: boolean?): Joint?
	local motor = motorFor(parent, name)
	if motor then
		return { motor = motor, basis = if includePivot then motor.C0 else motor.C0.Rotation }
	end
	return nil
end

local function bind(model: Model): Rig?
	local root = model:FindFirstChild("HumanoidRootPart")
	local torso = model:FindFirstChild("Torso")
	if not root or not root:IsA("BasePart") or not torso then
		return nil
	end
	local rootJoint = joint(root, "RootJoint")
	local neck = joint(torso, "Neck")
	local leftArm = joint(torso, "Left Shoulder")
	local rightArm = joint(torso, "Right Shoulder")
	local leftHip = joint(torso, "Left Hip", true)
	local rightHip = joint(torso, "Right Hip", true)
	if not (rootJoint and neck and leftArm and rightArm and leftHip and rightHip) then
		return nil
	end

	local p = root.Position
	local key = string.format("%s/%.2f/%.2f/%.2f", model.Name, p.X, p.Y, p.Z)
	local hash = 0
	for i = 1, #key do
		hash = (hash * 31 + string.byte(key, i)) % 65521
	end
	local id = model:GetAttribute("HeroId")
	local weapon = model:GetAttribute("HeroWeapon")
	local bow: Bow? = nil
	if id == "sylvan_ranger" then
		local riser = model:FindFirstChild("BowGrip", true)
		if not riser then
			return nil
		end
		local draw = joint(riser, "Draw")
		local top = joint(riser, "UpperString")
		local bottom = joint(riser, "LowerString")
		if not (draw and top and bottom) then
			return nil
		end
		bow = { draw = draw.motor, strings = { top.motor, bottom.motor } }
	end
	local idle = if model:GetAttribute("HeroRarity") ~= "Common" and type(id) == "string"
		then idles[id]
		else nil
	return {
		root = rootJoint,
		neck = neck,
		leftArm = leftArm,
		rightArm = rightArm,
		leftHip = leftHip,
		rightHip = rightHip,
		weapon = if type(weapon) == "string" then weapon else nil,
		twoHanded = id == "runeblade_knight",
		crossbow = id == "crossbow_scout",
		bow = bow,
		gear = {},
		idle = idle or breathe,
		scale = model:GetScale(),
		phase = 5 * (hash % 1024) / 1024,
		speed = 0.96 + 0.08 * hash / 65521,
		age = 0,
		weight = 0,
		moveSpeed = if model:GetAttribute("Team") == "Enemy"
			then BattleConfig.enemyMoveSpeed
			else BattleConfig.heroMoveSpeed,
		visualSpeed = 0,
		stridePhase = 0,
	}
end

-- Keep a planted foot's lowest corner on the lane as the torso leans.
-- The sign of lift selects the foot that's off the ground.
local function footwork(rig: Rig, body: CFrame, stride: number, lift: number)
	local s = rig.scale
	local counter = body:Inverse()
	move(rig.root, body)
	local left = leg(-0.5 * s, s, turn(stride, 0, -6), true)
	local right = leg(0.5 * s, s, turn(-stride, 0, 6), true)
	move(rig.leftHip, counter * cf(0, math.max(lift, 0) * s, 0) * left)
	move(rig.rightHip, counter * cf(0, math.max(-lift, 0) * s, 0) * right)
end

local function march(rig: Rig)
	local cycle = rig.stridePhase + rig.phase
	local stride = ease(rig.visualSpeed / BattleConfig.enemyMoveSpeed)
	local swing, passing = stride * sin(cycle), stride * cos(cycle)
	local bob = 0.04 * stride * cos(2 * cycle)
	local body = cf(0, (bob - 0.03) * rig.scale, 0) * turn(-9 * stride, 7 * swing, -3 * passing)
	footwork(rig, body, 39 * swing, 0.31 * passing)
	if rig.weapon == "lute" then
		strum(rig, turn(7 * stride, -6 * swing, 2 * passing), 0.65 * swing, 0)
		return
	end
	local left = turn(7 - 32 * swing, 0, -7)
	local right = turn(7 + 14 * swing, 0, 5)
	if rig.bow or rig.twoHanded then
		-- Keep both hands on the same grip.
		right = cf(0, -bob * rig.scale, 0) * turn(8, 0, 0)
		left = right
	elseif rig.crossbow then
		right = turn(9 + 4 * swing, -5 * swing, 0)
	end
	upper(rig, turn(7 * stride, -6 * swing, 2 * passing), left, right)
end

local function attack(rig: Rig, t: number)
	-- Wind up, strike, then recover inside the server's 0.28 second action.
	local release = ease((t - 0.06) / 0.115)
	local wind = ease(t / 0.06) - release
	local hit = release - ease((t - 0.175) / 0.105)
	if rig.weapon == "lute" then
		local body = cf(0, -0.09 * rig.scale * wind, 0)
			* turn(6 * hit, -9 * hit, 5 * wind - 7 * hit)
		footwork(rig, body, 9, 0)
		strum(rig, turn(9 * hit - 5 * wind, 7 * hit, 4 * hit), wind - 1.3 * hit, 0.53 * wind)
		return
	end
	local aimed = rig.bow ~= nil or rig.crossbow
	local twist = if aimed then 0 else 23 * hit - 16 * wind
	local lean = if aimed then -3 * wind + 4 * hit else 5 * wind - 14 * hit
	local s = rig.scale
	local body = cf(0, -s * (0.08 + 0.1 * hit), s * (0.09 * wind - 0.26 * hit))
		* turn(lean, twist, 0)
	footwork(rig, body, 14, 0)
	local left = turn(14 + 18 * wind - 21 * hit, 0, -12)
	local right
	if rig.bow then
		local pull = 0.34 * s * wind
		local aim = cf(0, s * (0.19 * wind + 0.12 * hit), 0.09 * s * hit) * turn(-lean, 0, 0)
		left = aim * cf(0, 0, -pull / 2)
		right = aim * cf(0, 0, pull / 2)
		drawBow(rig.bow, pull)
	elseif rig.crossbow then
		right = cf(0, 0.19 * s * wind, s * (0.24 * hit - 0.16 * wind))
			* turn(3 * wind + 8 * hit, 0, 0)
	elseif rig.weapon == "staff" then
		left = turn(26 + 63 * hit, -13, -19)
		right = cf(0, 0.28 * s * wind, -0.23 * s * hit) * turn(23 * wind - 24 * hit, 0, 8 * wind)
	elseif rig.weapon == "spear" then
		right = cf(0, 0.21 * s * hit, -0.39 * s * hit) * turn(15 * wind - 59 * hit, -8 * hit, 0)
	elseif rig.twoHanded then
		-- With both hands on the hilt, the torso supplies all lateral rotation.
		right = cf(0, 0.17 * s * wind, -0.25 * s * hit) * turn(28 * wind - 35 * hit, 0, 0)
		left = right
	else
		right = cf(0, 0.17 * s * wind, -0.25 * s * hit)
			* turn(32 * wind - 38 * hit, 14 * hit - 12 * wind, 19 * wind - 21 * hit)
		if rig.weapon == "daggers" then
			left = turn(23 * hit - 18 * wind, -16 * wind, 18 * wind - 15 * hit)
		end
	end
	upper(rig, turn(-0.65 * lean, -0.72 * twist, 0), left, right)
end

local function rage(rig: Rig, t: number)
	local rise = ease((t - 0.075) / 0.135)
	local crouch = ease(t / 0.075) - rise
	local peak = rise - ease((t - 0.36) / 0.19)
	local body = cf(0, -rig.scale * (0.03 * peak + 0.25 * crouch), 0)
		* turn(6 * peak - 15 * crouch, -10 * peak, 0)
	footwork(rig, body, 10, 0)
	if rig.weapon == "lute" then
		-- Finish an accented downstroke with a high, open-armed upstroke.
		strum(rig, turn(14 * peak - 8 * crouch, 7 * peak, -8 * peak), -1.3 * crouch, peak)
		return
	end
	local left = turn(18 + 115 * peak, 0, -12 - 25 * peak)
	local lift = if rig.weapon == "greatsword" or rig.weapon == "katana" then 45 else 32
	local right = cf(0, rig.scale * 0.13 * peak, 0) * turn(lift * peak - 17 * crouch, 0, -8 * peak)
	if rig.bow or rig.twoHanded then
		right = cf(0, rig.scale * 0.23 * peak, 0) * turn(17 * peak - 12 * crouch, 0, 0)
		left = right
	end
	upper(rig, turn(13 * peak - 5 * crouch, 0, 0), left, right)
end

local function flare(rig: Rig, spread: number, sweep: number)
	if rig.gear.left and rig.gear.right then
		rig.gear.left.Transform = turn(0, -spread, sweep)
		rig.gear.right.Transform = turn(0, spread, -sweep)
	end
end

-- A death runs once in seconds. Keep the entry pose within a short arc of
-- combat until the transition blend has finished, then allow full rotations.
local function collapse(rig: Rig, d: number)
	local fall = ease((d - 0.14) / 0.41)
	local kick = ease((d - 0.12) / 0.25) - ease((d - 0.37) / 0.23)
	local impact = ease((d - 0.43) / 0.1) - ease((d - 0.53) / 0.07)
	local s = rig.scale
	local body = cf(0, (-0.09 - 1.91 * fall - 0.08 * impact) * s, (0.15 + 1.27 * fall) * s)
		* turn(16 + 66 * fall + 3 * impact, -6 + 10 * fall, 4 - 4 * fall)
	move(rig.root, body)
	move(rig.leftHip, leg(-0.5 * s, s, turn(-14 + 14 * fall + 39 * kick, 0, -9), false))
	move(rig.rightHip, leg(0.5 * s, s, turn(5 - 4 * fall + 16 * kick, 0, 13), false))
	upper(
		rig,
		turn(12 - 20 * fall - 9 * impact, 14 * fall, -6),
		turn(14 - 12 * fall, -4, -24 - 43 * fall - 12 * kick),
		turn(8 - 14 * fall, 4, 18 + 39 * fall + 17 * kick)
	)
	flare(rig, 29 * fall, 8 * fall)
end

-- R6 legs are rigid. Slide the trailing shin back along the lane and bring
-- the other leg forward for a lunge, keeping each low corner on the floor.
local function kneel(rig: Rig, drop: number, pitch: number, both: boolean, lift: number?)
	local s = rig.scale
	local body = cf(0, -1.17 * s * drop, -0.52 * s * drop) * turn(pitch, 0, 0)
	local hips = body:Inverse() * cf(0, 0, body.Z - body.UpVector.Z * s)
	local back = -9 - 71 * drop
	local front = if both then back else 9 + 55 * drop
	move(rig.root, cf(0, (lift or 0) * s, 0) * body)
	move(rig.leftHip, hips * leg(-0.5 * s, s, turn(front, 0, -10), true))
	move(rig.rightHip, hips * leg(0.5 * s, s, turn(back, 0, 10), true))
end

-- The grip is upright in the rest pose. Counter the moving shoulder so
-- a blade can turn point-down without twisting the entire arm behind it.
local function wield(rig: Rig, arm: CFrame, aim: CFrame)
	if rig.gear.grip then
		rig.gear.grip.Transform = arm.Rotation:Inverse() * aim
	end
end

local deaths: { [string]: (Rig, number) -> () } = {}

-- Kneeling Last Stand. Turn the point into the lane, then bow behind the shield.
function deaths.solar_paladin(rig: Rig, d: number)
	local plant = ease((d - 0.12) / 0.47)
	local drop = ease((d - 0.22) / 0.45)
	local bow = ease((d - 0.59) / 0.44)
	kneel(rig, drop, 5 - 17 * drop, false)
	local sword = turn(24 + 34 * plant, 0, 0)
	upper(rig, turn(8 - 40 * bow, 0, 0), turn(11 + 9 * drop, -9, -7), sword)
	wield(rig, sword, turn(12 - 117 * plant, 0, 8 * plant))
end

-- Shadow Vanish. Sweep across the chest, reverse the edge and turn side-on.
function deaths.eclipse_blade_saint(rig: Rig, d: number)
	local cut = ease((d - 0.15) / 0.45)
	local sheath = ease((d - 0.56) / 0.48)
	local spin = ease((d - 0.12) / 1.08)
	hover(
		rig,
		-0.35 * spin,
		-0.24 + 1.23 * spin,
		turn(0, -22 + 302 * spin, 0) * turn(-12 + 21 * cut - 20 * sheath, 0, -13 * cut),
		turn(14 + 24 * cut, 0, -14 + 10 * sheath),
		turn(-17 - 23 * cut, 0, 14)
	)
	local blade = turn(0, -35 + 98 * cut, 0) * turn(26 + 27 * cut - 42 * sheath, 0, 12)
	upper(
		rig,
		turn(3 - 23 * sheath, 17 - 34 * cut, 0),
		turn(43 * sheath, -16, -46 + 51 * sheath),
		blade
	)
	wield(rig, blade, turn(-6 - 61 * cut - 47 * sheath, 86 * cut, 24 - 113 * cut))
end

-- Crystalline Freeze & Shatter. Arrest the whole silhouette at its apex.
function deaths.glacier_empress(rig: Rig, d: number)
	local arch = ease(d / 0.37)
	local crack = (ease((d - 0.43) / 0.14) - ease((d - 0.64) / 0.1)) * sin(75 * d)
	local burst = ease((d - 0.69) / 0.41)
	hover(
		rig,
		-0.45 * burst,
		0.38 + 0.45 * arch - 2.25 * burst,
		turn(13 * arch + 21 * burst, -9, 2 * crack + 51 * burst),
		turn(4 + 46 * burst, 0, -5 + 24 * burst),
		turn(-16 * arch, 0, 6 + 27 * burst)
	)
	local staff = turn(12 + 34 * arch - 40 * burst, 0, 13 + 42 * arch + 26 * burst)
	upper(
		rig,
		turn(19 * arch - 42 * burst, 0, -3 * crack),
		turn(9 + 23 * burst, 0, -20 - 82 * arch + 47 * burst),
		staff
	)
	wield(rig, staff, turn(6, 0, -19 * arch - 95 * burst))
end

-- Defiant Final Roar. The knees hit first, then the arms and head follow.
function deaths.bloodmoon_berserker(rig: Rig, d: number)
	local roar = ease(d / 0.39)
	local crash = ease((d - 0.48) / 0.32)
	local slam = ease((d - 0.53) / 0.33)
	local settle = ease((d - 0.86) / 0.19)
	kneel(rig, crash, 23 * roar - 80 * crash + 8 * settle, true)
	local sword = turn(12 + 93 * roar - 100 * slam, 0, 17 + 14 * roar - 21 * slam)
	upper(
		rig,
		turn(32 * roar - 57 * slam, 0, 0),
		turn(91 * roar - 60 * slam, 0, -25 - 46 * roar + 57 * slam),
		sword
	)
	wield(rig, sword, turn(63 * roar - 94 * slam, 0, -12 * roar))
end

-- Radiant Ascension. Let the feathers open ahead of the palms.
function deaths.seraphim_dawnbreaker(rig: Rig, d: number)
	local rise = ease(d / 1.27)
	local open = ease((d - 0.09) / 0.74)
	local fan = ease(d / 0.48)
	hover(
		rig,
		0,
		0.55 + 1.65 * rise,
		turn(5 + 6 * open, 0, 0),
		turn(-21 + 8 * rise, 0, -5),
		turn(-3 - 9 * rise, 0, 5)
	)
	local sword = turn(0, 0, 18 + 74 * open) * turn(-30 * open, 0, 0)
	upper(rig, turn(5 + 24 * open, 0, 0), turn(8, 0, -22 - 74 * open), sword)
	wield(rig, sword, turn(0, 0, -55 * open))
	flare(rig, 27 * fan, 20 * fan - 8 * rise)
end

-- Temporal Unwind. Evaluate the unwrapped yaw directly so the extra turn
-- survives shortest-arc interpolation and never changes direction.
function deaths.chrono_sovereign(rig: Rig, d: number)
	local spin = ease((d - 0.1) / 1.23)
	local fold = ease((d - 0.24) / 0.83)
	hover(
		rig,
		0,
		0.45 + 0.95 * ease(d / 1.11),
		turn(0, -432 * spin, 0) * turn(6 - 19 * fold, 0, 9 - 9 * fold),
		turn(19 - 24 * fold, 0, -13 + 10 * fold),
		turn(-21 + 13 * fold, 0, 12 - 10 * fold)
	)
	local hand = turn(0, 54 * fold, 0) * turn(29 - 14 * fold, 0, 33 - 39 * fold)
	upper(
		rig,
		turn(7 - 29 * fold, 19, 0),
		turn(0, -64 * fold, 0) * turn(47, 0, -70 + 79 * fold),
		hand
	)
	wield(rig, hand, turn(7, 0, -41 + 217 * fold))
end

-- Celestial Prayer. Bring both hands to the staff before inclining the head.
function deaths.astral_oracle(rig: Rig, d: number)
	local pray = ease((d - 0.06) / 0.61)
	local bow = ease((d - 0.45) / 0.66)
	hover(
		rig,
		0,
		0.6 + 1.2 * ease(d / 1.29),
		turn(3 - 17 * bow, 0, 0),
		turn(-14 + 18 * bow, 0, -4),
		turn(7 - 9 * pray, 0, 4)
	)
	local staff = turn(0, 62 * pray, 0) * turn(17 - 9 * pray, 0, -4)
	local palm = turn(0, -63 * pray, 0) * turn(32 + 32 * pray, 0, -13 + 13 * pray)
	upper(rig, turn(6 - 35 * bow, 0, 0), palm, staff)
	wield(rig, staff, turn(15 * bow, 0, 5 * pray))
	flare(rig, -22 * pray, -8 * bow)
end

-- Draconic Fall. Rear up, drive the spear into the lane, then fold the wings.
function deaths.celestial_dragonlord(rig: Rig, d: number)
	local rear = ease(d / 0.43)
	local strike = ease((d - 0.46) / 0.32)
	local settle = ease((d - 0.78) / 0.27)
	local pitch = 21 * rear - 67 * strike + 11 * settle
	local lift = (0.41 + 0.84 * rear) * (1 - strike)
	kneel(rig, strike, pitch, false, lift)
	local spear = turn(15 + 73 * rear - 35 * strike, 0, 12 - 12 * strike)
	upper(
		rig,
		turn(26 * rear - 45 * strike, 0, 0),
		turn(-24 * rear + 44 * strike, 0, -16 - 53 * rear + 47 * strike),
		spear
	)
	wield(rig, spear, turn(32 * rear - 108 * strike - 16 * settle, 0, 5 * strike))
	flare(rig, 30 * rear - 53 * settle, 16 * rear - 27 * strike)
end

local fadeSeconds = 0.28
type FadeTargets = { parts: { [BasePart]: number }, decals: { [Decal]: number } }
type Death = {
	deathStart: number,
	duration: number,
	pose: (Rig, number) -> (),
	sparks: ParticleEmitter?,
	visible: FadeTargets?,
	finished: boolean,
}

local function startDeath(model: Model, rig: Rig): Death
	-- Equipment may replicate after the six body joints have already bound.
	local arm = rig.rightArm.motor.Part1
	local torso = rig.root.motor.Part1
	if arm and torso then
		rig.gear = {
			grip = motorFor(arm, "WeaponGrip"),
			left = motorFor(torso, "Left Wing"),
			right = motorFor(torso, "Right Wing"),
		}
	end
	local id = model:GetAttribute("HeroId")
	local hero = if type(id) == "string" then HeroCatalog.getById(id) else nil
	local pose = if hero then deaths[hero.id] else nil
	local sparks = nil
	if pose and hero then
		local shadow = hero.id == "eclipse_blade_saint"
		local color = if shadow
			then Color3.fromHex("211332")
			elseif hero.id == "celestial_dragonlord" then Color3.fromHex("ff7136")
			else hero.visual.accent
		local s = rig.scale
		sparks = Instance.new("ParticleEmitter")
		sparks.Name = "DeathSparks"
		sparks.Enabled = false
		sparks.Color = ColorSequence.new(color)
		sparks.LightEmission = if shadow then 0 else 0.85
		sparks.Size = NumberSequence.new((if shadow then 1.4 else 0.64) * s, 0)
		sparks.Transparency = NumberSequence.new(0.08, 1)
		sparks.Rate = 52
		sparks.Lifetime = NumberRange.new(0.18, fadeSeconds)
		sparks.Speed = NumberRange.new(4 * s, 10 * s)
		sparks.SpreadAngle = Vector2.new(130, 130)
		sparks.Parent = rig.root.motor.Part1
	end
	return {
		deathStart = rig.age,
		duration = BattleConfig.deathDuration(if hero then hero.rarity else "Common"),
		pose = pose or collapse,
		sparks = sparks,
		finished = false,
	}
end

local function captureVisible(model: Model): FadeTargets
	local visible: FadeTargets = { parts = {}, decals = {} }
	for _, item in model:GetDescendants() do
		if item:IsA("BasePart") and item.Transparency < 1 then
			visible.parts[item] = item.Transparency
		elseif item:IsA("Decal") and item.Transparency < 1 then
			visible.decals[item] = item.Transparency
		end
	end
	return visible
end

local function setFade(visible: FadeTargets, alpha: number)
	for part, original in visible.parts do
		part.Transparency = original + (1 - original) * alpha
	end
	for decal, original in visible.decals do
		decal.Transparency = original + (1 - original) * alpha
	end
end

local function die(model: Model, rig: Rig, death: Death, d: number)
	if death.finished then
		return
	end
	death.pose(rig, d)
	local fadeStart = death.duration - fadeSeconds
	if death.sparks then
		death.sparks.Enabled = d >= 0.67 and d < fadeStart
	end
	if d < fadeStart then
		return
	end
	-- Capture once, just before the fade, so late-replicating equipment joins
	-- in and a partially transparent piece never becomes more opaque.
	local visible = death.visible or captureVisible(model)
	death.visible = visible
	local alpha = ease((d - fadeStart) / fadeSeconds)
	setFade(visible, alpha)
	death.finished = alpha == 1
end

local function clearDeath(death: Death)
	if death.sparks then
		death.sparks:Destroy()
	end
	if death.visible then
		setFade(death.visible, 0)
	end
end

type Entry = {
	rig: Rig?,
	state: string?,
	actionTime: number?,
	elapsed: number,
	previous: { [Motor6D]: CFrame }?,
	previousFootLevel: number?,
	death: Death?,
}

-- Blending the hip and torso rotations separately can drive the corner of a
-- rigid R6 foot through the lane even when both endpoint poses are planted.
local function soleHeight(body: CFrame, hip: Motor6D, scale: number): number
	local at = body * hip.C0 * hip.Transform * hip.C1:Inverse()
	local edge = 0.5 * (math.abs(at.RightVector.Y) + math.abs(at.LookVector.Y))
	return at.Y - (math.abs(at.UpVector.Y) + edge) * scale
end

local function footLevel(rig: Rig): (number, CFrame)
	local root = rig.root.motor
	local body = root.C0 * root.Transform * root.C1:Inverse()
	local left = soleHeight(body, rig.leftHip.motor, rig.scale)
	local right = soleHeight(body, rig.rightHip.motor, rig.scale)
	return math.min(left, right), body
end

-- Capture the actual pose once on a transition, including an interrupted swing
-- or a bow mid-draw. Idle cycles and combat poses can then blend in either direction.
local function snapshot(rig: Rig): { [Motor6D]: CFrame }
	local pose: { [Motor6D]: CFrame } = {}
	for _, j in { rig.root, rig.neck, rig.leftArm, rig.rightArm, rig.leftHip, rig.rightHip } do
		pose[j.motor] = j.motor.Transform
	end
	for _, motor in rig.gear do
		pose[motor] = motor.Transform
	end
	if rig.bow then
		pose[rig.bow.draw] = rig.bow.draw.Transform
		for _, thread in rig.bow.strings do
			pose[thread] = thread.Transform
		end
	end
	return pose
end

local function animate(model: Model, rig: Rig, entry: Entry, dt: number)
	rig.age += dt
	local mode = model:GetAttribute("BattleState")
	local state = if type(mode) == "string" then mode else nil
	local stamp = if state == "Attack" or state == "Rage"
		then model:GetAttribute("BattleActionTime")
		else nil
	local actionTime = if type(stamp) == "number" then stamp else nil
	if state ~= entry.state or actionTime ~= entry.actionTime then
		if entry.death then
			clearDeath(entry.death)
			entry.death = nil
		end
		if state == "Dead" then
			entry.death = startDeath(model, rig)
		end
		entry.previous = snapshot(rig)
		entry.previousFootLevel = if entry.death then nil else footLevel(rig)
		entry.state = state
		entry.actionTime = actionTime
		entry.elapsed = 0
	end
	if entry.previous then
		for _, motor in rig.gear do
			motor.Transform = CFrame.identity
		end
		if rig.bow and (state == "March" or state == "Rage" or state == "Dead") then
			-- These poses hold the bow at rest, even if a draw was interrupted.
			drawBow(rig.bow, 0)
		end
	end
	rig.weight = 1
	entry.elapsed = if entry.death then rig.age - entry.death.deathStart else entry.elapsed + dt
	if entry.death then
		die(model, rig, entry.death, entry.elapsed)
	elseif state == "March" then
		march(rig)
	elseif state == "Attack" then
		attack(rig, entry.elapsed)
	elseif state == "Rage" then
		rage(rig, entry.elapsed)
	else
		rig.weight = ease(rig.age / 0.45)
		rig.idle(rig, rig.age * rig.speed + rig.phase)
	end
	if entry.previous then
		local duration = if state == "Attack" or state == "Rage"
			then 0.11
			elseif entry.death then 0.14
			else 0.15
		local alpha = ease(entry.elapsed / duration)
		-- Preserve the clearance of hovering heroes as they enter or leave idle.
		local from = entry.previousFootLevel
		local goal = if state then -3 * rig.scale else footLevel(rig)
		for motor, pose in entry.previous do
			motor.Transform = pose:Lerp(motor.Transform, alpha)
		end
		if alpha == 1 then
			entry.previous = nil
		elseif from then
			local height = from + (goal - from) * alpha
			local level, body = footLevel(rig)
			local lift = body:VectorToObjectSpace(Vector3.new(0, height - level, 0))
			for _, hip in { rig.leftHip, rig.rightHip } do
				hip.motor.Transform += hip.basis:VectorToObjectSpace(lift)
			end
		end
	end
end

local active: { [Model]: Entry } = {}
local connection: RBXScriptConnection? = nil

-- Move once per client frame, independent of the server's slower target updates.
-- Leave Motor6D writes in PreSimulation so the whole pose applies together.
local function updatePositions(dt: number)
	dt = math.min(dt, 0.1)
	local alpha = 1 - math.exp(-14 * dt)
	local speedAlpha = 1 - math.exp(-10 * dt)
	for model, entry in active do
		local rig = entry.rig
		local sample = model:GetAttribute("BattleCFrame")
		if not rig or typeof(sample) ~= "CFrame" then
			continue
		end
		if sample == rig.visualCFrame and rig.visualSpeed < 0.01 then
			continue
		end
		local current = rig.visualCFrame or model:GetPivot()
		if (sample.Position - current.Position).Magnitude > 14 then
			rig.visualCFrame = sample
			rig.motionTarget = sample
			rig.visualSpeed = 0
			model:PivotTo(sample)
			continue
		end
		-- Feed each packet into the exponential blend at marching speed. Limit
		-- buffering to one 20 Hz update so late packets never build up a queue.
		local previous = rig.motionTarget or current
		local gap = (sample.Position - previous.Position).Magnitude
		local step = math.max(rig.moveSpeed * dt, gap - rig.moveSpeed / 20)
		local target = if gap > step then previous:Lerp(sample, step / gap) else sample
		rig.motionTarget = target
		local delta = target.Position - current.Position
		local settled = delta.Magnitude < 0.001
			and (target.LookVector - current.LookVector).Magnitude < 0.001
		local nextFrame = if settled then target else current:Lerp(target, alpha)
		if nextFrame ~= current then
			model:PivotTo(nextFrame)
		end
		rig.visualCFrame = nextFrame

		-- Filter the speed between packets. Integrate the stride continuously so
		-- stopping and resuming never reset a foot to a different phase.
		local travel = nextFrame.Position - current.Position
		local speed = Vector3.new(travel.X, 0, travel.Z).Magnitude / math.max(dt, 1 / 240)
		rig.visualSpeed += (speed - rig.visualSpeed) * speedAlpha
		rig.stridePhase += math.min(rig.visualSpeed, rig.moveSpeed) * rig.speed * dt
	end
end

local function detach(model: Model)
	local entry = active[model]
	if not entry then
		return
	end
	active[model] = nil
	if entry.death then
		clearDeath(entry.death)
	end
	local rig = entry.rig
	if rig then
		for _, j in { rig.root, rig.neck, rig.leftArm, rig.rightArm, rig.leftHip, rig.rightHip } do
			j.motor.Transform = CFrame.identity
		end
		for _, motor in rig.gear do
			motor.Transform = CFrame.identity
		end
		if rig.bow then
			drawBow(rig.bow, 0)
		end
	end
	if connection and not next(active) then
		connection:Disconnect()
		connection = nil
	end
end

local function step(dt: number)
	dt = math.min(dt, 0.1)
	for model, entry in active do
		if not model.Parent then
			detach(model)
			continue
		end
		-- A replicated tag may arrive before all motors and their Part1s.
		local rig = entry.rig
		if not rig then
			rig = bind(model)
			entry.rig = rig
		end
		if rig then
			animate(model, rig, entry, dt)
		end
	end
end

function HeroIdleAnimator.attach(model: Model): () -> ()
	local entry: Entry = active[model] or { rig = nil, elapsed = 0 }
	active[model] = entry
	if not connection then
		connection = RunService.PreSimulation:Connect(step)
	end
	return function()
		if active[model] == entry then
			detach(model)
		end
	end
end

local watching: { [Model]: { ancestry: RBXScriptConnection, tags: number } } = {}
local started = false

local function added(instance: Instance)
	if not instance:IsA("Model") then
		return
	end
	-- Combat models can carry both tags. Share one binding until both leave.
	local watch = watching[instance]
	if watch then
		watch.tags += 1
		return
	end
	local model = instance
	local release: (() -> ())? = nil
	local function refresh()
		if not watching[model] then
			return
		end
		if model:IsDescendantOf(workspace) then
			release = HeroIdleAnimator.attach(model)
		elseif release then
			release()
			release = nil
		end
	end
	-- Tagged models can move between storage and Workspace without a tag event.
	watching[model] = { ancestry = model.AncestryChanged:Connect(refresh), tags = 1 }
	-- Let the builder finish parenting and positioning a newly tagged model.
	task.defer(refresh)
end

local function removed(instance: Instance)
	if not instance:IsA("Model") then
		return
	end
	local watch = watching[instance]
	if not watch then
		return
	end
	watch.tags -= 1
	if watch.tags == 0 then
		watch.ancestry:Disconnect()
		watching[instance] = nil
		detach(instance)
	end
end

local function animateRuneStones()
	local runeTag = "FloatingRuneStone"
	local stones: { [Model]: { rest: CFrame?, age: number } } = {}
	local function track(instance: Instance)
		if instance:IsA("Model") then
			stones[instance] = { rest = nil, age = 0 }
		end
	end
	CollectionService:GetInstanceAddedSignal(runeTag):Connect(track)
	CollectionService:GetInstanceRemovedSignal(runeTag):Connect(function(instance)
		if instance:IsA("Model") then
			stones[instance] = nil
		end
	end)
	for _, instance in CollectionService:GetTagged(runeTag) do
		track(instance)
	end

	RunService.Heartbeat:Connect(function(dt)
		for stone, motion in stones do
			if stone.PrimaryPart and not stone:GetAttribute("HiddenForSummon") then
				-- Wait for the replicated core, then always move from its original pivot.
				local rest = motion.rest or stone:GetPivot()
				motion.rest = rest
				motion.age += dt
				local t = motion.age
				stone:PivotTo(rest * cf(0, 0.45 * sin(1.8 * t), 0) * CFrame.Angles(0, 0.55 * t, 0))
			end
		end
	end)
end

local function watchTag(name: string): boolean
	-- Older static previews may lack the CollectionService signals.
	local ok, addedSignal, removedSignal = pcall(function()
		return CollectionService:GetInstanceAddedSignal(name),
			CollectionService:GetInstanceRemovedSignal(name)
	end)
	if not ok then
		return false
	end
	addedSignal:Connect(added)
	removedSignal:Connect(removed)
	for _, instance in CollectionService:GetTagged(name) do
		added(instance)
	end
	return true
end

function HeroIdleAnimator.start()
	if started or not watchTag(tag) then
		return
	end
	started = true
	watchTag(battleTag)
	RunService.Heartbeat:Connect(updatePositions)
	animateRuneStones()
end

return HeroIdleAnimator
