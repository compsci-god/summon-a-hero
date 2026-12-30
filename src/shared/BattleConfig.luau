--!strict
local Catalog = require(script.Parent.HeroCatalog)
local Config = require(script.Parent.MapConfig)

local BattleConfig = {}
local hex = Color3.fromHex

export type RageKind =
	"cleave"
	| "pierce"
	| "barrage"
	| "nova"
	| "heal"
	| "shield"
	| "buff"
	| "execute"

export type RageDef = {
	name: string,
	kind: RageKind,
	powerMult: number,
	radius: number,
	duration: number?,
	healRatio: number?,
	shieldRatio: number?,
	atkBuff: number?,
	speedBuff: number?,
	slowRatio: number?,
	lifesteal: number?,
	color: Color3,
}

export type WaveUnit = {
	heroId: string,
	hp: number,
	attack: number,
	attackCooldown: number,
	range: number,
	reward: number,
	scale: number,
	isBoss: boolean?,
}

export type Encounter = {
	index: number,
	stage: number,
	z: number,
	name: string,
	units: { WaveUnit },
}

export type BattleState = {
	active: boolean,
	autoFight: boolean,
	stage: number,
	encounter: number,
	totalEncounters: number,
	kills: number,
	earned: number,
	aliveHeroes: number,
	totalHeroes: number,
}

export type VfxKind = "melee" | "projectile" | "heal" | "rage" | "gold" | "ko"
export type VfxEvent = {
	kind: VfxKind,
	fromPos: Vector3,
	toPos: Vector3,
	color: Color3,
	radius: number?,
	label: string?,
	rageKind: RageKind?,
	rarity: Catalog.Rarity?,
	heroId: string?,
	isEnemy: boolean?,
}

-- Match the roster lane to its trim on the guild's formation pad.
BattleConfig.formationColors = {
	Front = hex("ff9d1c"),
	Middle = hex("149bff"),
	Back = hex("12da79"),
}

function BattleConfig.formationByRow(
	roster: { Catalog.Entry }
): { [Catalog.FormationRow]: { Catalog.Entry } }
	local rows: { [Catalog.FormationRow]: { Catalog.Entry } } =
		{ Front = {}, Middle = {}, Back = {} }
	for _, entry in roster do
		if entry.slotIndex and entry.row then
			table.insert(rows[entry.row], entry)
		end
	end
	for _, row in rows do
		table.sort(row, function(a, b)
			return (a.slotIndex :: number) < (b.slotIndex :: number)
		end)
	end
	return rows
end

BattleConfig.rageAttacks = 5
BattleConfig.heroMoveSpeed = 16
BattleConfig.enemyMoveSpeed = 11

function BattleConfig.deathDuration(rarity: Catalog.Rarity): number
	return if rarity == "Legendary" or rarity == "Mythic" then 1.35 else 0.85
end

-- Damage and flat healing scale with attack. Healing and shield ratios use the
-- recipient's max HP. Durations are seconds, radii are in studs.
local rages: { [string]: RageDef } = {
	-- Common
	village_squire = {
		name = "Briar Hill Sweep",
		kind = "cleave",
		powerMult = 2.4,
		radius = 8,
		color = hex("ffda50"),
	},
	crossbow_scout = {
		name = "East Gate Volley",
		kind = "barrage",
		powerMult = 1.9,
		radius = 10,
		color = hex("bcff45"),
	},
	field_herbalist = {
		name = "Wildflower Remedy",
		kind = "heal",
		powerMult = 0.65,
		radius = 16,
		healRatio = 0.25,
		color = hex("51ff91"),
	},
	novice_pyromancer = {
		name = "First Spark Eruption",
		kind = "nova",
		powerMult = 2.1,
		radius = 9,
		color = hex("ff591e"),
	},
	town_halberdier = {
		name = "Watchtower Slam",
		kind = "nova",
		powerMult = 2.5,
		radius = 8,
		duration = 2,
		slowRatio = 0.25,
		color = hex("ff7949"),
	},

	-- Uncommon
	iron_vanguard = {
		name = "Ironclad Formation",
		kind = "shield",
		powerMult = 1,
		radius = 12,
		duration = 4,
		shieldRatio = 0.3,
		color = hex("54c5ff"),
	},
	sylvan_ranger = {
		name = "Wildwood Arrow Rain",
		kind = "barrage",
		powerMult = 2.25,
		radius = 12,
		duration = 1.8,
		slowRatio = 0.2,
		color = hex("74ff43"),
	},
	wandering_ronin = {
		name = "Wayfarer's Crossing",
		kind = "pierce",
		powerMult = 3.2,
		radius = 13,
		color = hex("ff903e"),
	},
	tavern_bard = {
		name = "Ballad of Courage",
		kind = "buff",
		powerMult = 1,
		radius = 17,
		duration = 3.5,
		atkBuff = 0.25,
		speedBuff = 0.12,
		color = hex("ffcf31"),
	},
	sun_cleric = {
		name = "Daybreak Benediction",
		kind = "heal",
		powerMult = 0.8,
		radius = 17,
		healRatio = 0.32,
		color = hex("fffa63"),
	},

	-- Rare
	azure_dragoon = {
		name = "Skyfall Lance",
		kind = "pierce",
		powerMult = 3.6,
		radius = 16,
		color = hex("1bdeff"),
	},
	shadow_shinobi = {
		name = "Silent Lotus",
		kind = "execute",
		powerMult = 5.5,
		radius = 10,
		color = hex("c06aff"),
	},
	moonlight_priestess = {
		name = "Silver Tide Renewal",
		kind = "heal",
		powerMult = 0.95,
		radius = 20,
		healRatio = 0.4,
		color = hex("8be6ff"),
	},
	runeblade_knight = {
		name = "Seal of the Warden",
		kind = "shield",
		powerMult = 1,
		radius = 14,
		duration = 4.5,
		shieldRatio = 0.38,
		color = hex("28f5ff"),
	},
	frost_arcanist = {
		name = "Northwind Vortex",
		kind = "nova",
		powerMult = 2.6,
		radius = 12,
		duration = 2.5,
		slowRatio = 0.35,
		color = hex("56bdff"),
	},

	-- Epic
	crimson_shogun = {
		name = "Red Tide Crescent",
		kind = "cleave",
		powerMult = 3.6,
		radius = 11,
		lifesteal = 0.15,
		color = hex("ff3154"),
	},
	phantom_reaper = {
		name = "Soul Harvest",
		kind = "execute",
		powerMult = 5.8,
		radius = 12,
		lifesteal = 0.35,
		color = hex("3effc3"),
	},
	obsidian_bastion = {
		name = "Abyssal Rampart",
		kind = "shield",
		powerMult = 1,
		radius = 16,
		duration = 5,
		shieldRatio = 0.45,
		color = hex("fc4ea2"),
	},
	storm_valkyrie = {
		name = "Thunderwing Charge",
		kind = "buff",
		powerMult = 1,
		radius = 20,
		duration = 4,
		atkBuff = 0.3,
		speedBuff = 0.28,
		color = hex("77aaff"),
	},
	starlight_archmage = {
		name = "Constellation Collapse",
		kind = "nova",
		powerMult = 3.4,
		radius = 15,
		color = hex("f572ff"),
	},

	-- Legendary
	solar_paladin = {
		name = "Sunfire Aegis",
		kind = "shield",
		powerMult = 1,
		radius = 19,
		duration = 5.5,
		shieldRatio = 0.55,
		color = hex("ffb81f"),
	},
	eclipse_blade_saint = {
		name = "Last Light Severance",
		kind = "execute",
		powerMult = 7,
		radius = 15,
		lifesteal = 0.25,
		color = hex("9651ff"),
	},
	glacier_empress = {
		name = "Frozen Sea Dominion",
		kind = "nova",
		powerMult = 3.5,
		radius = 17,
		duration = 3.5,
		slowRatio = 0.55,
		color = hex("53fff6"),
	},
	bloodmoon_berserker = {
		name = "Scarlet Hunt",
		kind = "cleave",
		powerMult = 4.2,
		radius = 13,
		lifesteal = 0.3,
		color = hex("ff163c"),
	},

	-- Mythic
	seraphim_dawnbreaker = {
		name = "First Light Ascension",
		kind = "cleave",
		powerMult = 5,
		radius = 17,
		color = hex("fff287"),
	},
	chrono_sovereign = {
		name = "Borrowed Eternity",
		kind = "buff",
		powerMult = 1,
		radius = 24,
		duration = 4.5,
		atkBuff = 0.4,
		speedBuff = 0.45,
		color = hex("22eaff"),
	},
	astral_oracle = {
		name = "Beacon of Eternal Dawn",
		kind = "heal",
		powerMult = 1.2,
		radius = 25,
		healRatio = 0.55,
		color = hex("61ffde"),
	},
	celestial_dragonlord = {
		name = "Nine Heavens Cataclysm",
		kind = "pierce",
		powerMult = 6.5,
		radius = 24,
		color = hex("42ffff"),
	},
}

function BattleConfig.getRage(heroId: string): RageDef
	return assert(rages[heroId], "Unknown rage ability for " .. heroId)
end

local starterPower = assert(Catalog.getById("village_squire")).power
local wavesPerStage = 4

function BattleConfig.getEncounters(): { Encounter }
	local encounters: { Encounter } = {}
	local function wave(mult: number, reward: number, ...: string)
		local index = #encounters + 1
		local stage = math.ceil(index / wavesPerStage)
		local progress = ((index - 1) % wavesPerStage) / (wavesPerStage - 1)
		-- Heroes carry their health through all 20 encounters. Ease individual
		-- hits as waves grow to five enemies, then ramp up inside the Citadel.
		local enemies = { ... }
		local damageScale = if stage == 5
			then 0.55 + 0.15 * progress
			elseif #enemies < 5 then 0.6
			else 0.5
		local startZ = Config.entranceZ - (stage - 1) * Config.stageLength
		-- Leave room for the entrance arch and for the keep at the end of the lane.
		local z = startZ - 35 - math.round(progress * (Config.stageLength - 35 - 30))
		local units: { WaveUnit } = {}
		for _, id in enemies do
			local hero = assert(Catalog.getById(id))
			local boss = id == "celestial_dragonlord"
			-- Normalize to a Common's power so rarity changes never cause a spike
			-- or a dip. Each role keeps its own HP/DPS split, reach and cadence.
			local factor = starterPower * mult / hero.power
			table.insert(units, {
				heroId = id,
				hp = math.round(hero.hp * factor * (if boss then 1.8 else 1)),
				attack = math.round(
					hero.attack * factor * damageScale * (if boss then 1.35 else 1)
				),
				attackCooldown = hero.attackCooldown,
				range = hero.range,
				reward = reward,
				scale = if boss then 1.35 else 1,
				isBoss = boss,
			})
		end
		table.insert(
			encounters,
			{ index = index, stage = stage, z = z, name = Config.stages[stage], units = units }
		)
	end

	-- Emerald Meadow
	wave(0.42, 100, "village_squire", "field_herbalist", "village_squire")
	wave(0.54, 200, "crossbow_scout", "town_halberdier", "village_squire")
	wave(0.68, 300, "novice_pyromancer", "village_squire", "wandering_ronin", "crossbow_scout")
	wave(0.84, 450, "sylvan_ranger", "iron_vanguard", "town_halberdier", "field_herbalist")

	-- Sunbaked Dunes
	wave(0.98, 900, "tavern_bard", "wandering_ronin", "iron_vanguard", "sylvan_ranger")
	wave(1.15, 1_600, "sylvan_ranger", "azure_dragoon", "wandering_ronin", "sun_cleric")
	wave(1.38, 3_000, "shadow_shinobi", "iron_vanguard", "azure_dragoon", "moonlight_priestess")
	wave(1.65, 5_000, "frost_arcanist", "runeblade_knight", "shadow_shinobi", "sun_cleric")

	-- Frostpeak Pass
	wave(1.9, 12_000, "moonlight_priestess", "azure_dragoon", "runeblade_knight", "frost_arcanist")
	wave(2.08, 22_000, "frost_arcanist", "crimson_shogun", "shadow_shinobi", "storm_valkyrie")
	wave(
		2.5,
		42_000,
		"phantom_reaper",
		"azure_dragoon",
		"obsidian_bastion",
		"crimson_shogun",
		"moonlight_priestess"
	)
	wave(
		2.8,
		75_000,
		"frost_arcanist",
		"phantom_reaper",
		"runeblade_knight",
		"storm_valkyrie",
		"starlight_archmage"
	)

	-- Shadowfen Ruins
	wave(
		3,
		180_000,
		"storm_valkyrie",
		"crimson_shogun",
		"obsidian_bastion",
		"phantom_reaper",
		"starlight_archmage"
	)
	wave(
		3.2,
		340_000,
		"starlight_archmage",
		"phantom_reaper",
		"solar_paladin",
		"crimson_shogun",
		"storm_valkyrie"
	)
	wave(
		3.45,
		650_000,
		"glacier_empress",
		"eclipse_blade_saint",
		"obsidian_bastion",
		"phantom_reaper",
		"starlight_archmage"
	)
	wave(
		3.75,
		1_200_000,
		"storm_valkyrie",
		"bloodmoon_berserker",
		"solar_paladin",
		"eclipse_blade_saint",
		"glacier_empress"
	)

	-- Ember Citadel
	wave(
		4.5,
		3_000_000,
		"glacier_empress",
		"eclipse_blade_saint",
		"solar_paladin",
		"bloodmoon_berserker",
		"glacier_empress"
	)
	wave(
		5.6,
		5_500_000,
		"chrono_sovereign",
		"bloodmoon_berserker",
		"seraphim_dawnbreaker",
		"eclipse_blade_saint",
		"glacier_empress"
	)
	wave(
		7,
		10_000_000,
		"astral_oracle",
		"seraphim_dawnbreaker",
		"solar_paladin",
		"bloodmoon_berserker",
		"chrono_sovereign"
	)
	wave(
		8.8,
		20_000_000,
		"chrono_sovereign",
		"seraphim_dawnbreaker",
		"celestial_dragonlord",
		"seraphim_dawnbreaker",
		"astral_oracle"
	)
	return encounters
end

return BattleConfig
