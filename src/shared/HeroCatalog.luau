--!strict
local HeroCatalog = {}
local hex = Color3.fromHex

export type Rarity = "Common" | "Uncommon" | "Rare" | "Epic" | "Legendary" | "Mythic"
export type RarityDef = { weight: number, color: Color3, accent: Color3, powerMult: number }
export type Role = "Melee" | "Ranged" | "Tank" | "Mage" | "Assassin" | "Support" | "Healer"
export type Visual = {
	skin: Color3,
	armor: Color3,
	trim: Color3,
	accent: Color3,
	weapon: "sword" | "greatsword" | "katana" | "spear" | "bow" | "staff" | "daggers" | "scythe",
	headgear: "none" | "helm" | "hood" | "kabuto" | "wizardHat" | "crown" | "horns" | "halo",
	shield: boolean?,
	cape: boolean?,
	wings: boolean?,
	halo: boolean?,
	aura: boolean?,
}
export type Avatar = { faceId: number, shirtId: number, pantsId: number, hairId: number? }
export type Hero = {
	id: string,
	name: string,
	title: string,
	rarity: Rarity,
	odds: number,
	buyCost: number,
	role: Role,
	power: number,
	hp: number,
	attack: number,
	attackCooldown: number,
	range: number,
	visual: Visual,
	avatar: Avatar,
}

export type FormationRow = "Front" | "Middle" | "Back"
export type Entry = {
	uid: string,
	heroId: string,
	slotIndex: number?, -- Team slot 1..5 when deployed, nil when stored.
	row: FormationRow?, -- Placement within the formation, nil when stored.
}
export type PendingOffer = { index: number, padIndex: number, heroId: string, bought: boolean }
export type PendingRoll = { token: number, offers: { PendingOffer } }
export type Offer = {
	index: number,
	padIndex: number,
	heroId: string,
	rarity: Rarity,
	odds: number,
	buyCost: number,
	stage: CFrame,
}
export type Snapshot = {
	gold: number,
	plotIndex: number,
	totalRolls: number,
	summonCircles: number,
	unlockedSlots: number,
	roster: { Entry },
	pendingRoll: PendingRoll?,
	discovered: { [string]: boolean },
}
export type Result =
	{
		ok: true,
		bought: false,
		purchased: false,
		offers: { Offer },
		gold: number,
		totalRolls: number,
	}
	| {
		ok: true,
		bought: true,
		offerIndex: number?,
		heroId: string,
		uid: string,
		slotIndex: number?,
		gold: number,
		totalRolls: number,
	}
	| { ok: false, reason: string, gold: number }

HeroCatalog.summonCost = 0
HeroCatalog.revealDuration = 2.18
HeroCatalog.startingGold = 1500
HeroCatalog.passiveGoldAmount = 25
HeroCatalog.passiveGoldInterval = 5
local formationRows: { FormationRow } = {
	"Front" :: FormationRow,
	"Middle" :: FormationRow,
	"Back" :: FormationRow,
}
HeroCatalog.formationRows = formationRows
HeroCatalog.rowCapacity = 5
HeroCatalog.startingSlots = 5
HeroCatalog.gridSlots = 5

function HeroCatalog.defaultRow(role: Role): FormationRow
	if role == "Support" or role == "Ranged" then
		return "Middle"
	elseif role == "Mage" or role == "Healer" then
		return "Back"
	end
	return "Front"
end

function HeroCatalog.slotUnlockCost(_unlockedSlots: number): number?
	return nil
end

local orderedRarities: { Rarity } = { "Common", "Uncommon", "Rare", "Epic", "Legendary", "Mythic" }
local rarities: { [Rarity]: RarityDef } = {
	Common = { weight = 52, color = hex("b4c2d4"), accent = hex("e4ecf5"), powerMult = 1 },
	Uncommon = { weight = 26, color = hex("32cf6c"), accent = hex("a4ffbe"), powerMult = 1.4 },
	Rare = { weight = 13, color = hex("3794ff"), accent = hex("99d1ff"), powerMult = 2 },
	Epic = { weight = 6.5, color = hex("a84dff"), accent = hex("dfb5ff"), powerMult = 3 },
	Legendary = { weight = 2, color = hex("ffb627"), accent = hex("fff099"), powerMult = 4.8 },
	Mythic = { weight = 0.5, color = hex("ff3366"), accent = hex("3bf4ff"), powerMult = 8 },
}
HeroCatalog.orderedRarities = orderedRarities
HeroCatalog.rarities = rarities

local byId: { [string]: Hero } = {}
local byRarity: { [Rarity]: { Hero } } = {}
local heroes: { Hero } = {}
for _, rarity: Rarity in orderedRarities do
	byRarity[rarity] = {}
end

local roles = {
	Melee = { hp = 1.2, dps = 0.24, range = 5 },
	Ranged = { hp = 0.85, dps = 0.34, range = 22 },
	Tank = { hp = 1.8, dps = 0.16, range = 4 },
	Mage = { hp = 0.78, dps = 0.37, range = 18 },
	Assassin = { hp = 0.84, dps = 0.345, range = 4 },
	Support = { hp = 1.05, dps = 0.275, range = 15 },
	Healer = { hp = 0.95, dps = 0.305, range = 16 },
}

-- Geometric combat power (2 * sqrt(DPS * HP)) balances durability and damage symmetrically
-- across Tanks, Mages, Assassins, and Bruisers without inflating raw HP.
function HeroCatalog.computePower(attack: number, attackCooldown: number, hp: number): number
	local dps = attack / attackCooldown
	return math.round(2 * math.sqrt(dps * hp))
end

-- Catalog item IDs for HumanoidDescription, with matching classic shirt/pants sets.
local faces = {
	smile = 0,
	man = 86487700,
	chill = 7074764,
	joyful = 209995366,
	silly = 7699174,
	cat = 15432080,
	grin = 26424808,
	skeptic = 31117267,
	scar = 255827175,
	winky = 7074864,
	smilingGirl = 209994875,
	determined = 5964967476,
	stern = 86487660,
	blueEyes = 5830113805,
	lightning = 22587958,
	kate = 86487722,
	sorcerer = 5579656306,
	missy = 86485779,
	pirateQueen = 2493717709,
	sarge = 86485842,
	bubbly = 5702468594,
	max = 86485370,
}
local outfits = {
	squireTunic = { shirtId = 73491378903538, pantsId = 109669885006625 },
	scoutLeather = { shirtId = 15407492080, pantsId = 15407496769 },
	groveRobe = { shirtId = 6993731912, pantsId = 6993735166 },
	fireRobe = { shirtId = 88243325249569, pantsId = 79244130775845 },
	watchSteel = { shirtId = 1022323497, pantsId = 1022323352 },
	ironPlate = { shirtId = 8785403646, pantsId = 8785531308 },
	forestTunic = { shirtId = 9307992953, pantsId = 9307991439 },
	roninKimono = { shirtId = 7188684597, pantsId = 7188686691 },
	bardDoublet = { shirtId = 6061819699, pantsId = 6061840130 },
	sunVestment = { shirtId = 128349333001109, pantsId = 126126089416265 },
	azureDragon = { shirtId = 132093641732703, pantsId = 84681400663677 },
	shadowNinja = { shirtId = 16432197707, pantsId = 16432204257 },
	moonRobe = { shirtId = 97705883962559, pantsId = 75499620713436 },
	runePlate = { shirtId = 97923109977624, pantsId = 116062684637762 },
	iceWizard = { shirtId = 16397140451, pantsId = 16397152023 },
	shogunArmor = { shirtId = 12124747023, pantsId = 12124768105 },
	reaperRobes = { shirtId = 121315616554202, pantsId = 70910847293103 },
	obsidianPlate = { shirtId = 101409479674102, pantsId = 134980071604299 },
	valkyriePlate = { shirtId = 119969676787153, pantsId = 78532148206939 },
	starRobe = { shirtId = 16259561208, pantsId = 16259551738 },
	sunPlate = { shirtId = 9089486, pantsId = 9092869 },
	eclipseSamurai = { shirtId = 6342529298, pantsId = 6342529576 },
	frostQueen = { shirtId = 102015417790245, pantsId = 124963424714521 },
	bloodArmor = { shirtId = 11085506352, pantsId = 11085513214 },
	seraphArmor = { shirtId = 13300024501, pantsId = 13300029196 },
	royalPurple = { shirtId = 16924820569, pantsId = 16924863783 },
	astralRobe = { shirtId = 75982924436144, pantsId = 110568384702494 },
	dragonArmor = { shirtId = 120337721367897, pantsId = 87497849523345 },
}

-- Omit the hair argument under enclosed headgear to avoid clipping.
local hair = {
	beautifulBrown = 17877340,
	samuraiKnot = 131085870598000,
	gingerCurls = 90017311938686,
	goldBraid = 114937568735460,
	azureSpikes = 15006045735,
	lavenderUpdo = 451220849,
	blondePonytail = 398673196,
	violetFringe = 13645609725,
	snowWaves = 122685162524681,
	redMane = 93968952866886,
	blondeSpikes = 376524487,
	violetSlick = 101731764922624,
	tealWaves = 131063943445451,
	navyLocks = 109453151015422,
}

local function avatar(
	faceId: number,
	outfit: { shirtId: number, pantsId: number },
	hairId: number?
): Avatar
	return { faceId = faceId, shirtId = outfit.shirtId, pantsId = outfit.pantsId, hairId = hairId }
end

local function add(
	id: string,
	name: string,
	title: string,
	rarity: Rarity,
	odds: number,
	buyCost: number,
	role: Role,
	baseBudget: number,
	attackCooldown: number,
	visual: Visual,
	avatarDef: Avatar
)
	local stats = roles[role]
	local budget = baseBudget * rarities[rarity].powerMult
	local hp = math.round(budget * stats.hp)
	local attack = math.round(budget * stats.dps * attackCooldown)
	local hero: Hero = {
		id = id,
		name = name,
		title = title,
		rarity = rarity,
		odds = odds,
		buyCost = buyCost,
		role = role,
		power = HeroCatalog.computePower(attack, attackCooldown, hp),
		hp = hp,
		attack = attack,
		attackCooldown = attackCooldown,
		range = stats.range,
		visual = visual,
		avatar = avatarDef,
	}
	byId[id] = hero
	table.insert(heroes, hero)
	table.insert(byRarity[rarity], hero)
end

add(
	"village_squire",
	"Village Squire",
	"Defender of Briar Hill",
	"Common",
	4,
	100,
	"Melee",
	98,
	1,
	{
		weapon = "sword",
		headgear = "none",
		skin = hex("ffc781"),
		armor = hex("497ec1"),
		trim = hex("d7e4f2"),
		accent = hex("ffdb5e"),
	},
	avatar(faces.smile, outfits.squireTunic, hair.beautifulBrown)
)
add(
	"crossbow_scout",
	"Crossbow Scout",
	"Lookout of the East Gate",
	"Common",
	6,
	200,
	"Ranged",
	101,
	1.1,
	{
		weapon = "bow",
		headgear = "hood",
		skin = hex("b97850"),
		armor = hex("82502f"),
		trim = hex("d9ab62"),
		accent = hex("abed58"),
	},
	avatar(faces.winky, outfits.scoutLeather)
)
add(
	"field_herbalist",
	"Field Herbalist",
	"Mender of the Frontier",
	"Common",
	8,
	350,
	"Healer",
	102,
	1.25,
	{
		weapon = "staff",
		headgear = "hood",
		skin = hex("d39367"),
		armor = hex("2f7d52"),
		trim = hex("e8dcb5"),
		accent = hex("7cff9b"),
		cape = true,
	},
	avatar(faces.bubbly, outfits.groveRobe)
)
add(
	"novice_pyromancer",
	"Novice Pyromancer",
	"Keeper of the First Spark",
	"Common",
	10,
	500,
	"Mage",
	104,
	1.35,
	{
		weapon = "staff",
		headgear = "wizardHat",
		skin = hex("f2b782"),
		armor = hex("b8372e"),
		trim = hex("ffba43"),
		accent = hex("ff642e"),
	},
	avatar(faces.silly, outfits.fireRobe)
)
add(
	"town_halberdier",
	"Town Halberdier",
	"Sentinel of the Watch",
	"Common",
	12,
	750,
	"Tank",
	107,
	1.25,
	{
		weapon = "spear",
		headgear = "helm",
		skin = hex("925337"),
		armor = hex("5a677e"),
		trim = hex("c6d4de"),
		accent = hex("dc4945"),
	},
	avatar(faces.skeptic, outfits.watchSteel)
)

add(
	"iron_vanguard",
	"Iron Vanguard",
	"Shield of the Old Road",
	"Uncommon",
	14,
	1500,
	"Tank",
	100,
	1.3,
	{
		weapon = "sword",
		headgear = "helm",
		skin = hex("a1623e"),
		armor = hex("3e5471"),
		trim = hex("bad7de"),
		accent = hex("ffae38"),
		shield = true,
	},
	avatar(faces.sarge, outfits.ironPlate)
)
add(
	"sylvan_ranger",
	"Sylvan Ranger",
	"Whisper of the Wildwood",
	"Uncommon",
	16,
	2500,
	"Ranged",
	103,
	0.9,
	{
		weapon = "bow",
		headgear = "hood",
		skin = hex("f0ad75"),
		armor = hex("166143"),
		trim = hex("a0cb64"),
		accent = hex("acff74"),
		cape = true,
	},
	avatar(faces.cat, outfits.forestTunic)
)
add(
	"wandering_ronin",
	"Wandering Ronin",
	"Sword Without a Master",
	"Uncommon",
	18,
	3500,
	"Melee",
	106,
	0.85,
	{
		weapon = "katana",
		headgear = "none",
		skin = hex("e7ac73"),
		armor = hex("303451"),
		trim = hex("ef5a4a"),
		accent = hex("ffbd68"),
		cape = true,
	},
	avatar(faces.scar, outfits.roninKimono, hair.samuraiKnot)
)
add("tavern_bard", "Tavern Bard", "Ballad of Courage", "Uncommon", 19, 4500, "Support", 107, 1.05, {
	weapon = "staff",
	headgear = "none",
	skin = hex("f2b782"),
	armor = hex("b5344b"),
	trim = hex("ffd15c"),
	accent = hex("69f0ff"),
	cape = true,
}, avatar(faces.joyful, outfits.bardDoublet, hair.gingerCurls))
add("sun_cleric", "Sun Cleric", "Acolyte of Daybreak", "Uncommon", 20, 6000, "Healer", 109, 1.25, {
	weapon = "staff",
	headgear = "halo",
	skin = hex("865435"),
	armor = hex("fff2ca"),
	trim = hex("d79024"),
	accent = hex("fff783"),
	cape = true,
	halo = true,
}, avatar(faces.smilingGirl, outfits.sunVestment, hair.goldBraid))

add(
	"azure_dragoon",
	"Azure Dragoon",
	"Lancer of the High Skies",
	"Rare",
	25,
	15000,
	"Melee",
	101,
	1.15,
	{
		weapon = "spear",
		headgear = "horns",
		skin = hex("d39367"),
		armor = hex("13509d"),
		trim = hex("c4deff"),
		accent = hex("3aeaff"),
		cape = true,
	},
	avatar(faces.determined, outfits.azureDragon, hair.azureSpikes)
)
add(
	"shadow_shinobi",
	"Shadow Shinobi",
	"Ghost of the Lotus Clan",
	"Rare",
	32,
	25000,
	"Assassin",
	104,
	0.6,
	{
		weapon = "daggers",
		headgear = "hood",
		skin = hex("edba8d"),
		armor = hex("292544"),
		trim = hex("8164be"),
		accent = hex("cc7cff"),
	},
	avatar(faces.skeptic, outfits.shadowNinja)
)
add(
	"moonlight_priestess",
	"Moonlight Priestess",
	"Voice of the Silver Tide",
	"Rare",
	36,
	35000,
	"Healer",
	105,
	1.2,
	{
		weapon = "staff",
		headgear = "halo",
		skin = hex("ab6645"),
		armor = hex("4a5899"),
		trim = hex("e6efff"),
		accent = hex("9ce8ff"),
		cape = true,
		halo = true,
	},
	avatar(faces.missy, outfits.moonRobe, hair.lavenderUpdo)
)
add(
	"runeblade_knight",
	"Runeblade Knight",
	"Warden of the Sealed Gate",
	"Rare",
	40,
	50000,
	"Tank",
	107,
	1.4,
	{
		weapon = "greatsword",
		headgear = "helm",
		skin = hex("ab6645"),
		armor = hex("2d4373"),
		trim = hex("a9c4ea"),
		accent = hex("46eeff"),
		cape = true,
	},
	avatar(faces.max, outfits.runePlate)
)
add(
	"frost_arcanist",
	"Frost Arcanist",
	"Scholar of the North",
	"Rare",
	50,
	75000,
	"Mage",
	110,
	1.3,
	{
		weapon = "staff",
		headgear = "wizardHat",
		skin = hex("ffd7ad"),
		armor = hex("3989c0"),
		trim = hex("d4eeff"),
		accent = hex("83fbff"),
		cape = true,
	},
	avatar(faces.chill, outfits.iceWizard)
)

add(
	"crimson_shogun",
	"Crimson Shogun",
	"Warlord of the Red Tide",
	"Epic",
	75,
	200000,
	"Melee",
	103,
	0.8,
	{
		weapon = "katana",
		headgear = "kabuto",
		skin = hex("cd895e"),
		armor = hex("971d37"),
		trim = hex("ffc047"),
		accent = hex("ff5275"),
		cape = true,
		aura = true,
	},
	avatar(faces.stern, outfits.shogunArmor)
)
add(
	"phantom_reaper",
	"Phantom Reaper",
	"Harvester of Lost Souls",
	"Epic",
	100,
	350000,
	"Assassin",
	106,
	1.25,
	{
		weapon = "scythe",
		headgear = "hood",
		skin = hex("b9bbd4"),
		armor = hex("272138"),
		trim = hex("8c4cb5"),
		accent = hex("60ffcf"),
		cape = true,
		aura = true,
	},
	avatar(faces.lightning, outfits.reaperRobes)
)
add(
	"obsidian_bastion",
	"Obsidian Bastion",
	"Bulwark of the Abyss",
	"Epic",
	125,
	500000,
	"Tank",
	107,
	1.4,
	{
		weapon = "sword",
		headgear = "horns",
		skin = hex("925337"),
		armor = hex("1f2233"),
		trim = hex("d9a441"),
		accent = hex("ff5e84"),
		shield = true,
		cape = true,
		aura = true,
	},
	avatar(faces.man, outfits.obsidianPlate)
)
add(
	"storm_valkyrie",
	"Storm Valkyrie",
	"Herald of Thunder",
	"Epic",
	150,
	700000,
	"Support",
	109,
	1.1,
	{
		weapon = "spear",
		headgear = "crown",
		skin = hex("935638"),
		armor = hex("4a4aaf"),
		trim = hex("ffd468"),
		accent = hex("88ebff"),
		wings = true,
		aura = true,
	},
	avatar(faces.kate, outfits.valkyriePlate, hair.blondePonytail)
)
add(
	"starlight_archmage",
	"Starlight Archmage",
	"Weaver of Constellations",
	"Epic",
	200,
	1000000,
	"Mage",
	112,
	1.25,
	{
		weapon = "staff",
		headgear = "wizardHat",
		skin = hex("ffc297"),
		armor = hex("5f30a5"),
		trim = hex("fbc559"),
		accent = hex("ff9eff"),
		cape = true,
		aura = true,
	},
	avatar(faces.grin, outfits.starRobe)
)

add(
	"solar_paladin",
	"Solar Paladin",
	"Champion of the Sun",
	"Legendary",
	350,
	2500000,
	"Tank",
	105,
	1.45,
	{
		weapon = "greatsword",
		headgear = "helm",
		skin = hex("8b4b2d"),
		armor = hex("fff5c6"),
		trim = hex("ed9e23"),
		accent = hex("ffdd4c"),
		shield = true,
		cape = true,
		aura = true,
	},
	avatar(faces.blueEyes, outfits.sunPlate)
)
add(
	"eclipse_blade_saint",
	"Eclipse Blade Saint",
	"Edge of Endless Night",
	"Legendary",
	500,
	4000000,
	"Assassin",
	108,
	0.75,
	{
		weapon = "katana",
		headgear = "crown",
		skin = hex("edb780"),
		armor = hex("231e38"),
		trim = hex("e6a843"),
		accent = hex("b784ff"),
		cape = true,
		aura = true,
	},
	avatar(faces.sorcerer, outfits.eclipseSamurai, hair.violetFringe)
)
add(
	"glacier_empress",
	"Glacier Empress",
	"Queen of the Frozen Sea",
	"Legendary",
	750,
	6000000,
	"Mage",
	111,
	1.2,
	{
		weapon = "staff",
		headgear = "crown",
		skin = hex("ffe3c4"),
		armor = hex("4596d5"),
		trim = hex("dffbff"),
		accent = hex("65fbff"),
		cape = true,
		aura = true,
	},
	avatar(faces.pirateQueen, outfits.frostQueen, hair.snowWaves)
)
add(
	"bloodmoon_berserker",
	"Bloodmoon Berserker",
	"Fury of the Scarlet Hunt",
	"Legendary",
	1000,
	8500000,
	"Melee",
	114,
	1.25,
	{
		weapon = "greatsword",
		headgear = "horns",
		skin = hex("b8704f"),
		armor = hex("461d31"),
		trim = hex("eb4636"),
		accent = hex("ff375d"),
		cape = true,
		aura = true,
	},
	avatar(faces.scar, outfits.bloodArmor, hair.redMane)
)

add(
	"seraphim_dawnbreaker",
	"Seraphim Dawnbreaker",
	"First Light of Creation",
	"Mythic",
	2500,
	20000000,
	"Melee",
	116,
	1.3,
	{
		weapon = "greatsword",
		headgear = "halo",
		skin = hex("c28860"),
		armor = hex("fff4de"),
		trim = hex("ffad26"),
		accent = hex("fff887"),
		wings = true,
		cape = true,
		halo = true,
		aura = true,
	},
	avatar(faces.joyful, outfits.seraphArmor, hair.blondeSpikes)
)
add(
	"chrono_sovereign",
	"Chrono Sovereign",
	"Keeper of the Final Hour",
	"Mythic",
	5000,
	35000000,
	"Support",
	120,
	1.15,
	{
		weapon = "staff",
		headgear = "crown",
		skin = hex("e9b780"),
		armor = hex("302159"),
		trim = hex("ffce5e"),
		accent = hex("3bf4ff"),
		cape = true,
		aura = true,
	},
	avatar(faces.max, outfits.royalPurple, hair.violetSlick)
)
add(
	"astral_oracle",
	"Astral Oracle",
	"Beacon of Eternal Dawn",
	"Mythic",
	7500,
	50000000,
	"Healer",
	122,
	1.15,
	{
		weapon = "staff",
		headgear = "halo",
		skin = hex("edb780"),
		armor = hex("244a6e"),
		trim = hex("ffe480"),
		accent = hex("6effd6"),
		wings = true,
		cape = true,
		halo = true,
		aura = true,
	},
	avatar(faces.kate, outfits.astralRobe, hair.tealWaves)
)
add(
	"celestial_dragonlord",
	"Celestial Dragonlord",
	"Ruler of the Nine Heavens",
	"Mythic",
	10000,
	75000000,
	"Melee",
	125,
	1.1,
	{
		weapon = "spear",
		headgear = "horns",
		skin = hex("d48658"),
		armor = hex("223861"),
		trim = hex("ff4661"),
		accent = hex("50ffff"),
		wings = true,
		cape = true,
		aura = true,
	},
	avatar(faces.determined, outfits.dragonArmor, hair.navyLocks)
)

function HeroCatalog.getById(id: string): Hero?
	return byId[id]
end

function HeroCatalog.getByRarity(rarity: Rarity): { Hero }
	return byRarity[rarity]
end

table.sort(heroes, function(a, b)
	return a.odds < b.odds
end)
table.freeze(heroes)

function HeroCatalog.allHeroes(): { Hero }
	return heroes
end

function HeroCatalog.formatOdds(odds: number): string
	local groups = string.reverse(tostring(odds)):gsub("(%d%d%d)", "%1,")
	return "1 in " .. string.reverse(groups):gsub("^,", "")
end

local function totalWeight(pool: { Hero }): number
	local total = 0
	for _, hero in pool do
		total += 1 / hero.odds
	end
	return total
end

-- The denominators give relative weights. Normalize identically for Rates and the draw.
local total = totalWeight(heroes)
function HeroCatalog.probability(hero: Hero): number
	return (1 / hero.odds) / total
end

local function weightedRoll(pool: { Hero }, weight: number, rng: Random?): Hero
	local remaining = (if rng then rng:NextNumber() else math.random()) * weight
	for _, hero in pool do
		remaining -= 1 / hero.odds
		if remaining < 0 then
			return hero
		end
	end
	return pool[#pool]
end

function HeroCatalog.roll(rng: Random?): Hero
	return weightedRoll(heroes, total, rng)
end

function HeroCatalog.rollByRarity(rarity: Rarity, rng: Random?): Hero
	local pool = byRarity[rarity]
	return weightedRoll(pool, totalWeight(pool), rng)
end

return HeroCatalog
