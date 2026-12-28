--!strict
-- The line to ompa's engine, the omp process that owns the bots: one JSON object a line each way (the omp half's
-- src/engine/protocol.ts). bin/engine.sh puts that half into omp when it is missing, starts the engine when none runs,
-- and then is the line. When it drops, it is made again after a pause that grows.
local tern = require("tern")

local engine = {}

local PROTOCOL = 3
local FIRST_MS, MOST_MS = 300, 30000
local STEADY_S = 20 -- a line this old that drops is a new trouble: the pause starts small again
local PIECE = 16 * 1024 * 1024 -- Tern hands over a longer line in pieces of this size
local UPDATE = "tern plugin install github.com/realjesset/ompa/plugin --force"
local AWAY = "The bots are starting again. Try once more in a moment."

export type Hooks = {
	up: (hello: any) -> (),
	down: () -> (), -- it dropped, and is being made again
	failed: (why: string) -> (), -- it can't be made; engine.connect tries again
	doing: (what: string) -> (), -- what takes so long
	news: (news: any) -> (),
}
type Done = (result: any, err: string?) -> ()
type Keep = "once" | "always"
type Asked = { op: string, params: any, done: Done?, keep: Keep? }

engine.version = string.match(tern.fs.read("plugin.toml"), '\nversion = "([^"]+)"') or "0"

local hooks: Hooks
local child: any = nil
local up = false
local since = 0
local pause = FIRST_MS
local timer: any = nil
local made = 0
local waiting: { [number]: Asked } = {}
local later: { Asked } = {} -- asked to be kept until there is a line
local replaced = false -- an older engine was already sent away

local function write(asked: Asked)
	made += 1
	waiting[made] = asked
	child:write(tern.json.encode({ id = made, op = asked.op, params = asked.params }) .. "\n")
end

-- Asks the engine. `done` gets the result, or nil and why not. With `keep` it waits for a line when there is none;
-- "always" also asks again when the line drops before the answer, so the engine may hear it twice.
function engine.ask(op: string, params: any, done: Done?, keep: Keep?)
	local asked: Asked = { op = op, params = params, done = done, keep = keep }
	if up then
		write(asked)
	elseif asked.keep then
		table.insert(later, asked)
	elseif done then
		done(nil, AWAY)
	end
end

function engine.up(): boolean
	return up
end

-- Whether version `a` comes before `b`.
local function older(a: string, b: string): boolean
	local x, y = {}, {}
	for n in string.gmatch(a, "%d+") do
		table.insert(x, tonumber(n))
	end
	for n in string.gmatch(b, "%d+") do
		table.insert(y, tonumber(n))
	end
	for k = 1, 3 do
		local m, n = x[k] or 0, y[k] or 0
		if m ~= n then
			return m < n
		end
	end
	return false
end

local function drop()
	if child then
		local old = child
		child = nil
		old:kill()
	end
end

local function lost()
	local open = waiting
	waiting, up = {}, false
	for _, asked in open do
		if asked.keep == "always" then
			table.insert(later, asked)
		elseif asked.done then
			asked.done(nil, "The bots' engine went away before it answered.")
		end
	end
end

local function greet()
	write({ op = "hello", params = { protocol = PROTOCOL, build = "" }, done = function(hello, err)
		if not hello then
			if err and child then
				tern.log.warn("ompa: the engine did not say hello: " .. err)
			end
			return
		end
		local build = string.match(hello.build, "^[^+]*") or "0"
		if hello.protocol > PROTOCOL then
			drop()
			hooks.failed("Your bots run on a newer ompa than this one. Update it here, in any terminal:\n\n" .. UPDATE)
			return
		elseif hello.protocol < PROTOCOL or older(build, engine.version) then
			if not replaced then
				-- Bots at work are saved and go on in the new engine. Its end closes this line, which is then made again.
				replaced, pause = true, FIRST_MS
				write({ op = "quit", params = {} })
				return
			elseif hello.protocol < PROTOCOL then
				drop()
				hooks.failed("Your bots run on an older ompa. Update it in omp, in any terminal:\n\nomp plugin install github:realjesset/ompa")
				return
			end
		end
		replaced, up, since = false, true, os.time()
		hooks.up(hello)
		local kept = later
		later = {}
		for _, asked in kept do
			write(asked)
		end
	end })
end

local function why(status: number, errors: { string }): string?
	local said = table.concat(errors, "\n")
	if status == 127 then
		return "omp isn't installed on this computer, and the bots run on it.\n\n1. Install it: curl -fsSL https://omp.sh/install | sh\n2. Run omp in a terminal once and sign in\n3. Come back and try again"
	elseif status == 2 then
		return "ompa could not be put into omp.\n\n" .. said
	elseif status == 3 then
		return "The bots could not start. Run omp in a terminal once and sign in to a model, then try again." .. (if said == "" then "" else "\n\n" .. said)
	end
	return nil
end

function engine.connect()
	if timer then
		timer:cancel()
		timer = nil
	end
	if child then
		return
	end
	local errors: { string } = {} -- the end of stderr
	local part = ""
	local mine: any
	mine = tern.process.spawn({ "/bin/sh", tern.plugin.dir .. "/bin/run.sh", "/bin/sh", tern.plugin.dir .. "/bin/engine.sh" }, {
		stdout = function(line)
			if child ~= mine then
				return
			elseif #line == PIECE then
				part ..= line
				return
			elseif part ~= "" then
				line, part = part .. line, ""
			end
			local ok, message = pcall(tern.json.decode, line)
			if not ok or type(message) ~= "table" then
				tern.log.warn("ompa: the engine said something odd: " .. string.sub(line, 1, 200))
			elseif message.ev then
				if up then
					hooks.news(message)
				end
			else
				local asked = waiting[message.id]
				waiting[message.id] = nil
				if asked and asked.done then
					asked.done(if message.ok then (if message.result == nil then true else message.result) else nil, if message.ok then nil else message.error)
				end
			end
		end,
		stderr = function(line)
			if line == "ompa: installing" then
				hooks.doing("Putting ompa into omp. This takes a moment, and only the first time.")
			elseif string.find(line, "%S") then
				table.insert(errors, line)
				if #errors > 12 then
					table.remove(errors, 1)
				end
			end
		end,
		exit = function(r)
			if child ~= mine then
				return
			end
			child = nil
			lost()
			local reason = why(r.status, errors)
			if reason then
				hooks.failed(reason)
				return
			end
			if since > 0 and os.time() - since > STEADY_S then
				pause = FIRST_MS
			end
			since = 0
			hooks.down()
			timer = tern.timer(pause, function()
				timer = nil
				engine.connect()
			end)
			pause = math.min(MOST_MS, pause * 2)
		end,
	})
	child = mine
	greet()
end

function engine.start(h: Hooks)
	hooks = h
	engine.connect()
end

-- The engine goes on without this line.
function engine.stop()
	if timer then
		timer:cancel()
		timer = nil
	end
	drop()
end

return engine
