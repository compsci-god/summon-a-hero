--!strict
-- Puts a place file into the stand-in for Roblox, and says what its 3D world shows at a moment.
local fs = require("@lune/fs")
local roblox = require("@lune/roblox")
local Place = {}

-- Everything the code and the pictures read. A property at its usual value is not copied.
local wanted = {}
for name in
	string.gmatch(
		"Size CFrame PivotOffset InitialSize Color Material Transparency Reflectance CastShadow Shape "
			.. "MeshId TextureID DoubleSided Anchored CanCollide ColorMap AlphaMode EmissiveMaskContent "
			.. "EmissiveStrength EmissiveTint Attachment0 Attachment1 PrimaryPart WorldPivotData Source "
			.. "Face Texture StudsPerTileU StudsPerTileV Brightness Range Angle Shadows Enabled Color3 "
			.. "Ambient OutdoorAmbient TimeOfDay GeographicLatitude ExposureCompensation Density Offset "
			.. "Decay Glare Haze Contrast Saturation TintColor Intensity Threshold Spread SkyboxBk SkyboxDn "
			.. "SkyboxFt SkyboxLf SkyboxRt SkyboxUp SunTextureId MoonTextureId SunAngularSize "
			.. "MoonAngularSize StarCount CelestialBodiesShown Cover Position AnchorPoint Rotation "
			.. "BackgroundColor3 BackgroundTransparency Text TextSize TextColor3 TextTransparency "
			.. "TextXAlignment TextYAlignment TextWrapped TextScaled RichText FontFace TextStrokeColor3 "
			.. "TextStrokeTransparency Visible ZIndex LayoutOrder ClipsDescendants Image ImageColor3 "
			.. "ImageTransparency CornerRadius Thickness PixelsPerStud CanvasSize SizingMode LightInfluence "
			.. "ToolTip Grip MeshType Scale VertexColor",
		"%S+"
	)
do
	table.insert(wanted, name)
end
local properties: { [string]: { string } } = {}
local function known(item: any): { string }
	local class = item.ClassName
	if not properties[class] then
		local found = {}
		for _, name in wanted do
			local ok, problem = pcall(function()
				return item[name]
			end)
			if ok or not string.find(tostring(problem), "not a valid member") then
				table.insert(found, name)
			end
		end
		properties[class] = found
	end
	return properties[class]
end

type Node = {
	class: string,
	name: string,
	-- In the order they are set, because a part's Position and Rotation also move its CFrame.
	values: { { name: string, value: any } },
	attributes: { [string]: any },
	children: { Node },
}
type Link = { from: Node, name: string, to: Node? }
type Snapshot = { stamp: string, roots: { Node }, links: { Link } }

-- What a file holds, without anything that belongs to one engine. Nothing may change it, because
-- every later load of the file is built from it.
local function read(file: string, stamp: string): Snapshot
	local place = roblox.deserializePlace(fs.readFile(file))
	local nodes: { [any]: Node } = {}
	local references: { { from: Node, name: string, value: any } } = {}
	local function describe(item: any, copied: boolean): Node
		local node: Node = {
			class = item.ClassName,
			name = item.Name,
			values = {},
			attributes = {},
			children = {},
		}
		nodes[item] = node
		if copied then
			local values = {}
			for _, name in known(item) do
				local ok, value = pcall(function()
					return item[name]
				end)
				if ok and value ~= nil then
					values[name] = value
				end
			end
			for name, value in values do
				if typeof(value) == "Instance" then
					table.insert(references, { from = node, name = name, value = value })
				elseif name == "WorldPivotData" then
					table.insert(node.values, { name = "WorldPivot", value = value })
				elseif name == "FontFace" then
					local font = string.match(tostring(value.Family), "([^/]+)%.json$")
					table.insert(node.values, { name = name, value = font })
				else
					table.insert(node.values, { name = name, value = value })
				end
			end
			node.attributes = item:GetAttributes()
		end
		for _, child in item:GetChildren() do
			table.insert(node.children, describe(child, true))
		end
		return node
	end
	local roots = {}
	for _, name in { "Workspace", "Lighting", "ReplicatedStorage" } do
		local from = place:FindFirstChild(name)
		if from then
			table.insert(roots, describe(from, name == "Lighting"))
		end
	end
	local links = {}
	for _, item in references do
		table.insert(links, { from = item.from, name = item.name, to = nodes[item.value] })
	end
	return { stamp = stamp, roots = roots, links = links }
end

-- Reading the map takes over a second, and one run opens it for every flow and screen. A file that
-- has changed since is read again.
local snapshots: { [string]: Snapshot } = {}
local function snapshot(file: string): Snapshot
	local about: any = fs.metadata(file)
	local stamp = about.size .. " " .. about.modifiedAt.unixTimestampMillis
	local found = snapshots[file]
	if not found or found.stamp ~= stamp then
		found = read(file, stamp)
		snapshots[file] = found
	end
	return found
end

-- Scripts of the repository run from their files. What only the map has is copied from it.
function Place.load(engine: any, file: string, skip: { [string]: boolean })
	local from = snapshot(file)
	local twins: { [Node]: any } = {}
	local function copy(node: Node, into: any)
		for _, item in node.values do
			into[item.name] = engine.own(item.value)
		end
		for name, value in node.attributes do
			into:SetAttribute(name, value)
		end
	end
	local function walk(parent: Node, into: any)
		for _, node in parent.children do
			if
				skip[parent.name .. "." .. node.name]
				or parent.class == "ReplicatedStorage" and into:FindFirstChild(node.name)
			then
				continue
			end
			local made = engine.new(node.class)
			made.Name = node.name
			twins[node] = made
			copy(node, made)
			walk(node, made)
			made.Parent = into
		end
	end
	for _, root in from.roots do
		local into = engine.base.game:GetService(root.name)
		twins[root] = into
		copy(root, into)
		walk(root, into)
	end
	for _, link in from.links do
		local into = twins[link.from]
		if into then
			into[link.name] = if link.to then twins[link.to] else nil
		end
	end
	local clock = engine.base.game:GetService("Lighting")
	local hours, minutes, seconds = string.match(clock.TimeOfDay or "", "(%d+):(%d+):(%d+)")
	clock.ClockTime = if hours
		then (tonumber(hours) :: number)
			+ (tonumber(minutes) :: number) / 60
			+ (tonumber(seconds) :: number) / 3600
		else 14
end

return Place
