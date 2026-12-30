--!strict
-- What the 3D world shows at one moment, as plain data for tools/see/world.js.
local roblox = require("@lune/roblox")
local Scene = {}

local function number(value: number): number
	return math.round(value * 1e4) / 1e4
end
local function vector(value: any): { number }
	return { number(value.X), number(value.Y), number(value.Z) }
end
local function frame(value: any): { number }
	local found = {}
	for i, part in { value:GetComponents() } do
		found[i] = number(part)
	end
	return found
end
local function color(value: any): { number }
	return { number(value.R), number(value.G), number(value.B) }
end
local function id(value: any): string?
	local text = tostring(value)
	return string.match(text, "^local://[%w_%-/]+$") or string.match(text, "(%d%d%d%d%d+)")
end
local function word(value: any): string?
	return if value == nil then nil else string.match(tostring(value), "[^.]+$")
end
local function colors(value: any): any
	if typeof(value) == "Color3" then
		return { { 0, value.R, value.G, value.B } }
	end
	local points = {}
	for _, point in value.Keypoints do
		table.insert(points, { point.Time, point.Value.R, point.Value.G, point.Value.B })
	end
	return points
end
local function numbers(value: any): any
	if type(value) == "number" then
		return { { 0, value } }
	end
	local points = {}
	for _, point in value.Keypoints do
		table.insert(points, { point.Time, point.Value })
	end
	return points
end

local function isStudSurface(surface: any): boolean
	local name = word(surface)
	return name == "Studs" or name == "Inlet"
end

local function part(parts: { any }, item: any)
	local clear = 1 - (1 - (item.Transparency or 0)) * (1 - (item.LocalTransparencyModifier or 0))
	if clear >= 0.98 or string.find(tostring(item.Material), "ForceField") then
		return
	end
	local skin = item:FindFirstChildOfClass("SurfaceAppearance")
	-- Blender previews keep the linear glTF maps alongside the local color map.
	local localSkin = skin and string.match(tostring(skin.ColorMap), "^local://")
	local shape = item:FindFirstChildOfClass("SpecialMesh")
	local meshType = shape and word(shape.MeshType)
	local class = item.ClassName
	local materialName = word(item.Material)
	local studs: string? = nil
	if materialName == nil or materialName == "Plastic" then
		if
			isStudSurface(item.FrontSurface)
			or isStudSurface(item.BackSurface)
			or isStudSurface(item.LeftSurface)
			or isStudSurface(item.RightSurface)
		then
			studs = "all"
		elseif isStudSurface(item.TopSurface) then
			studs = "top"
		end
	end
	local size = item.Size
	if shape then
		if meshType == "Head" then
			local base = math.min(item.Size.X, item.Size.Y, item.Size.Z)
			size = roblox.Vector3.new(base, item.Size.Y, item.Size.Z)
				* (shape.Scale or roblox.Vector3.new(1, 1, 1))
		elseif shape.Scale then
			size = item.Size * shape.Scale
		end
	end
	table.insert(parts, {
		name = item.Name,
		shape = if class == "WedgePart" or class == "CornerWedgePart"
			then class
			elseif meshType == "Sphere" then "Ball"
			elseif meshType == "Head" then "Head"
			elseif meshType == "Cylinder" then "Cylinder"
			else word(item.Shape),
		mesh = if class == "MeshPart" then id(item.MeshId) else nil,
		frame = frame(item.CFrame),
		size = vector(size),
		color = color(item.Color),
		material = materialName,
		studs = studs,
		clear = if clear > 0 then number(clear) else nil,
		shine = if (item.Reflectance or 0) > 0 then number(item.Reflectance) else nil,
		picture = id(skin and skin.ColorMap) or id(item.TextureID),
		normal = if localSkin then id(skin.NormalMap) else nil,
		orm = if localSkin and skin.RoughnessMap == skin.MetalnessMap
			then id(skin.RoughnessMap)
			else nil,
		alpha = word(skin and skin.AlphaMode),
		tint = skin and skin.Color and color(skin.Color) or nil,
		glow = if skin and id(skin.EmissiveMaskContent)
			then {
				id(skin.EmissiveMaskContent) :: any,
				number(skin.EmissiveStrength or 1),
				color(skin.EmissiveTint or roblox.Color3.new(1, 1, 1)),
			}
			else nil,
		both = item.DoubleSided or nil,
		flat = item.CastShadow == false or nil,
	})
end

-- What a ViewportFrame shows: only its own parts, in its own light.
function Scene.window(frameObject: any): any
	local camera = frameObject.CurrentCamera
	if not camera then
		return nil
	end
	local parts: { any } = {}
	for _, item in frameObject:GetDescendants() do
		if item:IsA("BasePart") then
			part(parts, item)
		end
	end
	return if #parts == 0
		then nil
		else {
			parts = parts,
			camera = { frame = frame(camera.CFrame), fov = camera.FieldOfView },
			ambient = color(frameObject.Ambient),
			light = color(frameObject.LightColor),
			way = vector(frameObject.LightDirection),
			tint = color(frameObject.ImageColor3 or roblox.Color3.new(1, 1, 1)),
			clear = number(frameObject.ImageTransparency or 0),
			size = vector(
				roblox.Vector3.new(frameObject.AbsoluteSize.X, frameObject.AbsoluteSize.Y, 0)
			),
		}
end

-- Where something hangs that floats in the world.
local function place(holder: any): any
	return if not holder
		then nil
		elseif holder:IsA("BasePart") then holder.Position
		elseif holder.ClassName == "Attachment" then holder.WorldPosition
		elseif holder.ClassName == "Model" then holder:GetPivot().Position
		else nil
end
Scene.place = place

-- describe turns a GUI object into data. prompts are the ones the player sees now. view replaces the
-- player's camera.
function Scene.describe(
	engine: any,
	describe: (any) -> any,
	player: any,
	prompts: { any },
	view: any
): any
	local services = engine.services
	local scene: any =
		{ parts = {}, beams = {}, sparks = {}, lamps = {}, signs = {}, labels = {}, missing = {} }
	local function lookFor(item: any)
		local class = item.ClassName
		if class == "Terrain" then
			return
		elseif item:IsA("BasePart") then
			part(scene.parts, item)
		elseif class == "Beam" and item.Enabled and item.Attachment0 and item.Attachment1 then
			table.insert(scene.beams, {
				from = frame(item.Attachment0.WorldCFrame),
				to = frame(item.Attachment1.WorldCFrame),
				curve = { item.CurveSize0, item.CurveSize1 },
				width = { item.Width0, item.Width1 },
				color = colors(item.Color),
				clear = numbers(item.Transparency),
				picture = id(item.Texture),
				faces = item.FaceCamera,
				light = item.LightEmission,
				bright = item.Brightness,
				segments = item.Segments,
				mode = word(item.TextureMode),
				length = item.TextureLength,
			})
		elseif class == "ParticleEmitter" and item.Enabled and item.Rate > 0 then
			local holder = item.Parent
			if not holder then
				return
			end
			local isPart = holder:IsA("BasePart")
			table.insert(scene.sparks, {
				frame = frame(if isPart then holder.CFrame else holder.WorldCFrame),
				size = if isPart then vector(holder.Size) else { 0, 0, 0 },
				ball = word(item.Shape) == "Sphere" or nil,
				shell = word(item.ShapeStyle) == "Surface" or nil,
				side = word(item.EmissionDirection),
				rate = item.Rate,
				life = { item.Lifetime.Min, item.Lifetime.Max },
				speed = { item.Speed.Min, item.Speed.Max },
				spread = { item.SpreadAngle.X, item.SpreadAngle.Y },
				pull = vector(item.Acceleration),
				drag = item.Drag,
				turn = { item.Rotation.Min, item.Rotation.Max },
				width = numbers(item.Size),
				color = colors(item.Color),
				clear = numbers(item.Transparency),
				picture = id(item.Texture),
				light = item.LightEmission,
				bright = item.Brightness,
			})
		elseif
			(class == "PointLight" or class == "SpotLight" or class == "SurfaceLight")
			and item.Enabled
			and item.Brightness > 0
		then
			local holder = item.Parent
			local at = holder
				and (if holder:IsA("BasePart") then holder.Position else holder.WorldPosition)
			if at then
				table.insert(scene.lamps, {
					at = vector(at),
					color = color(item.Color),
					reach = item.Range,
					bright = item.Brightness,
				})
			end
		elseif class == "SurfaceGui" and item.Enabled ~= false then
			local holder = item.Adornee or item.Parent
			if holder and holder:IsA("BasePart") then
				table.insert(scene.signs, {
					frame = frame(holder.CFrame),
					size = vector(holder.Size),
					face = word(item.Face) or "Front",
					canvas = item.CanvasSize and { item.CanvasSize.X, item.CanvasSize.Y },
					density = if word(item.SizingMode) == "PixelsPerStud"
						then item.PixelsPerStud
						else nil,
					lit = item.LightInfluence,
					bright = item.Brightness,
					tree = describe(item),
				})
			end
		elseif class == "BillboardGui" and item.Enabled ~= false then
			local at = place(item.Adornee or item.Parent)
			if at then
				table.insert(scene.labels, {
					at = vector(at + item.StudsOffsetWorldSpace),
					offset = vector(item.StudsOffset),
					size = {
						item.Size.X.Scale,
						item.Size.X.Offset,
						item.Size.Y.Scale,
						item.Size.Y.Offset,
					},
					shift = { item.SizeOffset.X, item.SizeOffset.Y },
					far = math.min(item.MaxDistance, 1e6),
					top = item.AlwaysOnTop,
					tree = describe(item),
				})
				if item.ExtentsOffset.Magnitude + item.ExtentsOffsetWorldSpace.Magnitude > 0 then
					scene.missing["the ExtentsOffset of floating labels"] = true
				end
			end
		elseif
			class == "Decal"
			or class == "Texture"
			or class == "Highlight"
			or class == "Trail"
		then
			scene.missing["objects of the class " .. class] = true
		end
	end
	for _, item in services.Workspace:GetDescendants() do
		lookFor(item)
	end
	-- A floating label can also sit among the player's screens.
	for _, item in player.PlayerGui:GetChildren() do
		if item.ClassName == "BillboardGui" then
			lookFor(item)
		end
	end
	for _, prompt in prompts do
		table.insert(scene.labels, {
			at = vector(place(prompt.Parent)),
			shift = { prompt.UIOffset.X, prompt.UIOffset.Y },
			prompt = {
				action = prompt.ActionText,
				object = prompt.ObjectText,
				key = word(prompt.KeyboardKeyCode),
				button = word(prompt.GamepadKeyCode),
			},
		})
	end

	local light = services.Lighting
	local air = light:FindFirstChildOfClass("Atmosphere")
	local tone = light:FindFirstChildOfClass("ColorCorrectionEffect")
	local sky = light:FindFirstChildOfClass("Sky")
	scene.light = {
		clock = light.ClockTime,
		latitude = light.GeographicLatitude,
		bright = light.Brightness,
		shade = color(light.Ambient),
		ambient = color(light.OutdoorAmbient),
		exposure = light.ExposureCompensation,
	}
	if air then
		scene.air = {
			color = color(air.Color),
			decay = color(air.Decay),
			density = air.Density,
			haze = air.Haze,
			glare = air.Glare,
			offset = air.Offset,
		}
	end
	if tone and tone.Enabled ~= false then
		scene.tone = {
			tint = color(tone.TintColor),
			bright = tone.Brightness,
			contrast = tone.Contrast,
			color = tone.Saturation,
		}
	end
	if sky then
		scene.sky = {
			sides = {
				id(sky.SkyboxRt) or "",
				id(sky.SkyboxLf) or "",
				id(sky.SkyboxUp) or "",
				id(sky.SkyboxDn) or "",
				id(sky.SkyboxBk) or "",
				id(sky.SkyboxFt) or "",
			},
			sun = id(sky.SunTextureId),
			moon = id(sky.MoonTextureId),
			sunSize = sky.SunAngularSize,
			moonSize = sky.MoonAngularSize,
			stars = sky.StarCount,
		}
	end
	local camera = services.Workspace.CurrentCamera
	scene.camera = {
		frame = frame(if view then view.frame else camera.CFrame),
		fov = view and view.fov or camera.FieldOfView,
	}
	local missing = {}
	for what in scene.missing do
		table.insert(missing, what)
	end
	scene.missing = missing
	return scene
end

return Scene
