--!strict
-- Runs inside a place on Roblox, where tools/publish.mjs sends it. Makes the scripts and remotes
-- the same as in Git and publishes the place. Everything else, such as the map, stays untouched.
-- Returns what it had to change, and publishes nothing when that is nothing.
type Node = {
	name: string,
	class: string,
	source: string?,
	context: string?,
	disabled: boolean?,
	children: { Node },
}

return function(containers: { any }): { string }
	local http = game:GetService("HttpService")
	local assets = game:GetService("AssetService")
	local shelf = game:GetService("ServerScriptService")
	-- What the last run left here. Without published it did not reach the players.
	local last: any = http:JSONDecode(shelf:GetAttribute("Published") or "{}")
	local roots: { string }, owned: { [string]: boolean } = {}, {}
	local changes: { string }, work: { () -> () } = {}, {}

	local function plan(change: string, step: () -> ())
		table.insert(changes, change)
		table.insert(work, step)
	end

	local function remove(item: any, path: string)
		plan("removed " .. path, function()
			item:Destroy()
		end)
	end

	local function differs(item: any, node: Node): boolean
		return (node.source ~= nil and item.Source ~= node.source)
			or (node.context ~= nil and item.RunContext.Name ~= node.context)
			or (node.disabled ~= nil and item.Disabled ~= node.disabled)
	end

	local function fill(item: any, node: Node)
		if node.context then
			item.RunContext = (Enum.RunContext :: any)[node.context]
		end
		if node.disabled ~= nil then
			item.Disabled = node.disabled
		end
		if node.source then
			item.Source = node.source
		end
	end

	local function create(node: Node, parent: any)
		local item: any = Instance.new(node.class :: any)
		item.Name = node.name
		fill(item, node)
		for _, child in node.children do
			create(child, item)
		end
		item.Parent = parent
	end

	-- Makes the one thing with this name in parent look like node.
	local function match(node: Node, parent: any, path: string)
		local item: any
		for _, other in parent:GetChildren() do
			if other.Name ~= node.name then
				continue
			elseif not item and other.ClassName == node.class then
				item = other
			else
				remove(other, path)
			end
		end
		if not item then
			plan("created " .. path, function()
				create(node, parent)
			end)
			return
		end
		if differs(item, node) then
			plan("changed " .. path, function()
				fill(item, node)
			end)
		end
		local known: { [string]: boolean } = {}
		for _, child in node.children do
			known[child.name] = true
			match(child, item, path .. "." .. child.name)
		end
		for _, other in item:GetChildren() do
			if not known[other.Name] then
				remove(other, path .. "." .. other.Name)
			end
		end
	end

	for _, container in containers do
		local parent: any = game:GetService(container.path[1])
		if container.path[2] then
			parent = parent:FindFirstChildOfClass(container.path[2])
		end
		for _, node in container.items do
			local path = table.concat(container.path, ".") .. "." .. node.name
			match(node, parent, path)
			owned[path] = true
			table.insert(roots, path)
		end
	end
	-- What an earlier version of main brought here and this one no longer has.
	for _, path in last.roots or {} do
		if not owned[path] then
			local item: any = game
			for _, name in string.split(path, ".") do
				item = item and item:FindFirstChild(name)
			end
			if item then
				remove(item, path)
			end
		end
	end

	if #work == 0 and last.published then
		return changes
	end
	-- What was edited in Studio stays in the version history.
	assets:SavePlaceAsync({ SaveWithoutPublish = true })
	for _, step in work do
		step()
	end
	local function note(published: boolean)
		shelf:SetAttribute("Published", http:JSONEncode({ published = published, roots = roots }))
	end
	note(true)
	local ok, problem = pcall(function()
		assets:SavePlaceAsync({ SaveWithoutPublish = false })
	end)
	if not ok then
		note(false)
		error(problem, 0)
	end
	return if #changes > 0 then changes else { "published again" }
end
