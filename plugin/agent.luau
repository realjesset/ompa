--!strict
-- A bot's omp process: `omp --mode rpc`, one JSON object a line each way (omp's rpc.md).
-- Runs on the user's default omp profile, so on its sign-ins and models. This module knows omp's frames;
-- host.luau knows the chat. Nothing starts until the first message is sent.
local tern = require("tern")

local agent = {}

local HOME = tern.getenv("HOME") or "/"
local MAIN_TERN = tern.plugin.dir .. "/bin/main-tern"
local MESSENGER = HOME .. "/.omp/agent/skills/herdr-message/scripts/herdr-msg.ts"
local OWN_TOOLS = "todo,web_search" -- what omp itself brings to a bot in a space of its own; the rest is place.luau's
local TOOLS = "read,grep,glob,bash,edit,write,todo,web_search"
local LOOK_TOOLS = "read,grep,glob,todo,web_search"
local EVENTS = { "agent_start", "agent_end", "message_start", "message_update", "message_end", "tool_execution_start", "tool_execution_end" }

local LAUNCH = tern.plugin.dir .. "/bin/run.sh"

-- Commands that only look. An `allow` rule never covers a line with `;`, `&&`, a pipe, a redirect or an expansion.
local LOOK = {
	-- No further than omp's own `read` reaches: how a bot checks what a worker says it did.
	"ls", "ls *", "cat *", "head *", "tail *", "wc *",
	"hc ls", "hc ls *", "hc read *", "hc get *", "hc wait *", "hc machine ls",
	"tern ls", "tern ls *", "tern inspect", "tern inspect *", "tern capture *", "tern process *", "tern wait *",
	MAIN_TERN .. " ls", MAIN_TERN .. " ls *", MAIN_TERN .. " inspect", MAIN_TERN .. " capture *", MAIN_TERN .. " process *",
	"bun " .. MESSENGER .. " ls", "bun " .. MESSENGER .. " read *", "bun " .. MESSENGER .. " wait *",
}

-- omp's words for how a sub-agent is doing.
local HELPER_STATES: { [string]: "working" | "done" | "failed" } = {
	started = "working", pending = "working", running = "working", completed = "done", failed = "failed", aborted = "failed",
}

export type Options = {
	soul: string,
	session: string, -- omp's id for the bot's one conversation: it goes on where the last process left it
	model: string?, -- nil is omp's default
	effort: string,
	access: string,
	mode: "tabs" | "inside",
	tools: { any }, -- host tools: omp offers them, `hooks.call` runs them
	approval: { [string]: string },
	window: string, -- the window `tern` commands mean
	team: string, -- where it works, what is learned and the other bots, for its instructions
	own: boolean, -- it works in a space of its own: omp gets no way to reach the Mac
	container: boolean, -- even web searches use the browser inside the container
}

export type Helper = { id: string, title: string, state: "working" | "done" | "failed", doing: string? }

export type Hooks = {
	busy: (working: boolean) -> (),
	rested: () -> (), -- it is done with every message it was given, and nothing in it will wake it
	message: () -> (), -- a new reply begins
	text: (delta: string) -> (),
	ended: (text: string, err: string?) -> (), -- the reply is whole
	tool: (id: string, name: string, args: any) -> (),
	tool_done: (id: string, failed: boolean) -> (),
	ask: (request: string, tool: string?, title: string) -> (),
	ask_gone: (request: string) -> (),
	context: (fraction: number) -> (),
	model: (selector: string) -> (), -- the one omp runs
	call: (request: string, name: string, args: any, cx: any) -> (), -- one of `tools`; answer with self.result
	call_gone: (request: string) -> (),
	helper: (h: Helper) -> (), -- one of omp's own sub-agents
	failed: (what: string) -> (),
	stopped: (why: string?) -> (), -- it ended by itself; without `why`, omp isn't installed
}

-- omp reads its settings overlay as YAML, and JSON is YAML.
local function overlay(access: string, approval: { [string]: string }): string
	local patterns = tern.json.array()
	if access == "Ask before writes" then
		for _, match in LOOK do
			table.insert(patterns, { match = match, approval = "allow" })
		end
	end
	return tern.json.encode({
		tools = { approvalMode = "always-ask", approval = approval },
		bash = { patterns = patterns },
		includeWorkspaceTree = false,
	})
end

-- The label that approves this one call, never one that remembers.
local function approve_label(options: { string }): string?
	for _, label in options do
		if label == "Approve" or label == "Approve Once" then
			return label
		end
	end
	return nil
end

local function text_of(message: any): string
	local out = {}
	for _, block in message.content or {} do
		if block.type == "text" then
			table.insert(out, block.text)
		end
	end
	return table.concat(out, "\n\n")
end

function agent.start(id: string, opts: Options, hooks: Hooks): any
	local dir = tern.plugin.data .. "/agents/" .. id
	tern.fs.mkdir(dir .. "/sessions")
	tern.fs.write(dir .. "/omp.json", overlay(opts.access, opts.approval))
	local guide = tern.fs.read("guide.md")
	guide = string.gsub(guide, if opts.own then "{mac}.-{/mac}" else "{own}.-{/own}", "")
	guide = string.gsub(guide, "{/?%a+}", function(mark)
		return if mark == "{main_tern}" then nil else ""
	end)
	if not opts.own and not tern.fs.exists(MESSENGER) then
		-- No Herdr on this machine: its chapter would name commands that are not there.
		guide = string.gsub(guide, "## Herdr.-\n(## )", "%1")
	end
	-- A function, so a `%` in the path is not read as a capture.
	guide = string.gsub(guide, "{main_tern}", function()
		return MAIN_TERN
	end)
	tern.fs.write(dir .. "/prompt.md", opts.soul .. "\n\n" .. guide .. "\n\n" .. opts.team)
	local tools = if opts.container then "todo" elseif opts.own then OWN_TOOLS elseif opts.access == "Read only" then LOOK_TOOLS elseif opts.mode == "inside" then TOOLS .. ",task" else TOOLS

	local self: any = { alive = true }
	local child: any
	local asks: { [string]: string } = {} -- [request] = the label that approves it
	local errors = "" -- the end of stderr
	local sent = 0
	local titles: { [string]: string } = {} -- [sub-agent] = its title: not every frame names it
	local open: { [string]: boolean } = {} -- [command id] = a prompt whose turn is not over
	local settled = true

	local function write(frame: any)
		if self.alive then
			child:write(tern.json.encode(frame) .. "\n")
		end
	end
	local function command(frame: any): string
		sent += 1
		frame.id = "c" .. sent
		write(frame)
		return frame.id
	end
	-- After anything that may have been the last of its work.
	local function check()
		if settled and next(open) == nil then
			hooks.rested()
		end
	end
	local function respond(request: string, answer: any)
		answer.type, answer.id = "extension_ui_response", request
		write(answer)
	end
	local function helper(key: string, title: string?, status: string, doing: string?)
		local name = title or titles[key] or key
		titles[key] = name
		hooks.helper({ id = key, title = name, state = HELPER_STATES[status], doing = doing })
	end

	local on: { [string]: (f: any, cx: any) -> () } = {
		agent_start = function()
			settled = false
			hooks.busy(true)
		end,
		agent_end = function(f)
			if f.yielded ~= false then
				hooks.busy(false)
			end
		end,
		message_start = function(f)
			if f.message.role == "assistant" then
				hooks.message()
			end
		end,
		message_update = function(f)
			local ev = f.assistantMessageEvent
			if ev and ev.type == "text_delta" then
				hooks.text(ev.delta)
			end
		end,
		message_end = function(f)
			local m = f.message
			if m.role == "assistant" then
				hooks.ended(text_of(m), if m.stopReason == "error" then m.errorMessage or "The model request failed." else nil)
			end
		end,
		tool_execution_start = function(f)
			hooks.tool(f.toolCallId, f.toolName, f.args or {})
		end,
		tool_execution_end = function(f)
			hooks.tool_done(f.toolCallId, f.isError == true)
		end,
		prompt_result = function(f)
			open[f.id or ""] = nil
			if f.sessionSettled then
				settled = true
				hooks.busy(false)
			end
			if f.status == "error" and not f.agentInvoked then
				hooks.failed(f.error and f.error.message or "The message failed.")
			end
			command({ type = "get_state" })
			check()
		end,
		session_settled = function()
			settled = true
			hooks.busy(false)
			check()
		end,
		response = function(f)
			if f.command == "prompt" and (not f.success or (f.data and f.data.agentInvoked == false)) then
				open[f.id or ""] = nil -- over before it reached the model: no prompt_result follows
				if not f.success then
					hooks.failed(tostring(f.error))
				end
				check()
			elseif not f.success then
				hooks.failed(f.command .. ": " .. tostring(f.error))
			elseif f.command == "get_state" then
				if f.data.contextUsage and f.data.contextUsage.percent then
					hooks.context(f.data.contextUsage.percent / 100)
				end
				if f.data.model then
					hooks.model(f.data.model.provider .. "/" .. f.data.model.id)
				end
			end
		end,
		host_tool_call = function(f, cx)
			hooks.call(f.id, f.toolName, f.arguments, cx)
		end,
		host_tool_cancel = function(f)
			hooks.call_gone(f.targetId)
		end,
		subagent_lifecycle = function(f)
			helper(f.payload.id, f.payload.description, f.payload.status)
		end,
		subagent_progress = function(f)
			local p = f.payload.progress
			helper(p.id, p.description, p.status, p.stage or p.lastIntent or p.currentTool)
		end,
		extension_ui_request = function(f)
			if f.method == "select" and f.approval then
				local label = approve_label(f.options)
				if label then
					asks[f.id] = label
					hooks.ask(f.id, f.parentToolCallId or f.toolCallId, f.title or "")
					return
				end
			elseif f.method == "cancel" then
				if asks[f.targetId] then
					asks[f.targetId] = nil
					hooks.ask_gone(f.targetId)
				end
				return
			end
			-- No screen here for any other dialog, and an unanswered one would hang the bot.
			if f.method == "select" or f.method == "confirm" or f.method == "input" or f.method == "editor" or f.method == "form" or f.method == "ask" then
				respond(f.id, { cancelled = true })
			end
		end,
	}

	local argv = {
		"/bin/sh", LAUNCH,
		-- omp takes settings and hooks from the folder it starts in, so that is never one a bot writes to.
		"omp", "--mode", "rpc", "--cwd", if opts.own then dir else HOME, "--allow-home",
		"--config", dir .. "/omp.json", "--approval-mode", "always-ask", "--tools", tools,
		"--no-extensions", "--session-dir", dir .. "/sessions", "--session-id", opts.session,
		"--append-system-prompt", dir .. "/prompt.md", "--thinking", opts.effort,
	}
	if opts.own then
		table.insert(argv, "--no-tools") -- nothing but `--tools`: no MCP servers or tools of the user's
	end
	if opts.model then
		table.insert(argv, "--model")
		table.insert(argv, opts.model)
	end
	child = tern.process.spawn(argv, {
		cwd = HOME,
		env = { TERN_WINDOW_KEY = opts.window },
		stdout = function(line, cx)
			local ok, frame = pcall(tern.json.decode, line)
			local handler = ok and type(frame) == "table" and on[frame.type]
			if handler and not self.stopping then
				handler(frame, cx)
			end
		end,
		stderr = function(line)
			errors = string.sub(errors .. line .. "\n", -1500)
		end,
		exit = function(r)
			self.alive = false
			if not self.stopping then
				hooks.stopped(if r.status == 127 then nil else "omp ended (status " .. r.status .. ").\n" .. errors)
			end
		end,
	})
	command({ type = "set_event_filter", events = EVENTS, messageUpdates = "delta" })
	command({ type = "set_host_tools", tools = opts.tools })
	if opts.mode == "inside" then
		command({ type = "set_subagent_subscription", level = "progress" })
	end

	-- `images`: omp's ImageContent items.
	function self.prompt(text: string, images: { any }?)
		open[command({ type = "prompt", message = text, images = images, streamingBehavior = "steer" })] = true
	end
	function self.abort()
		command({ type = "abort" })
	end
	function self.model(selector: string, level: string)
		local provider, model_id = string.match(selector, "^([^/]+)/(.+)$")
		command({ type = "set_model", provider = provider, modelId = model_id, thinkingLevel = level })
	end
	function self.effort(level: string)
		command({ type = "set_thinking_level", level = level })
	end
	function self.answer(request: string, allowed: boolean)
		local label = asks[request]
		if label then
			asks[request] = nil
			respond(request, { value = if allowed then label else "Deny" })
		end
	end
	-- Answers a `hooks.call`.
	function self.result(request: string, text: string, failed: boolean?, image: any?)
		local content = { { type = "text", text = text } :: any }
		if image then
			table.insert(content, image)
		end
		write({ type = "host_tool_result", id = request, result = { content = content }, isError = failed })
	end
	-- Ends it for good: no hook is called any more.
	function self.stop()
		self.stopping = true
		if self.alive then
			child:close_stdin()
			child:kill()
		end
	end
	return self
end

-- Deletes what omp keeps of the conversation `session`; without one, everything of the bot's.
function agent.forget(id: string, session: string?)
	local dir = tern.plugin.data .. "/agents/" .. id
	if not session then
		if tern.fs.exists(dir) then
			tern.fs.remove(dir)
		end
		return
	end
	local sessions = dir .. "/sessions"
	for _, name in if tern.fs.exists(sessions) then tern.fs.list(sessions) else {} do
		if string.find(name, session, 1, true) then
			tern.fs.remove(sessions .. "/" .. name)
		end
	end
end

return agent
