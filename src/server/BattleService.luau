--!strict
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local BattleConfig = require(ReplicatedStorage.Shared.BattleConfig)
local Catalog = require(ReplicatedStorage.Shared.HeroCatalog)
local Config = require(ReplicatedStorage.Shared.MapConfig)
local Visuals = require(ReplicatedStorage.Shared.HeroVisuals)

local BattleService = {}
local request = ReplicatedStorage:WaitForChild("BattleRequest") :: RemoteEvent
local event = ReplicatedStorage:WaitForChild("BattleEvent") :: RemoteEvent
local encounters = BattleConfig.getEncounters()
local entrance = CFrame.lookAt(
	Vector3.new(0, 4.5, Config.entranceZ + 4),
	Vector3.new(0, 4.5, Config.entranceZ - 40)
)
local ground = 0.21
local motionInterval = 1 / 20
local enemyColor = Color3.fromHex("ff4964")
local healColor = Color3.fromHex("55ffb4")
local goldColor = Color3.fromHex("ffdf46")

type SummonService = typeof(require(script.Parent.SummonService))
type Deployed = { uid: string, hero: Catalog.Hero, slotIndex: number, row: Catalog.FormationRow }
type Fighter = {
	hero: Catalog.Hero,
	model: Model,
	alive: boolean,
	isEnemy: boolean,
	pos: Vector3,
	facing: Vector3,
	aim: Vector3,
	steering: Vector3,
	lastMotion: CFrame,
	motionElapsed: number,
	wave: number,
	reward: number,
	hp: number,
	maxHp: number,
	attack: number,
	attackCooldown: number,
	range: number,
	attackTimer: number,
	actionTimer: number,
	rage: number,
	shield: number,
	shieldTimer: number,
	atkBuff: number,
	speedBuff: number,
	buffTimer: number,
	slowRatio: number,
	slowTimer: number,
}
type Run = {
	player: Player,
	state: BattleConfig.BattleState,
	folder: Folder,
	heroes: { Fighter },
	enemies: { Fighter },
	armyReady: boolean,
	finishAt: number?,
	streamFocus: BasePart?,
	remaining: { [number]: number },
	engaged: { [number]: boolean },
}
type Session = {
	state: BattleConfig.BattleState,
	run: Run?,
	restartAt: number,
	requests: number,
	resetAt: number,
}
local sessions: { [Player]: Session } = {}
local battles: Folder
local summons: SummonService

local function teleport(player: Player, destination: CFrame)
	local character = player.Character
	local root = character and character:FindFirstChild("HumanoidRootPart")
	if character and root and root:IsA("BasePart") then
		root.AssemblyLinearVelocity = Vector3.zero
		root.AssemblyAngularVelocity = Vector3.zero
		character:PivotTo(destination)
	end
end

local function returnHome(player: Player)
	local spawnPoint = summons.getSpawnCFrame(player)
	if spawnPoint then
		teleport(player, spawnPoint * CFrame.new(0, 3.5, 0))
	end
end

local function gold(amount: number): string
	if amount >= 1e6 then
		return math.round(amount / 1e4) / 100 .. "Mg"
	elseif amount >= 1e3 then
		return math.round(amount / 10) / 100 .. "Kg"
	end
	return amount .. "g"
end

local function vfx(run: Run, effect: BattleConfig.VfxEvent)
	event:FireClient(run.player, "Vfx", effect)
end

local function updateBar(unit: Fighter)
	-- Keep the R6 rig's health consistent with the authoritative combat bar.
	local humanoid = unit.model:FindFirstChildOfClass("Humanoid")
	if humanoid then
		humanoid.MaxHealth = unit.maxHp
		humanoid.Health = unit.hp
	end
	Visuals.updateCombatBar(
		unit.model,
		unit.hp,
		unit.maxHp,
		unit.shield,
		unit.rage,
		BattleConfig.rageAttacks
	)
end

local function spawnFighter(
	run: Run,
	hero: Catalog.Hero,
	pos: Vector3,
	wave: number,
	enemy: BattleConfig.WaveUnit?,
	deployed: Deployed?
): Fighter?
	if not run.folder.Parent then
		return nil
	end
	local model = Visuals.buildModel(hero, {
		scale = if enemy then enemy.scale else 0.82,
		enemy = enemy ~= nil,
		combatBar = true,
		nameplate = false,
	})
	-- The run can end while Roblox resolves an avatar. A new run always
	-- owns a different folder, even when started by the same player.
	if not run.folder.Parent then
		model:Destroy()
		return nil
	end
	local stats = enemy or hero
	local facing = Vector3.new(0, 0, if enemy then 1 else -1)
	local spawnCFrame = CFrame.lookAt(pos, pos + facing)
	local unit: Fighter = {
		hero = hero,
		model = model,
		alive = true,
		isEnemy = enemy ~= nil,
		pos = pos,
		facing = facing,
		aim = facing,
		steering = Vector3.zero,
		lastMotion = spawnCFrame,
		motionElapsed = 0,
		wave = wave,
		reward = if enemy then enemy.reward else 0,
		hp = stats.hp,
		maxHp = stats.hp,
		attack = stats.attack,
		attackCooldown = stats.attackCooldown,
		range = stats.range,
		attackTimer = 0,
		actionTimer = 0,
		rage = 0,
		shield = 0,
		shieldTimer = 0,
		atkBuff = 0,
		speedBuff = 0,
		buffTimer = 0,
		slowRatio = 0,
		slowTimer = 0,
	}
	model:SetAttribute("Team", if unit.isEnemy then "Enemy" else "Hero")
	if deployed then
		model:SetAttribute("Uid", deployed.uid)
		model:SetAttribute("SlotIndex", deployed.slotIndex)
		model:SetAttribute("Row", deployed.row)
	end
	model:SetAttribute("Alive", true)
	model.ModelStreamingMode = Enum.ModelStreamingMode.Atomic
	model:PivotTo(spawnCFrame)
	model:SetAttribute("BattleCFrame", spawnCFrame)
	updateBar(unit)
	model.Parent = run.folder
	return unit
end

local function rowX(index: number, count: number, spacing: number): number
	return (index - (count + 1) / 2) * math.min(spacing, 28 / math.max(1, count - 1))
end

local function spawnArmy(run: Run, deployed: { Deployed })
	-- getDeployedHeroes returns a slot-ordered snapshot. Preserve that order
	-- within each rank, even when a player overrides a hero's usual role.
	for rank, row in Catalog.formationRows do
		local members: { Deployed } = {}
		for _, entry in deployed do
			if entry.row == row then
				table.insert(members, entry)
			end
		end
		local z = Config.entranceZ - 8 - (#Catalog.formationRows - rank) * 7
		for index, entry in members do
			local x = rowX(index, #members, 5.5)
			local fighter = spawnFighter(run, entry.hero, Vector3.new(x, ground, z), 0, nil, entry)
			if not fighter then
				return
			end
			table.insert(run.heroes, fighter)
		end
	end
	run.armyReady = true
end

local function spawnEncounter(run: Run, index: number)
	local encounter = encounters[index]
	if not encounter then
		return
	end
	-- Load the next wave off the Heartbeat thread. Do not expose a partial
	-- wave to targeting while another enemy's outfit is still being fetched.
	local wave: { Fighter } = {}
	for _, unit in encounter.units do
		task.spawn(Visuals.preload, assert(Catalog.getById(unit.heroId)))
	end
	for i, unit in encounter.units do
		local x = rowX(i, #encounter.units, 6)
		local z = encounter.z + (if i % 2 == 0 then 1.5 else -1.5)
		local hero = assert(Catalog.getById(unit.heroId))
		local fighter = spawnFighter(run, hero, Vector3.new(x, ground, z), index, unit, nil)
		if not fighter then
			return
		end
		table.insert(wave, fighter)
	end
	run.remaining[index] = #wave
	for _, fighter in wave do
		table.insert(run.enemies, fighter)
	end
end

-- Only the client moves the anchored rig after spawn. Combat always uses unit.pos.
local function publishMotion(unit: Fighter)
	local last = unit.lastMotion
	if (unit.pos - last.Position).Magnitude > 0.03 or unit.facing:Dot(last.LookVector) < 0.999 then
		unit.lastMotion = CFrame.lookAt(unit.pos, unit.pos + unit.facing)
		unit.model:SetAttribute("BattleCFrame", unit.lastMotion)
	end
end

local function updateMotion(unit: Fighter, dt: number, immediate: boolean)
	local facing, aim = unit.facing, unit.aim
	if facing:Dot(aim) < 0 then
		-- Turn through a perpendicular heading instead of normalizing a zero
		-- vector when a healer turns to an ally directly behind them.
		local side = Vector3.new(-facing.Z, 0, facing.X)
		aim = if side:Dot(aim) < 0 then -side else side
	end
	unit.facing = facing:Lerp(aim, math.min(0.4, 10 * dt)).Unit
	unit.motionElapsed += dt
	if immediate or unit.motionElapsed >= motionInterval then
		unit.motionElapsed = if immediate then 0 else unit.motionElapsed % motionInterval
		publishMotion(unit)
	end
end

local function defeat(run: Run, unit: Fighter)
	-- Keep the rig and its motors intact for the client-side death pose.
	local model = unit.model
	unit.alive = false
	publishMotion(unit)
	model:SetAttribute("Alive", false)
	model:SetAttribute("BattleState", "Dead")
	if Visuals.hideCombatBar then
		Visuals.hideCombatBar(model)
	else
		local head = model:FindFirstChild("Head")
		local bar = head and head:FindFirstChild("CombatBar")
		if bar and bar:IsA("BillboardGui") then
			bar.Enabled = false
		end
	end
	local rarity: Catalog.Rarity = unit.hero.rarity
	task.delay(BattleConfig.deathDuration(rarity), function()
		if model.Parent then
			model:Destroy()
		end
	end)

	local state = run.state
	if unit.isEnemy then
		run.remaining[unit.wave] -= 1
		state.kills += 1
		state.earned += unit.reward
		summons.grantGold(run.player, unit.reward)
		vfx(run, {
			kind = "gold",
			fromPos = unit.pos,
			toPos = unit.pos,
			color = goldColor,
			label = "+" .. gold(unit.reward),
		})
	else
		state.aliveHeroes -= 1
	end
	vfx(run, {
		kind = "ko",
		fromPos = unit.pos,
		toPos = unit.pos,
		color = Catalog.rarities[rarity].color,
		rarity = rarity,
		heroId = unit.hero.id,
		isEnemy = unit.isEnemy,
	})
	event:FireClient(run.player, "State", state)
end

local function damage(run: Run, target: Fighter, amount: number): number
	if not target.alive then
		return 0
	end
	local absorbed = math.min(amount, target.shield)
	target.shield -= absorbed
	local lost = math.min(target.hp, amount - absorbed)
	target.hp -= lost
	if target.hp > 0 then
		updateBar(target)
	else
		defeat(run, target)
	end
	return lost
end

local function heal(unit: Fighter, amount: number)
	unit.hp = math.min(unit.maxHp, unit.hp + math.round(amount))
end

local function rally(run: Run, caster: Fighter, def: BattleConfig.RageDef)
	for _, ally in run.heroes do
		if not ally.alive or (ally.pos - caster.pos).Magnitude > def.radius then
			continue
		end
		if def.kind == "heal" then
			heal(ally, ally.maxHp * (def.healRatio or 0.3))
		elseif def.kind == "buff" then
			ally.atkBuff = def.atkBuff or 0
			ally.speedBuff = def.speedBuff or 0
			ally.buffTimer = def.duration or 6
		end
		if def.kind == "shield" or def.shieldRatio then
			ally.shield = math.round(ally.maxHp * (def.shieldRatio or 0.35))
			ally.shieldTimer = def.duration or 5.5
		end
		updateBar(ally)
	end
end

local function castRage(run: Run, caster: Fighter, target: Fighter, power: number)
	local def = BattleConfig.getRage(caster.hero.id)
	local kind: BattleConfig.RageKind = def.kind
	vfx(run, {
		kind = "rage",
		fromPos = caster.pos,
		toPos = target.pos,
		color = def.color,
		radius = def.radius,
		label = def.name .. "!",
		rageKind = kind,
	})
	local aura = kind == "heal" or kind == "shield" or kind == "buff"
	if aura then
		rally(run, caster, def)
		if kind == "heal" or def.powerMult <= 0 then
			return
		end
	end
	local center = if aura then caster.pos else target.pos
	local direction = target.pos - caster.pos
	local forward = if direction.Magnitude > 0 then direction.Unit else Vector3.new(0, 0, -1)
	local dealt = 0
	for _, enemy in run.enemies do
		if not enemy.alive then
			continue
		end
		local hit = (enemy.pos - center).Magnitude <= def.radius
		local amount = power * def.powerMult
		if kind == "pierce" then
			local delta = enemy.pos - caster.pos
			local depth = delta:Dot(forward)
			hit = depth >= 0
				and depth <= direction.Magnitude + def.radius
				and (delta - forward * depth).Magnitude <= 3.5
		elseif kind == "execute" then
			hit = enemy == target
			if enemy.hp < 0.4 * enemy.maxHp then
				amount *= 1.3
			end
		end
		if hit then
			if def.slowRatio then
				enemy.slowRatio = def.slowRatio
				enemy.slowTimer = def.duration or 3
			end
			dealt += damage(run, enemy, amount)
		end
	end
	if def.lifesteal then
		heal(caster, dealt * def.lifesteal)
	end
end

local function tickTimers(unit: Fighter, dt: number)
	if unit.buffTimer > 0 then
		unit.buffTimer -= dt
		if unit.buffTimer <= 0 then
			unit.atkBuff, unit.speedBuff = 0, 0
		end
	end
	if unit.slowTimer > 0 then
		unit.slowTimer -= dt
		if unit.slowTimer <= 0 then
			unit.slowRatio = 0
		end
	end
	if unit.shieldTimer > 0 then
		unit.shieldTimer -= dt
		if unit.shieldTimer <= 0 then
			unit.shield = 0
			updateBar(unit)
		end
	end
	unit.attackTimer -= dt * (1 - unit.slowRatio)
	if unit.actionTimer > 0 then
		unit.actionTimer -= dt
		if unit.actionTimer <= 0 then
			unit.model:SetAttribute("BattleState", nil)
		end
	end
end

local function nearest(unit: Fighter, opponents: { Fighter }): (Fighter?, number)
	local enemy = unit.isEnemy
	local best = if enemy then math.huge else 55
	local target: Fighter? = nil
	local distance = math.huge
	for _, other in opponents do
		if not other.alive then
			continue
		end
		local d = (other.pos - unit.pos).Magnitude
		local score = d - (if enemy and other.hero.role == "Tank" then 1.5 else 0)
		if score <= best then
			target, distance, best = other, d, score
		end
	end
	return target, distance
end

local function wounded(healer: Fighter, allies: { Fighter }): Fighter?
	local lowest = 0.85
	local target: Fighter? = nil
	for _, ally in allies do
		local ratio = ally.hp / ally.maxHp
		if
			ally.alive
			and ratio < lowest
			and (ally.pos - healer.pos).Magnitude <= healer.range + 6
		then
			lowest, target = ratio, ally
		end
	end
	return target
end

local function march(
	unit: Fighter,
	allies: { Fighter },
	destination: Vector3,
	stopRange: number,
	speed: number,
	dt: number
)
	local delta = destination - unit.pos
	local distance = delta.Magnitude
	local remaining = distance - stopRange
	if remaining < 0.01 then
		unit.steering = Vector3.zero
		if unit.model:GetAttribute("BattleState") == "March" then
			unit.model:SetAttribute("BattleState", nil)
		end
		return
	end
	local direction = delta.Unit
	local separation = Vector3.zero
	for _, other in allies do
		if other ~= unit and other.alive then
			local apart = unit.pos - other.pos
			local gap = apart.Magnitude
			if gap < 3.4 then
				separation += apart * ((1 - gap / 3.4) / math.max(gap, 1))
			end
		end
	end
	-- Only steer sideways. Ease out of separation near the stopping point so
	-- allies can settle at the same depth without pushing each other back.
	local side = Vector3.new(-direction.Z, 0, direction.X)
	local push = math.clamp(separation:Dot(side), -0.75, 0.75)
	unit.steering = unit.steering:Lerp(side * push, 1 - math.exp(-10 * dt))
	local drift = unit.steering:Dot(side) * math.min(1, remaining / 3.4)
	local heading = (direction + side * drift).Unit
	local pos = unit.pos + heading * math.min(speed * dt, remaining)
	unit.pos = Vector3.new(math.clamp(pos.X, -14, 14), ground, pos.Z)
	unit.aim = heading
	if unit.actionTimer <= 0 and unit.model:GetAttribute("BattleState") ~= "March" then
		unit.model:SetAttribute("BattleState", "March")
	end
end

local function attack(run: Run, unit: Fighter, target: Fighter, healing: boolean, dt: number)
	local friendly = not unit.isEnemy
	if friendly then
		unit.rage += 1
	end
	local rage = unit.rage >= BattleConfig.rageAttacks
	local power = unit.attack * (1 + unit.atkBuff)
	unit.attackTimer = unit.attackCooldown / (1 + unit.speedBuff)
	unit.actionTimer = if rage then 0.55 else 0.28
	unit.steering = Vector3.zero
	local delta = target.pos - unit.pos
	if delta.Magnitude > 0.01 then
		unit.aim = delta.Unit
	end
	updateMotion(unit, dt, true)
	unit.model:SetAttribute("BattleActionTime", os.clock())
	unit.model:SetAttribute("BattleState", if rage then "Rage" else "Attack")
	if rage then
		unit.rage = 0
		castRage(run, unit, target, power)
	elseif healing then
		heal(target, power * 1.15)
		updateBar(target)
		vfx(run, { kind = "heal", fromPos = unit.pos, toPos = target.pos, color = healColor })
	else
		vfx(run, {
			kind = if unit.range <= 6 then "melee" else "projectile",
			fromPos = unit.pos,
			toPos = target.pos,
			color = if friendly then unit.hero.visual.accent else enemyColor,
		})
		damage(run, target, power)
	end
	if friendly then
		updateBar(unit)
	end
end

local function advance(run: Run, unit: Fighter, dt: number)
	local friendly = not unit.isEnemy
	if not friendly and not run.engaged[unit.wave] then
		for _, hero in run.heroes do
			if hero.alive and math.abs(hero.pos.Z - encounters[unit.wave].z) <= 45 then
				run.engaged[unit.wave] = true
				break
			end
		end
		if not run.engaged[unit.wave] then
			return
		end
	end
	if friendly and unit.hero.role == "Healer" and unit.attackTimer <= 0 then
		local ally = wounded(unit, run.heroes)
		if ally then
			attack(run, unit, ally, true, dt)
			return
		end
	end
	local target, distance = nearest(unit, if friendly then run.enemies else run.heroes)
	if target and distance <= unit.range then
		if unit.attackTimer <= 0 then
			attack(run, unit, target, false, dt)
			return
		end
		unit.steering = Vector3.zero
		if unit.actionTimer <= 0 then
			if distance > 0.01 then
				unit.aim = (target.pos - unit.pos).Unit
			end
			if unit.model:GetAttribute("BattleState") == "March" then
				unit.model:SetAttribute("BattleState", nil)
			end
		end
	elseif friendly or target then
		local allies = if friendly then run.heroes else run.enemies
		local speed = if friendly
			then BattleConfig.heroMoveSpeed
			else BattleConfig.enemyMoveSpeed * (1 - unit.slowRatio)
		local goal = if target
			then target.pos
			else Vector3.new(unit.pos.X, ground, encounters[run.state.encounter].z)
		-- Stop just inside range, including on a short final step.
		march(unit, allies, goal, if target then unit.range - 0.1 else 0, speed, dt)
	end
	updateMotion(unit, dt, false)
end

local function removeDefeated(units: { Fighter })
	for i = #units, 1, -1 do
		if not units[i].alive then
			table.remove(units, i)
		end
	end
end

-- The avatar and all server-side hero roots stay at the entrance. Stream
-- scenery around the squad using one invisible marker for the entire run.
local function updateStreamFocus(run: Run, pos: Vector3)
	local focus = run.streamFocus
	if focus then
		if (pos - focus.Position).Magnitude >= 8 then
			focus.Position = pos
		end
		return
	end
	local marker = Instance.new("Part")
	marker.Name = "BattleFocus"
	marker.Anchored = true
	marker.CanCollide = false
	marker.CanQuery = false
	marker.CanTouch = false
	marker.Transparency = 1
	marker.Position = pos
	marker.Parent = run.folder
	run.player:AddReplicationFocus(marker)
	run.streamFocus = marker
end

local function destroyRun(run: Run)
	if run.streamFocus then
		run.player:RemoveReplicationFocus(run.streamFocus)
	end
	run.folder:Destroy()
end

local function step(run: Run, dt: number): boolean
	local state = run.state
	if not run.armyReady or not run.remaining[state.encounter] then
		return false
	end
	for _, hero in run.heroes do
		tickTimers(hero, dt)
	end
	for _, enemy in run.enemies do
		tickTimers(enemy, dt)
	end
	for _, hero in run.heroes do
		advance(run, hero, dt)
	end
	removeDefeated(run.enemies)
	for _, enemy in run.enemies do
		advance(run, enemy, dt)
	end
	removeDefeated(run.heroes)
	if state.aliveHeroes == 0 then
		return true
	end
	if workspace.StreamingEnabled then
		updateStreamFocus(run, run.heroes[1].pos)
	end
	while run.remaining[state.encounter] == 0 do
		if state.encounter == #encounters then
			return true
		end
		state.encounter += 1
		state.stage = encounters[state.encounter].stage
		task.spawn(spawnEncounter, run, state.encounter + 1)
		event:FireClient(run.player, "State", state)
	end
	return false
end

local function startRun(player: Player, session: Session)
	local state = session.state
	local deployed = summons.getDeployedHeroes(player)
	if #deployed == 0 then
		state.autoFight = false
		if session.restartAt > 0 then
			returnHome(player)
			session.restartAt = 0
		end
		event:FireClient(player, "Error", "Deploy at least 1 hero to fight!")
		event:FireClient(player, "State", state)
		return
	end
	session.restartAt = 0
	state.active = true
	state.encounter, state.stage = 1, encounters[1].stage
	state.earned, state.kills = 0, 0
	state.totalHeroes, state.aliveHeroes = #deployed, #deployed
	local folder = Instance.new("Folder")
	folder.Name = "Battle_" .. player.UserId
	folder.Parent = battles
	local run: Run = {
		player = player,
		state = state,
		folder = folder,
		heroes = {},
		enemies = {},
		armyReady = false,
		remaining = {},
		engaged = {},
	}
	session.run = run
	summons.setPlacedVisible(player, false)
	teleport(player, entrance)
	event:FireClient(player, "State", state)
	task.spawn(spawnArmy, run, deployed)
	task.spawn(spawnEncounter, run, 1)
	task.spawn(spawnEncounter, run, 2)
end

local function finish(player: Player, session: Session, retreat: boolean)
	local run = session.run
	if not run then
		return
	end
	local state = session.state
	session.run = nil
	state.active = false
	destroyRun(run)
	summons.setPlacedVisible(player, true)
	if retreat then
		state.autoFight = false
	else
		local message = if state.aliveHeroes > 0 then "Battle Complete!" else "Squad Defeated!"
		event:FireClient(player, "Notice", message .. " Earned " .. gold(state.earned))
	end
	if state.autoFight then
		session.restartAt = os.clock() + 1.5
	else
		returnHome(player)
	end
	event:FireClient(player, "State", state)
end

local function onRequest(player: Player, action: unknown)
	local session = sessions[player]
	if not session then
		return
	end
	-- Always honor retreat, even after a burst of requests.
	if action == "ToggleFight" and session.run then
		finish(player, session, true)
		return
	end
	local now = os.clock()
	if now >= session.resetAt then
		session.requests, session.resetAt = 0, now + 1
	end
	if session.requests >= 6 then
		return
	end
	session.requests += 1
	local state = session.state
	if action == "ToggleFight" then
		state.autoFight = false
		startRun(player, session)
	elseif action == "ToggleAuto" then
		state.autoFight = not state.autoFight
		if not session.run then
			if state.autoFight then
				startRun(player, session)
				return
			end
			session.restartAt = 0
			returnHome(player)
		end
		event:FireClient(player, "State", state)
	elseif action == "Sync" then
		event:FireClient(player, "State", state)
	end
end

function BattleService.start(world: Folder, summonService: SummonService)
	summons = summonService
	battles = Instance.new("Folder")
	battles.Name = "Battles"
	battles.Parent = world
	request.OnServerEvent:Connect(onRequest)
	RunService.Heartbeat:Connect(function(dt)
		local now = os.clock()
		for player, session in sessions do
			local run = session.run
			if run then
				-- Stop combat during the last pose. Retreat and leave still clean up immediately.
				if run.finishAt then
					if now >= run.finishAt then
						finish(player, session, false)
					end
				elseif step(run, math.min(dt, 0.1)) then
					run.finishAt = now + 1.2
				end
			elseif session.state.autoFight and now >= session.restartAt then
				startRun(player, session)
			end
		end
	end)
end

function BattleService.join(player: Player)
	sessions[player] = {
		state = {
			active = false,
			autoFight = false,
			stage = 1,
			encounter = 1,
			totalEncounters = #encounters,
			kills = 0,
			earned = 0,
			aliveHeroes = 0,
			totalHeroes = 0,
		},
		restartAt = 0,
		requests = 0,
		resetAt = 0,
	}
end

function BattleService.leave(player: Player)
	local session = sessions[player]
	if session and session.run then
		destroyRun(session.run)
	end
	sessions[player] = nil
end

return BattleService
