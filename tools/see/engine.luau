--!strict
-- Enough of Roblox to run the real screens and the real order handling outside of it: instances,
-- signals, a clock that only moves when asked, and where every GUI object ends up on the screen.
local fs = require("@lune/fs")
local luau = require("@lune/luau")
local roblox = require("@lune/roblox")
local Vector2, UDim2 = roblox.Vector2, roblox.UDim2

local Engine = {}

-- All source, read once up front: Lune can't pause for a file while a script of the game runs.
local sources: { [string]: string } = {}
local folders: { [string]: boolean } = {}
local function scan(folder: string)
	if not fs.isDir(folder) then
		return
	end
	folders[folder] = true
	for _, name in fs.readDir(folder) do
		local path = folder .. "/" .. name
		if fs.isDir(path) then
			scan(path)
		elseif string.find(name, "%.luau$") then
			sources[path] = fs.readFile(path)
		end
	end
end
scan("src")

export type Rect = { x: number, y: number, w: number, h: number, s: number }
export type Engine = {
	base: { [string]: any },
	services: { [string]: any },
	overrides: { [string]: any },
	problems: { string },
	printed: { string },
	new: (class: string) -> any,
	signal: () -> any,
	require: (path: string) -> any,
	start: (fn: any, ...any) -> any,
	later: (seconds: number, fn: any, ...any) -> (),
	now: () -> number,
	advance: (seconds: number) -> (),
	own: (value: any) -> any,
	rect: (object: any) -> Rect,
}

-- How far each printable ASCII letter of Fredoka One moves the pen, in thousandths of its size.
-- stylua: ignore
local advances = {
	253,267,429,749,475,838,748,208,384,384,503,527,238,433,237,526,608,407,609,608,592,530,560,561,
	582,560,238,237,627,478,627,512,908,765,646,679,704,638,637,714,699,257,549,639,587,870,720,775,
	632,830,631,583,731,726,783,999,741,686,643,348,528,348,526,826,482,596,592,517,598,573,450,585,
	605,255,252,536,327,851,606,600,582,582,457,489,449,606,638,793,567,604,586,381,217,381,651,
}
-- Roblox's TextSize is the height of a line, and this font's lines are 1.21 em high.
local em = 1 / 1.21

local function textWidth(text: string, size: number): number
	local widest, line = 0, 0
	for _, code in { string.byte(string.gsub(text, "<[^>]*>", ""), 1, -1) } do
		if code == 10 then
			line = 0
		else
			line += (advances[code - 31] or 600) / 1000 * size * em
		end
		widest = math.max(widest, line)
	end
	return widest
end

local guiObjects = {
	Frame = true,
	TextLabel = true,
	TextButton = true,
	TextBox = true,
	ImageLabel = true,
	ImageButton = true,
	ScrollingFrame = true,
	ViewportFrame = true,
	CanvasGroup = true,
	VideoFrame = true,
}

-- What Roblox itself says about a class: what it is, and the value of a property nobody has set.
local samples: { [string]: any } = {}
local kinds: { [string]: boolean } = {}
local defaults: { [string]: { [string]: any } } = {}
local function sample(class: string): any
	if samples[class] == nil then
		local ok, made = pcall(roblox.Instance.new, class)
		samples[class] = if ok then made else false
	end
	return samples[class]
end
local function isA(class: string, wanted: string): boolean
	local key = class .. " " .. wanted
	if kinds[key] == nil then
		local known = sample(class)
		kinds[key] = wanted == class
			or wanted == "Instance"
			or (known and known:IsA(wanted)) == true
	end
	return kinds[key]
end
local function default(class: string, key: string): any
	local known = defaults[class]
	if not known then
		known = {}
		defaults[class] = known
	end
	if known[key] == nil then
		local ok, value = pcall(function()
			return sample(class)[key]
		end)
		local usable = ok
			and value ~= nil
			and type(value) ~= "function"
			and typeof(value) ~= "Instance"
			and typeof(value) ~= "RBXScriptSignal"
		known[key] = if usable then { value } else false
	end
	return if known[key] then known[key][1] else nil
end

local events = {}
for name in
	string.gmatch(
		"Activated Destroying InputBegan InputEnded InputChanged MouseEnter MouseLeave MouseMoved "
			.. "MouseButton1Down MouseButton1Up MouseButton1Click SelectionGained SelectionLost "
			.. "CharacterAdded CharacterRemoving ChildAdded ChildRemoved DescendantAdded "
			.. "DescendantRemoving Pressed OnClose PromptShown PromptHidden "
			.. "Released FocusLost Focused Changed AttributeChanged Completed Unequipped Equipped "
			.. "OnClientEvent OnServerEvent PlayerAdded PlayerRemoving PreRender RenderStepped "
			.. "Heartbeat PreSimulation PostSimulation Stepped Triggered PromptButtonHoldBegan "
			.. "PromptButtonHoldEnded Died AncestryChanged "
			.. "LastInputTypeChanged MenuOpened MenuClosed JumpRequest StateChanged Touched "
			.. "TeleportInitFailed",
		"%S+"
	)
do
	events[name] = true
end

-- What waits for the clock, as a binary heap: the next one is first, and equal times keep the order
-- they were asked for in.
type Task = { at: number, order: number, run: () -> () }
local function before(a: Task, b: Task): boolean
	return if a.at == b.at then a.order < b.order else a.at < b.at
end
local function push(heap: { Task }, item: Task)
	local at = #heap + 1
	while at > 1 do
		local above = at // 2
		if not before(item, heap[above]) then
			break
		end
		heap[at] = heap[above]
		at = above
	end
	heap[at] = item
end
local function pop(heap: { Task }): Task?
	local first = heap[1]
	local item = table.remove(heap)
	local size = #heap
	if not item or size == 0 then
		return first
	end
	local at = 1
	while at * 2 <= size do
		local below = at * 2
		if below < size and before(heap[below + 1], heap[below]) then
			below += 1
		end
		if not before(heap[below], item) then
			break
		end
		heap[at] = heap[below]
		at = below
	end
	heap[at] = item
	return first
end

function Engine.new(): Engine
	local clock = 0
	local order = 0
	local queue: { Task } = {}
	local problems: { string } = {}
	local printed: { string } = {}
	local cancelled: { [any]: boolean } = {}

	local function resume(thread: any, ...: any)
		if cancelled[thread] then
			return
		end
		local ok, message = coroutine.resume(thread, ...)
		if not ok then
			table.insert(problems, debug.traceback(thread, tostring(message)))
		end
	end
	local function start(fn: any, ...: any): any
		local thread = if type(fn) == "thread" then fn else coroutine.create(fn)
		resume(thread, ...)
		return thread
	end
	local function later(seconds: number, fn: any, ...: any): any
		local thread = if type(fn) == "thread" then fn else coroutine.create(fn)
		local given = table.pack(...)
		order += 1
		push(queue, {
			at = clock + math.max(0, seconds),
			order = order,
			run = function()
				resume(thread, table.unpack(given, 1, given.n))
			end,
		})
		return thread
	end

	local function signal(): any
		local handlers: { any } = {}
		local made = {}
		local function connect(fn: any, once: boolean): any
			local connection = { Connected = true }
			local handler = { fn = fn, connection = connection }
			table.insert(handlers, handler)
			function connection.Disconnect()
				if not connection.Connected then
					return
				end
				connection.Connected = false
				local at = table.find(handlers, handler)
				if at then
					table.remove(handlers, at)
				end
			end
			if once then
				handler.fn = function(...)
					connection.Disconnect()
					fn(...)
				end
			end
			return connection
		end
		function made.Connect(_, fn)
			return connect(fn, false)
		end
		function made.Once(_, fn)
			return connect(fn, true)
		end
		function made.Wait()
			local thread = coroutine.running()
			connect(function(...)
				resume(thread, ...)
			end, true)
			return coroutine.yield()
		end
		function made.Fire(_, ...)
			for _, handler in table.clone(handlers) do
				if handler.connection.Connected then
					start(handler.fn, ...)
				end
			end
		end
		return made
	end

	local rect: (any) -> Rect
	-- Enum.A.B is one table per name, so two lookups compare equal.
	local groups: { [string]: any } = {}
	local Enum = setmetatable({}, {
		__index = function(_, group)
			groups[group] = groups[group]
				or setmetatable({}, {
					__index = function(items, name)
						local known, value = pcall(function()
							return (roblox.Enum :: any)[group][name].Value
						end)
						local data =
							{ Name = name, EnumType = group, Value = known and value or nil }
						local item = setmetatable(data, {
							__tostring = function()
								return group .. "." .. name
							end,
						})
						rawset(items, name, item)
						return item
					end,
				})
			return groups[group]
		end,
	})
	-- Lune's own enum items become the ones above.
	local function own(value: any): any
		if typeof(value) == "EnumItem" then
			local group = string.gsub(tostring(value.EnumType), "^Enum%.", "")
			return (Enum :: any)[group][value.Name]
		end
		return value
	end

	local settings = { patient = false }
	local tags: { [string]: { any } } = {}
	local instanceTags: { [any]: { [string]: boolean } } = {}
	local tagAdded: { [string]: any } = {}
	local tagRemoved: { [string]: any } = {}
	local function addTag(item: any, tag: string)
		if item == nil or type(tag) ~= "string" then
			return
		end
		local owned = instanceTags[item]
		if owned and owned[tag] then
			return
		end
		if not owned then
			owned = {}
			instanceTags[item] = owned
		end
		owned[tag] = true
		local list = tags[tag]
		if not list then
			list = {}
			tags[tag] = list
		end
		table.insert(list, item)
		if tagAdded[tag] then
			tagAdded[tag]:Fire(item)
		end
	end
	local function removeTag(item: any, tag: string)
		local owned = instanceTags[item]
		if not owned or not owned[tag] then
			return
		end
		owned[tag] = nil
		if next(owned) == nil then
			instanceTags[item] = nil
		end
		local list = tags[tag]
		if list then
			local at = table.find(list, item)
			if at then
				table.remove(list, at)
			end
			if #list == 0 then
				tags[tag] = nil
			end
		end
		if tagRemoved[tag] then
			tagRemoved[tag]:Fire(item)
		end
	end
	local function hasTag(item: any, tag: string): boolean
		local owned = instanceTags[item]
		return (owned and owned[tag]) == true
	end
	local function clearTags(item: any)
		local owned = instanceTags[item]
		if not owned then
			return
		end
		local names = {}
		for tag in owned do
			table.insert(names, tag)
		end
		for _, tag in names do
			removeTag(item, tag)
		end
	end
	local function new(class: string): any
		local data: { [string]: any } = { Name = class, ClassName = class, Archivable = true }
		if guiObjects[class] then
			data.Visible = true
			data.ZIndex = 1
			data.LayoutOrder = 0
			data.Rotation = 0
			data.Size = if class == "Frame" or guiObjects[class] then UDim2.new() else nil
			data.Position = UDim2.new()
			data.AnchorPoint = Vector2.zero
			data.BackgroundTransparency = 0
			data.Text = if class == "TextLabel"
					or class == "TextButton"
					or class == "TextBox"
				then ""
				else nil
			data.CanvasPosition = if class == "ScrollingFrame" then Vector2.zero else nil
			data.CanvasSize = if class == "ScrollingFrame" then UDim2.fromScale(0, 2) else nil
		elseif class == "ScreenGui" then
			data.Enabled = true
			data.DisplayOrder = 0
		elseif class == "UIScale" then
			data.Scale = 1
		elseif class == "NumberValue" then
			data.Value = 0
		elseif class == "UIListLayout" then
			data.Padding = roblox.UDim.new()
		elseif class == "UIGridLayout" then
			data.CellSize = UDim2.fromOffset(100, 100)
			data.CellPadding = UDim2.fromOffset(5, 5)
		elseif class == "Motor6D" then
			data.Transform = roblox.CFrame.identity
		end
		local isPart = isA(class, "BasePart")
		-- The screens list what somebody has set, so theirs get no other values.
		local fills = not (
			guiObjects[class]
			or class == "ScreenGui"
			or string.sub(class, 1, 2) == "UI"
		)
		local children: { any } = {}
		local signals: { [string]: any } = {}
		local changed: { [string]: any } = {}
		local attributes: { [string]: any } = {}
		local watched: { [string]: any } = {}
		local object: any = {}
		local methods: { [string]: any } = {}
		local function fire(name: string, ...: any)
			if signals[name] then
				signals[name]:Fire(...)
			end
		end

		function methods.IsA(_, wanted)
			return isA(class, wanted)
		end
		-- Tells this object and everything above it, when somebody listens.
		function methods._tell(_, name, items)
			local at = object
			while at do
				if at:_hears(name) then
					items = items or { object }
					for _, item in items do
						at[name]:Fire(item)
					end
				end
				at = at.Parent
			end
		end
		function methods._hears(_, name)
			return signals[name] ~= nil
		end
		function methods.GetChildren()
			return table.clone(children)
		end
		function methods.GetDescendants()
			local found = {}
			object:_collect(found)
			return found
		end
		-- Adds everything below this object to one list, each object right before what is in it.
		function methods._collect(_, found)
			for _, child in children do
				table.insert(found, child)
				child:_collect(found)
			end
		end
		function methods.FindFirstChild(_, name, deep)
			for _, child in children do
				if child.Name == name then
					return child
				end
			end
			if deep then
				for _, child in children do
					local below = child:FindFirstChild(name, true)
					if below then
						return below
					end
				end
			end
			-- Code folders hang off a service without being instances.
			return rawget(data, "Code") and data.Code[name] or nil
		end
		function methods.WaitForChild(_, name, timeout)
			local found = object:FindFirstChild(name)
			local last = clock + (timeout or 10)
			while not found and settings.patient and clock < last do
				later(1 / 30, coroutine.running())
				coroutine.yield()
				found = object:FindFirstChild(name)
			end
			if not found and not timeout then
				error(
					"Nothing here is ever called "
						.. name
						.. ", so "
						.. data.Name
						.. " waits forever",
					2
				)
			end
			return found
		end
		function methods.FindFirstChildOfClass(_, wanted)
			for _, child in children do
				if child.ClassName == wanted then
					return child
				end
			end
			return nil
		end
		function methods.FindFirstChildWhichIsA(_, wanted)
			for _, child in children do
				if child:IsA(wanted) then
					return child
				end
			end
			return nil
		end
		function methods.FindFirstAncestorWhichIsA(_, wanted)
			local above = data.Parent
			while above and not above:IsA(wanted) do
				above = above.Parent
			end
			return above
		end
		function methods.IsDescendantOf(_, other)
			local above = data.Parent
			while above do
				if above == other then
					return true
				end
				above = above.Parent
			end
			return false
		end
		function methods.GetFullName()
			return (if data.Parent then data.Parent:GetFullName() .. "." else "") .. data.Name
		end
		function methods.GetPropertyChangedSignal(_, property)
			changed[property] = changed[property] or signal()
			return changed[property]
		end
		function methods.GetAttribute(_, name)
			return attributes[name]
		end
		function methods.GetAttributes()
			return table.clone(attributes)
		end
		function methods.SetAttribute(_, name, value)
			if attributes[name] ~= value then
				attributes[name] = value
				if watched[name] then
					watched[name]:Fire()
				end
				fire("AttributeChanged", name)
			end
		end
		function methods.GetAttributeChangedSignal(_, name)
			watched[name] = watched[name] or signal()
			return watched[name]
		end
		function methods.GetPivot()
			if isPart then
				return object.CFrame * (object.PivotOffset or roblox.CFrame.new())
			elseif data.PrimaryPart then
				return data.PrimaryPart:GetPivot()
			end
			return data.WorldPivot or data.CFrame or roblox.CFrame.new()
		end
		local function each(fn: (any) -> ())
			for _, item in object:GetDescendants() do
				fn(item)
			end
		end
		function methods.PivotTo(_, to)
			local from = object:GetPivot():Inverse()
			local function move(item: any)
				if item:IsA("BasePart") then
					item.CFrame = to * (from * (item.CFrame or roblox.CFrame.new()))
				elseif item.ClassName == "Model" and item.WorldPivot then
					item.WorldPivot = to * (from * item.WorldPivot)
				end
			end
			each(move)
			if isPart then
				move(object)
			else
				data.WorldPivot = to
			end
		end
		function methods.GetPrimaryPartCFrame()
			local primary = data.PrimaryPart
			assert(
				primary,
				"Model:GetPrimaryPartCFrame() failed because no PrimaryPart has been set"
			)
			return primary.CFrame
		end
		function methods.SetPrimaryPartCFrame(_, cf)
			local primary = data.PrimaryPart
			assert(
				primary,
				"Model:SetPrimaryPartCFrame() failed because no PrimaryPart has been set"
			)
			object:PivotTo(cf * (primary.PivotOffset or roblox.CFrame.new()))
		end
		function methods.MoveTo(_, position)
			local pivot = object:GetPivot()
			object:PivotTo(roblox.CFrame.new(position) * pivot.Rotation)
		end
		function methods.GetScale()
			return data.Zoom or 1
		end
		function methods.ScaleTo(_, scale)
			local k = scale / (data.Zoom or 1)
			local pivot = object:GetPivot()
			local function grow(frame: any): any
				return roblox.CFrame.new(frame.Position * k) * frame.Rotation
			end
			each(function(item)
				if item:IsA("BasePart") then
					local at = grow(pivot:ToObjectSpace(item.CFrame))
					item.Size *= k
					item.PivotOffset = grow(item.PivotOffset)
					item.CFrame = pivot * at
				elseif item.ClassName == "Attachment" then
					item.CFrame = grow(item.CFrame)
				end
			end)
			data.Zoom = scale
			data.WorldPivot = pivot
		end
		function methods.GetBoundingBox()
			local frame = object:GetPivot().Rotation
			local low, high = roblox.Vector3.one * math.huge, roblox.Vector3.one * -math.huge
			local function cover(part: any)
				if not part:IsA("BasePart") then
					return
				end
				local at = frame:ToObjectSpace(part.CFrame)
				local half = part.Size / 2
				local x, y, z =
					at.RightVector * half.X, at.UpVector * half.Y, at.LookVector * half.Z
				local reach = roblox.Vector3.new(
					math.abs(x.X) + math.abs(y.X) + math.abs(z.X),
					math.abs(x.Y) + math.abs(y.Y) + math.abs(z.Y),
					math.abs(x.Z) + math.abs(y.Z) + math.abs(z.Z)
				)
				low, high = low:Min(at.Position - reach), high:Max(at.Position + reach)
			end
			each(cover)
			if isPart then
				cover(object)
			end
			if low.X > high.X then
				return object:GetPivot(), roblox.Vector3.zero
			end
			return frame * roblox.CFrame.new((low + high) / 2), high - low
		end
		function methods.GetExtentsSize()
			local _, size = object:GetBoundingBox()
			return size
		end
		function methods.ClearAllChildren()
			for _, child in table.clone(children) do
				child:Destroy()
			end
		end
		-- References to something inside the copy point at the copied one.
		function methods.Clone(_, map)
			local outer = map == nil
			local twins: { [any]: any } = map or {}
			local copy = new(class)
			twins[object] = copy
			for key, value in data do
				if key ~= "Parent" then
					copy[key] = value
				end
			end
			for key, value in attributes do
				copy:SetAttribute(key, value)
			end
			for _, child in children do
				if child.Archivable ~= false then
					child:Clone(twins).Parent = copy
				end
			end
			if outer then
				for _, twin in twins do
					for _, key in { "PrimaryPart", "Attachment0", "Attachment1", "Part0", "Part1" } do
						local old = twin[key]
						if old ~= nil and twins[old] then
							twin[key] = twins[old]
						end
					end
				end
			end
			return copy
		end
		function methods._adopt(_, child)
			table.insert(children, child)
			fire("ChildAdded", child)
			local above = object
			while above do
				if above:_hears("DescendantAdded") then
					local items = { child }
					child:_collect(items)
					object:_tell("DescendantAdded", items)
					break
				end
				above = above.Parent
			end
		end
		function methods._drop(_, child)
			local at = table.find(children, child)
			if at then
				table.remove(children, at)
				fire("ChildRemoved", child)
			end
		end
		function methods.Destroy()
			fire("Destroying")
			clearTags(object)
			object.Parent = nil
			for _, child in table.clone(children) do
				child:Destroy()
			end
		end
		-- Services and humanoids: things a screen asks for that have nothing to show here.
		for name in
			string.gmatch(
				"SetCoreGuiEnabled PreloadAsync Emit ChangeState AddItem "
					.. "BindToClose Raycast Spherecast Blockcast SetNetworkOwner Clear "
					.. "Play Stop Pause",
				"%S+"
			)
		do
			methods[name] = function() end
		end
		if class == "CollectionService" then
			function methods.AddTag(_, item, tag)
				addTag(item, tag)
			end
			function methods.RemoveTag(_, item, tag)
				removeTag(item, tag)
			end
			function methods.HasTag(_, item, tag)
				return hasTag(item, tag)
			end
			function methods.GetTagged(_, tag)
				return if tags[tag] then table.clone(tags[tag]) else {}
			end
			function methods.GetInstanceAddedSignal(_, tag)
				tagAdded[tag] = tagAdded[tag] or signal()
				return tagAdded[tag]
			end
			function methods.GetInstanceRemovedSignal(_, tag)
				tagRemoved[tag] = tagRemoved[tag] or signal()
				return tagRemoved[tag]
			end
		else
			function methods.AddTag(_, tag)
				addTag(object, tag)
			end
			function methods.RemoveTag(_, tag)
				removeTag(object, tag)
			end
			function methods.HasTag(_, tag)
				return hasTag(object, tag)
			end
		end
		for name in string.gmatch("IsMouseButtonPressed IsGamepadButtonDown IsKeyDown", "%S+") do
			methods[name] = function()
				return false
			end
		end
		function methods.GetKeysPressed()
			return {}
		end
		function methods.GetFocusedTextBox()
			return nil
		end

		setmetatable(object, {
			__index = function(_, key)
				if methods[key] then
					return methods[key]
				elseif key == "Parent" then
					return data.Parent
				elseif events[key] then
					signals[key] = signals[key] or signal()
					return signals[key]
				elseif key == "AbsoluteSize" and (guiObjects[class] or class == "ScreenGui") then
					local r = rect(object)
					return Vector2.new(r.w, r.h)
				elseif
					key == "AbsolutePosition" and (guiObjects[class] or class == "ScreenGui")
				then
					local r = rect(object)
					return Vector2.new(r.x, r.y)
				elseif isPart or class == "Attachment" then
					local frame = data.CFrame or roblox.CFrame.new()
					if key == "Position" then
						return frame.Position
					elseif key == "WorldCFrame" or key == "WorldPosition" then
						local parent = data.Parent
						if parent and parent:IsA("BasePart") then
							frame = parent.CFrame * frame
						end
						return if key == "WorldCFrame" then frame else frame.Position
					elseif key == "Orientation" or key == "Rotation" then
						local x, y, z = frame:ToOrientation()
						return roblox.Vector3.new(math.deg(x), math.deg(y), math.deg(z))
					end
				end
				local value = data[key]
				if value == nil and data.Code then
					value = data.Code[key]
				end
				if value == nil then
					for _, child in children do
						if child.Name == key then
							return child
						end
					end
				end
				if value == nil and fills then
					return own(default(class, key))
				end
				return value
			end,
			__newindex = function(_, key, value)
				if key == "Parent" then
					if data.Parent == value then
						return
					end
					if data.Parent then
						local above = data.Parent
						while above do
							if above:_hears("DescendantRemoving") then
								local items = { object }
								object:_collect(items)
								data.Parent:_tell("DescendantRemoving", items)
								break
							end
							above = above.Parent
						end
						data.Parent:_drop(object)
					end
					data.Parent = value
					if value then
						value:_adopt(object)
					end
					return
				end
				if isPart or class == "Attachment" then
					local frame = data.CFrame or roblox.CFrame.new()
					if key == "Position" then
						key, value = "CFrame", roblox.CFrame.new(value) * frame.Rotation
					elseif key == "Orientation" or key == "Rotation" then
						key = "CFrame"
						value = roblox.CFrame.new(frame.Position)
							* roblox.CFrame.fromOrientation(
								math.rad(value.X),
								math.rad(value.Y),
								math.rad(value.Z)
							)
					elseif key == "WorldPosition" or key == "WorldCFrame" then
						local parent = data.Parent
						local outer = if parent and parent:IsA("BasePart")
							then parent.CFrame
							else roblox.CFrame.new()
						value = if key == "WorldCFrame"
							then outer:ToObjectSpace(value)
							else roblox.CFrame.new(outer:PointToObjectSpace(value)) * frame.Rotation
						key = "CFrame"
					end
				end
				if data[key] ~= value then
					data[key] = value
					if changed[key] then
						changed[key]:Fire()
					end
				end
			end,
			__tostring = function()
				return data.Name
			end,
		})
		return object
	end

	-- Where an object lands, in screen pixels. s is how much the UIScales above it enlarge offsets.
	local function sides(object: any, w: number, h: number): (number, number, number, number)
		local padding = object:FindFirstChildOfClass("UIPadding")
		if not padding then
			return 0, 0, 0, 0
		end
		local function side(value: any, of: number): number
			return if value then value.Scale * of + value.Offset else 0
		end
		return side(padding.PaddingLeft, w),
			side(padding.PaddingTop, h),
			side(padding.PaddingRight, w),
			side(padding.PaddingBottom, h)
	end

	local measure: (any, Rect) -> (number, number, number)
	local function automatic(object: any, w: number, s: number): (number, number)
		local left, top, right, bottom = sides(object, 0, 0)
		local wide, tall = 0, 0
		-- On a frame this can be a child of that name.
		local text = object.Text
		if type(text) == "string" and text ~= "" then
			local size = object.TextSize or 8
			local limit = object:FindFirstChildOfClass("UISizeConstraint")
			local most = if limit and limit.MaxSize then limit.MaxSize.X else math.huge
			if not string.find(tostring(object.AutomaticSize), "X") then
				most = math.min(most, w / s)
			end
			local long = textWidth(text, size)
			local _, breaks = string.gsub(text, "\n", "")
			local lines = 1 + breaks
			if object.TextWrapped and long > most then
				lines += math.ceil(long / most) - 1
			end
			wide = math.min(long, most)
			tall = lines * size * (object.LineHeight or 1)
		end
		local list = object:FindFirstChildOfClass("UIListLayout")
		local along = list ~= nil and tostring(list.FillDirection) == "FillDirection.Horizontal"
		local count = 0
		for _, child in object:GetChildren() do
			if child:IsA("GuiObject") and child.Visible then
				count += 1
				local cw, ch =
					measure(child, { x = 0, y = 0, w = w - (left + right) * s, h = 0, s = s })
				cw, ch = cw / s, ch / s
				if child.Size.X.Scale ~= 0 then
					cw = 0
				end
				if list and along then
					wide, tall = wide + cw, math.max(tall, ch)
				elseif list then
					wide, tall = math.max(wide, cw), tall + ch
				else
					wide = math.max(wide, cw + child.Position.X.Offset)
					tall = math.max(tall, ch + child.Position.Y.Offset)
				end
			end
		end
		if list and count > 1 then
			local gap = list.Padding.Offset * (count - 1)
			if along then
				wide += gap
			else
				tall += gap
			end
		end
		return (wide + left + right) * s, (tall + top + bottom) * s
	end

	function measure(object: any, inside: Rect): (number, number, number)
		local zoom = object:FindFirstChildOfClass("UIScale")
		local own = if zoom then zoom.Scale else 1
		local s = inside.s * own
		local size = object.Size
		local w = inside.w * size.X.Scale * own + size.X.Offset * s
		local h = inside.h * size.Y.Scale * own + size.Y.Offset * s
		local limit = object:FindFirstChildOfClass("UISizeConstraint")
		if limit and limit.MaxSize then
			w, h = math.min(w, limit.MaxSize.X * s), math.min(h, limit.MaxSize.Y * s)
		end
		local auto = tostring(object.AutomaticSize or "")
		if string.find(auto, "[XY]") then
			local aw, ah = automatic(object, w, s)
			if string.find(auto, "%.X") then
				w = math.max(w, aw)
			end
			if string.find(auto, "Y$") then
				h = math.max(h, ah)
			end
		end
		local shape = object:FindFirstChildOfClass("UIAspectRatioConstraint")
		if shape then
			local ratio = shape.AspectRatio or 1
			w = math.min(w, h * ratio)
			h = w / ratio
		end
		return w, h, s
	end

	local screen: any = nil
	function rect(object: any): Rect
		if object.ClassName == "ScreenGui" then
			return screen(object)
		end
		local parent = object.Parent
		while parent and not (parent:IsA("GuiObject") or parent.ClassName == "ScreenGui") do
			parent = parent.Parent
		end
		if not parent then
			return { x = 0, y = 0, w = 0, h = 0, s = 1 }
		end
		local outer = rect(parent)
		local left, top, right, bottom = sides(parent, outer.w / outer.s, outer.h / outer.s)
		local s = outer.s
		local inside = {
			x = outer.x + left * s,
			y = outer.y + top * s,
			w = outer.w - (left + right) * s,
			h = outer.h - (top + bottom) * s,
			s = s,
		}
		if parent.ClassName == "ScrollingFrame" and parent.CanvasPosition then
			inside.y -= parent.CanvasPosition.Y
			inside.x -= parent.CanvasPosition.X
		end
		local w, h, own = measure(object, inside)
		local grid = parent:FindFirstChildOfClass("UIGridLayout")
		local list = parent:FindFirstChildOfClass("UIListLayout")
		if not grid and not list then
			local at, anchor = object.Position, object.AnchorPoint
			return {
				x = inside.x + inside.w * at.X.Scale + at.X.Offset * s - anchor.X * w,
				y = inside.y + inside.h * at.Y.Scale + at.Y.Offset * s - anchor.Y * h,
				w = w,
				h = h,
				s = own,
			}
		end
		local row: { any } = {}
		for i, child in parent:GetChildren() do
			if child:IsA("GuiObject") and child.Visible then
				table.insert(row, { child = child, order = child.LayoutOrder * 1000 + i })
			end
		end
		table.sort(row, function(a, b)
			return a.order < b.order
		end)
		local layout = grid or list
		local across = tostring(layout.HorizontalAlignment or "Left")
		local down = tostring(layout.VerticalAlignment or "Top")
		local function lead(free: number, name: string): number
			return if string.find(name, "Center")
				then free / 2
				elseif string.find(name, "Right") or string.find(name, "Bottom") then free
				else 0
		end
		if grid then
			local cell, gap = grid.CellSize, grid.CellPadding
			local cw = inside.w * cell.X.Scale + cell.X.Offset * s
			local ch = inside.h * cell.Y.Scale + cell.Y.Offset * s
			local gx = inside.w * gap.X.Scale + gap.X.Offset * s
			local gy = inside.h * gap.Y.Scale + gap.Y.Offset * s
			local columns = math.max(1, math.floor((inside.w + gx + 0.01) / (cw + gx)))
			for i, item in row do
				if item.child == object then
					local column, line = (i - 1) % columns, (i - 1) // columns
					local here = math.min(columns, #row - line * columns)
					return {
						x = inside.x
							+ lead(inside.w - here * (cw + gx) + gx, across)
							+ column * (cw + gx),
						y = inside.y + line * (ch + gy),
						w = cw,
						h = ch,
						s = own,
					}
				end
			end
		end
		local horizontal = tostring(layout.FillDirection) == "FillDirection.Horizontal"
		local gap = if list then list.Padding.Offset * s else 0
		local total, before = -gap, 0
		for _, item in row do
			if item.child == object then
				before = total + gap
			end
			local cw, ch = measure(item.child, inside)
			total += (if horizontal then cw else ch) + gap
		end
		return {
			x = inside.x + (if horizontal
				then lead(inside.w - total, across) + before
				else lead(inside.w - w, across)),
			y = inside.y + (if horizontal
				then lead(inside.h - h, down)
				else lead(inside.h - total, down) + before),
			w = w,
			h = h,
			s = own,
		}
	end

	local services: { [string]: any } = {}
	-- What scripts asked to run on every frame, by priority.
	local steps: { { name: string, priority: number, fn: any } } = {}
	local function bind(_, name: string, priority: number, fn: any)
		table.insert(steps, { name = name, priority = priority, fn = fn })
		table.sort(steps, function(a, b)
			return a.priority < b.priority
		end)
	end
	local function unbind(_, name: string)
		for i = #steps, 1, -1 do
			if steps[i].name == name then
				table.remove(steps, i)
			end
		end
	end
	local renderer = {
		advance = function(seconds: number)
			local target = clock + seconds
			local frame = 1 / 30
			local run = services.RunService
			local renderedAt = clock
			while true do
				local due = queue[1]
				local tick = math.min(target, (math.floor(renderedAt / frame + 1e-6) + 1) * frame)
				if due and due.at <= tick then
					pop(queue)
					clock = math.max(clock, due.at)
					due.run()
				elseif seconds > 0 and renderedAt < target - 1e-9 then
					clock = math.max(clock, tick)
					renderedAt = tick
					for _, name in { "PreRender", "RenderStepped" } do
						run[name]:Fire(frame)
					end
					for _, step in steps do
						start(step.fn, frame)
					end
					for _, name in { "PreSimulation", "PostSimulation", "Heartbeat" } do
						run[name]:Fire(frame)
					end
				else
					break
				end
			end
		end,
	}

	local handles: { [string]: any } = {}
	local loaded: { [string]: any } = {}
	local loading: { [string]: boolean } = {}
	local overrides: { [string]: any } = {}
	local base: { [string]: any } = {}

	local function file(path: string): string?
		for _, ending in { ".luau", "/init.luau", "/init.client.luau", "/init.server.luau" } do
			if sources[path .. ending] then
				return path .. ending
			end
		end
		return nil
	end

	-- A script or folder of the repository as scripts see it: script.Parent.Kit.
	local function handle(path: string): any
		if handles[path] then
			return handles[path]
		end
		local made: any = {}
		local attributes = {}
		local methods = {}
		function methods.WaitForChild(_, name)
			return assert(made[name], path .. " has no " .. name)
		end
		function methods.FindFirstChild(_, name)
			return made[name]
		end
		function methods.SetAttribute(_, name, value)
			attributes[name] = value
		end
		function methods.GetAttribute(_, name)
			return attributes[name]
		end
		setmetatable(made, {
			__index = function(_, name)
				if methods[name] then
					return methods[name]
				elseif name == "Name" then
					return string.match(path, "[^/]+$")
				elseif name == "Path" then
					return path
				elseif name == "Parent" then
					return handle(string.match(path, "^(.+)/[^/]+$") or "src")
				end
				local below = path .. "/" .. name
				return if overrides[below] ~= nil
						or file(below)
						or folders[below]
					then handle(below)
					else nil
			end,
			__tostring = function()
				return path
			end,
		})
		handles[path] = made
		return made
	end

	local environment: (any, string) -> any
	local function load(path: any): any
		-- A script that only the map has.
		if type(path) == "table" then
			if loaded[path] == nil then
				loaded[path] = luau.load(path.Source, {
					debugName = path:GetFullName(),
					environment = environment(path, path.Name),
					injectGlobals = true,
				})()
			end
			return loaded[path]
		end
		if overrides[path] ~= nil then
			return overrides[path]
		elseif loaded[path] ~= nil then
			return loaded[path]
		elseif loading[path] then
			error(path .. " requires itself")
		end
		loading[path] = true
		local where = assert(file(path), "No script at " .. path)
		local chunk = luau.load(sources[where], {
			debugName = where,
			environment = environment(handle(path), where),
			injectGlobals = true,
		})
		loaded[path] = chunk()
		return loaded[path]
	end

	function environment(script: any, where: string): any
		local made = table.clone(base)
		made.script = script
		made.require = function(module)
			assert(module, where .. " requires a script that does not exist")
			return load(if module.ClassName == "ModuleScript" then module else module.Path)
		end
		return made
	end

	for _, name in
		{
			"Content",
			"CFrame",
			"Vector3",
			"Vector2",
			"UDim",
			"UDim2",
			"Color3",
			"ColorSequence",
			"ColorSequenceKeypoint",
			"NumberSequence",
			"NumberSequenceKeypoint",
			"NumberRange",
			"Rect",
			"BrickColor",
			"Ray",
			"Region3",
			"PhysicalProperties",
		}
	do
		base[name] = roblox[name]
	end
	base.Enum = Enum
	local function randomFromState(initialState: number): any
		local s = if initialState == 0 then 123456789 else initialState
		local function nextU32(): number
			s = bit32.bxor(s, bit32.lshift(s, 13))
			s = bit32.bxor(s, bit32.rshift(s, 17))
			s = bit32.bxor(s, bit32.lshift(s, 5))
			return s
		end
		local rng: any = {}
		function rng:NextNumber(min: number?, max: number?): number
			local u = nextU32() / 4294967296
			if min == nil then
				return u
			elseif max == nil then
				return u * min
			end
			return min + u * (max - min)
		end
		function rng:NextInteger(min: number, max: number): number
			local lo = math.min(math.floor(min), math.floor(max))
			local hi = math.max(math.floor(min), math.floor(max))
			return lo + (nextU32() % (hi - lo + 1))
		end
		function rng:NextUnitVector(): any
			local z = rng:NextNumber(-1, 1)
			local theta = rng:NextNumber(0, math.pi * 2)
			local r = math.sqrt(math.max(0, 1 - z * z))
			return roblox.Vector3.new(r * math.cos(theta), z, r * math.sin(theta))
		end
		function rng:Shuffle(t: { any })
			for i = #t, 2, -1 do
				local j = rng:NextInteger(1, i)
				t[i], t[j] = t[j], t[i]
			end
		end
		function rng:Clone(): any
			return randomFromState(s)
		end
		return rng
	end
	local function makeRandom(seed: number?): any
		local s = if seed ~= nil then math.floor(seed) % 4294967296 else 123456789
		local rng = randomFromState(s)
		-- Warm up once so sequential seeds produce uncorrelated first draws.
		rng:NextNumber()
		return rng
	end
	base.Random = { new = makeRandom }
	base.RaycastParams = {
		new = function()
			return { AddToFilter = function() end }
		end,
	}
	base.OverlapParams = base.RaycastParams
	base.Instance = {
		new = function(class, parent)
			local made = new(class)
			if parent then
				made.Parent = parent
			end
			return made
		end,
	}
	base.Font = {
		fromEnum = function(item)
			return item.Name
		end,
		new = function(family)
			return string.match(family, "([^/]+)%.json$") or family
		end,
		fromName = function(name)
			return name
		end,
	}
	base.TweenInfo = {
		new = function(seconds, _, _, repeats)
			return { Time = seconds or 1, RepeatCount = repeats or 0 }
		end,
	}
	base.task = {
		spawn = start,
		defer = function(fn, ...)
			return later(0, fn, ...)
		end,
		delay = later,
		wait = function(seconds)
			local since = clock
			later(math.max(seconds or 0, 1 / 60), coroutine.running())
			coroutine.yield()
			return clock - since
		end,
		cancel = function(thread)
			cancelled[thread] = true
		end,
	}
	base.os = {
		clock = function()
			return clock
		end,
		-- One fixed evening, so two runs draw the same picture.
		time = function()
			return 1766430000 + math.floor(clock)
		end,
		date = os.date,
	}
	local function log(...: any)
		local words = {}
		for _, word in { ... } do
			table.insert(words, tostring(word))
		end
		table.insert(printed, table.concat(words, " "))
	end
	base.print = log
	base.warn = log
	base.typeof = function(value)
		return if type(value) == "table" and type(value.IsA) == "function"
			then "Instance"
			else typeof(value)
	end

	return {
		base = base,
		services = services,
		overrides = overrides,
		settings = settings,
		bind = bind,
		unbind = unbind,
		own = own,
		problems = problems,
		printed = printed,
		new = new,
		signal = signal,
		require = load,
		clear = function(prefix: string)
			for key in table.clone(loaded) do
				if string.sub(key, 1, #prefix) == prefix then
					loaded[key] = nil
				end
			end
			for key in table.clone(loading) do
				if string.sub(key, 1, #prefix) == prefix then
					loading[key] = nil
				end
			end
		end,
		exists = function(path: string): boolean
			return file(path) ~= nil
		end,
		start = start,
		later = later,
		now = function()
			return clock
		end,
		advance = renderer.advance,
		rect = rect,
		handle = handle,
		screens = function(fn: any)
			screen = fn
		end,
	} :: any
end

return Engine
