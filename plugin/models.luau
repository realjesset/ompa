--!strict
-- The models a bot can use: whatever this machine's omp offers. Asking omp takes about a second, so the list is kept
-- and asked for again when a model is about to be chosen, at most every few minutes.
local tern = require("tern")

local models = {}

-- `id` is omp's selector; `key` the same as a node key.
export type Model = { id: string, key: string, label: string, short: string, provider: string, icon: string }
export type Catalog = { models: { Model }, providers: { { id: string, label: string, icon: string } }, default: string?, effort: string? }

models.catalog = (tern.kv.get("models") or { models = {}, providers = {} }) :: Catalog

local BRANDS = { { "claude", "provider-anthropic" }, { "gpt", "provider-openai" }, { "codex", "provider-openai" }, { "gemini", "provider-google" } }

local function icon_of(id: string): string
	local lower = string.lower(id)
	for _, brand in BRANDS do
		if string.find(lower, brand[1], 1, true) then
			return brand[2]
		end
	end
	return "sparkle"
end

local function key_of(id: string): string
	return (string.gsub(id, "[^%w]", "-"))
end

local function short_of(label: string): string
	return (string.gsub(label, "^Claude ", ""))
end

local function capitalized(id: string): string
	return (string.gsub(string.gsub(id, "[-_]", " "), "%f[%a]%a", string.upper))
end

-- One entry of `omp models --json`. A provider that fronts several services names the model "Label · Service" and its
-- id "service/model": each service is a group of its own.
local function entry(m: any): (Model, string)
	local label, service = string.match(m.name or m.id, "^(.-) · (.+)$")
	label = label or m.name or m.id
	local part = string.match(m.id, "^([^/]+)/")
	local group = if part then m.provider .. "/" .. part else m.provider
	local title = if service then string.gsub(service, "%s*%b()", "") else capitalized(if part then part else m.provider)
	return { id = m.selector, key = key_of(m.selector), label = label, short = short_of(label), provider = key_of(group), icon = icon_of(m.id) }, title
end

local function version(label: string): number
	return tonumber(string.match(label, "%d+%.?%d*")) or 0
end

-- The catalog in the order it is shown: the default model's group first, the newest models of a group first.
local function build(list: { any }, default: string?): Catalog
	local groups: { [string]: { Model } } = {}
	local providers: { { id: string, label: string, icon: string } } = {}
	local seen: { [string]: boolean } = {}
	local first: string? = nil
	for _, m in list do
		if m.kind == "chat" then
			local model, title = entry(m)
			-- A model's dated twin has the same name.
			local name = model.provider .. "\n" .. model.label
			if not seen[name] or model.id == default then
				seen[name] = true
				if not groups[model.provider] then
					groups[model.provider] = {}
					table.insert(providers, { id = model.provider, label = title, icon = model.icon })
				end
				table.insert(groups[model.provider], model)
				if model.id == default then
					first = model.provider
				end
			end
		end
	end
	local place: { [string]: number } = {}
	for k, p in providers do
		place[p.id] = if p.id == first then 0 else k
	end
	table.sort(providers, function(a, b)
		return place[a.id] < place[b.id]
	end)
	local out: { Model } = {}
	for _, p in providers do
		local group = groups[p.id]
		table.sort(group, function(a, b)
			local va, vb = version(a.label), version(b.label)
			return if va == vb then a.label < b.label else va > vb
		end)
		table.move(group, 1, #group, #out + 1, out)
	end
	return { models = out, providers = providers, default = default }
end

-- A model by omp's selector, also one omp no longer lists. nil is omp's own default.
function models.find(id: string?): Model
	for _, m in models.catalog.models do
		if m.id == id then
			return m
		end
	end
	if not id then
		return { id = "", key = "default", label = "omp's default model", short = "Default model", provider = "", icon = "sparkle" }
	end
	local name = capitalized((string.gsub(string.match(id, "([^/]+)$") or id, "(%d)%-(%d)", "%1.%2")))
	return { id = id, key = key_of(id), label = name, short = short_of(name), provider = "", icon = icon_of(id) }
end

local FRESH_S = 600
local asked: number? = nil
-- Asks omp, unless it just answered. `done` runs when there is a new list.
function models.refresh(done: () -> ())
	if asked and os.time() - asked < FRESH_S then
		return
	end
	asked = os.time()
	local launch = tern.plugin.dir .. "/bin/run.sh"
	-- All at once: each is an omp that takes most of a second to start.
	local roles: any, listing: any, thinking: any = nil, nil, nil
	local function finish()
		if not roles or not listing or not thinking then
			return
		end
		local ok, answer = pcall(tern.json.decode, roles.stdout)
		local default = if ok and type(answer) == "table" and type(answer.value) == "table" then answer.value.default else nil
		-- "provider/model:level" names a thinking level too.
		local level = if type(default) == "string" then string.match(default, ":(%a+)$") else nil
		if not level then
			local known, setting = pcall(tern.json.decode, thinking.stdout)
			level = if known and type(setting) == "table" and type(setting.value) == "string" then setting.value else nil
		end
		default = if type(default) == "string" then string.gsub(default, ":%a+$", "") else nil
		local fine, listed = pcall(tern.json.decode, listing.stdout)
		if fine and type(listed) == "table" and type(listed.models) == "table" and #listed.models > 0 then
			models.catalog = build(listed.models, default)
			models.catalog.effort = level
			tern.kv.set("models", models.catalog)
			done()
		else
			asked = nil
			tern.log.warn("omp listed no models: status " .. listing.status .. " " .. string.sub(listing.stderr, -300))
		end
	end
	tern.process.run({ "/bin/sh", launch, "omp", "config", "get", "modelRoles", "--json" }, { timeout_ms = 30000 }, function(r)
		roles = r
		finish()
	end)
	tern.process.run({ "/bin/sh", launch, "omp", "config", "get", "defaultThinkingLevel", "--json" }, { timeout_ms = 30000 }, function(r)
		thinking = r
		finish()
	end)
	tern.process.run({ "/bin/sh", launch, "omp", "models", "--json" }, { timeout_ms = 60000 }, function(r)
		listing = r
		finish()
	end)
end

return models
