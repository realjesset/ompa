--!strict
-- What a bot did, inside its messages: tool rows and their approval card, the folded run of steps, news of its
-- workers, and the questions only you can answer.
local kit = tern.kit
local parts = require("parts")
local history = require("history")
local md = require("md")

local cards = {}

local TOOL_ICONS: { [string]: string } = { read = "doc", edit = "pen", write = "pen", bash = "terminal", grep = "search", glob = "search",
	workers = "terminal", worker_start = "terminal", worker_read = "eye", worker_reply = "pen", worker_done = "check", ask = "help", task = "users",
	bots = "users", bot_create = "users", group_create = "users", browser = "eye", deliver = "files", folder_open = "files", space_setup = "box", space_move = "box",
	skill_read = "sparkle", skill_save = "sparkle", tool_save = "sparkle", my_tool = "wrench", learned_remove = "sparkle",
	routine_add = "clock", routine_list = "clock", routine_remove = "clock" }

-- Tool rows ---------------------------------------------------------------------------------------------------------

-- A path reads as folder, name and line; a command as its program and the rest.
local function target(row: any, t: any)
	local box = kit.el(row, "target", "span", { class = "bots-tool-target" })
	local text: string = t.target
	if t.targetKind == "path" then
		local dir, rest = string.match(text, "^(.*/)([^/]*)$")
		local name, line = string.match(rest or text, "^(.-)(:[%d%-:]+)$")
		kit.el(box, "dir", "span", { class = "dim", text = dir or "" })
		kit.el(box, "name", "span", { class = "strong", text = name or rest or text })
		kit.el(box, "line", "span", { class = "dim", text = line or "" })
	elseif t.targetKind == "text" then
		kit.el(box, "text", "span", { text = text })
	else
		local program, args = string.match(text, "^(%S+)(.*)$")
		kit.el(box, "cmd", "span", { class = "cmd", text = program or text })
		kit.el(box, "args", "span", { text = args or "" })
	end
end

local function took(ms: number): string
	if ms >= 60000 then
		return ms // 60000 .. "m " .. ms % 60000 // 1000 .. "s"
	end
	return if ms >= 1000 then string.format("%.1fs", ms / 1000) else ms .. "ms"
end

local function tool_head(parent: any, t: any): any
	local row = kit.el(parent, "head", "div", { class = "bots-tool-row" })
	parts.glyph(row, "ic", TOOL_ICONS[t.name] or "wrench")
	kit.el(row, "title", "span", { class = "bots-tool-title", text = t.title })
	target(row, t)
	return row
end

local function tool(S: any, parent: any, key: string, t: any, at: string)
	if t.status == "ask" then
		local card = kit.el(parent, key, "div", { class = "bots-ask", role = "group", ["aria-label"] = "Needs your approval" })
		local head = tool_head(card, t)
		parts.badge(head, "badge", "Needs your approval", "warning", true)
		if t.detail then
			-- All of it: the row above cuts long commands short.
			kit.el(card, "detail", "div", { class = "bots-ask-detail", text = t.detail })
		end
		local foot = kit.el(card, "foot", "div", { class = "bots-ask-foot" })
		parts.button(foot, "deny", "Deny", "quiet", function(ui)
			S.send(ui, "deny", at)
		end)
		parts.button(foot, "allow", if t.lasting then "Allow" else "Allow once", "accent", function(ui)
			S.cheer = S.model.sel
			S.send(ui, "allow", at)
		end, nil, if S.model.settings.enter then { "⏎" } else nil)
		return
	end
	local box = kit.el(parent, key, "div", { class = if t.status == "cancelled" then "bots-tool cancelled" else "bots-tool" })
	local row = tool_head(box, t)
	if t.approved == "once" and S.cheer == S.model.sel then
		kit.el(box, "sparks", "span", { class = "bots-sparks", ["aria-hidden"] = "true" })
	end
	local tail = kit.el(row, "tail", "span", { class = "bots-tool-tail" })
	if t.approved == "once" then
		kit.el(tail, "ok", "span", { text = if t.lasting then "Allowed" else "Allowed once" })
	elseif t.approved == "denied" then
		kit.el(tail, "no", "span", { class = "del", text = "Denied" })
	end
	if t.status == "running" then
		parts.spinner(tail, "spin", "Running")
	elseif t.status == "error" then
		kit.el(tail, "bad", "span", { class = "del", text = "Failed" })
	end
	if t.took and t.took >= 1000 then
		kit.el(tail, "took", "span", { class = "mono", text = took(t.took) })
	end
	if t.images then
		local tray = kit.el(box, "images", "div", { class = "bots-shots left" })
		for k, image in t.images do
			parts.thumb(kit.el(tray, "i" .. k, "div", { class = "bots-shot" }), "t", image, 96)
		end
	end
end

-- A message's steps. A long run is omp's work fold: a head that sums it up over the last few steps, and all of
-- them once asked for. A step that needs an answer always shows.
function cards.steps(S: any, body: any, L: any, i: number, m: any)
	local box = kit.el(body, "tools", "div", { class = "bots-tools" })
	local n = #m.tools
	local folds = history.folds(m)
	local open = L.open[i] == true
	if folds then
		local running, failed = false, 0
		for _, t in m.tools do
			running = running or t.status == "running" or t.status == "ask"
			failed += if t.status == "error" then 1 else 0
		end
		local head = kit.button(box, "fold", {
			class = if open then "bots-work open" else "bots-work", ["aria-expanded"] = if open then "true" else "false",
			on = { click = function(ui)
				history.unfold(L, i)
				S.redraw(ui)
			end },
		})
		parts.glyph(head, "chev", "chev")
		kit.el(head, "t", "span", {
			class = if running then "bots-shimmer" else nil,
			text = if running then "Working" elseif m.span then "Worked for " .. took(m.span) else "Worked",
		})
		kit.el(head, "n", "span", { class = "bots-work-n", text = "· " .. n + (m.skipped or 0) .. " steps" })
		if failed > 0 then
			kit.el(head, "bad", "span", { class = "del", text = failed .. " failed" })
		end
		kit.el(head, "all", "span", { class = "bots-work-all", text = if open then "Show less" else "Show all" })
	end
	for j, t in m.tools do
		if not folds or open or j > n - history.STEPS or t.status == "ask" then
			tool(S, box, "t" .. j, t, i .. "." .. j)
		end
	end
end

-- Work in other tabs ------------------------------------------------------------------------------------------------

local EVENT_ICONS: { [string]: string } = { news = "terminal", routine = "clock", resume = "repeat", note = "info" }

-- News of a worker, a routine, or ompa itself: one quiet line between the messages.
function cards.event(S: any, list: any, i: number, m: any, enter: string)
	local row = kit.el(list, "m" .. i, "div", { class = "bots-event " .. m.event .. enter })
	parts.glyph(row, "i", EVENT_ICONS[m.event])
	kit.el(row, "t", "span", { class = "bots-event-text", text = m.text })
	if m.pane then
		local pane = tostring(m.pane)
		parts.button(row, "open", "Open", "quiet sm", function(ui)
			S.send(ui, "jump", pane)
		end)
	end
	kit.el(row, "time", "span", { class = "bots-msg-time", text = m.time })
end

local MAIL_STATES: { [string]: string } = { failed = "no answer", unsent = "not delivered" }

-- What one bot said to another, or did for a group: a tag with both faces. A click unfolds the exchange.
function cards.mail(S: any, list: any, L: any, i: number, m: any, enter: string)
	local model = S.model
	local open = L.open[i] == true
	local box = kit.el(list, "m" .. i, "div", { class = "bots-mail " .. m.state .. (if open then " open" else "") .. enter })
	local line = kit.el(box, "line", "div", { class = "bots-mail-line" })
	local tag = kit.button(line, "tag", { class = "bots-mail-tag", ["aria-expanded"] = if open then "true" else "false",
		title = if open then "Fold" else "Show what was said",
		on = { click = function(ui)
			history.unfold(L, i)
			S.redraw(ui)
		end } })
	local faces = kit.el(tag, "faces", "span", { class = "bots-mail-faces" })
	if not m.group then
		parts.avatar(faces, "a", m.a, "xs")
	end
	parts.avatar(faces, "b", m.b, "xs")
	if m.group then
		parts.who(tag, "who", m.b)
		kit.el(tag, "did", "span", { text = "worked in" })
		kit.el(tag, "room", "span", { class = "strong", text = m.a })
	elseif m.answer then
		parts.who(tag, "who", m.b)
		kit.el(tag, "did", "span", { text = "answered" })
		parts.who(tag, "whom", m.a)
	else
		parts.who(tag, "who", m.a)
		kit.el(tag, "did", "span", { text = "messaged" })
		parts.who(tag, "whom", m.b)
	end
	if m.state == "done" then
		parts.glyph(tag, "ok", "check", "bots-ico bots-mail-ok")
	elseif MAIL_STATES[m.state] then
		kit.el(tag, "state", "span", { class = "bots-mail-state", text = "· " .. MAIL_STATES[m.state] })
	end
	parts.glyph(tag, "chev", "chev", "bots-ico bots-mail-chev")
	kit.el(line, "time", "span", { class = "bots-msg-time", text = m.time })

	local steps = m.tools or {}
	if not open then
		for j, t in steps do
			if t.status == "ask" then
				tool(S, box, "t" .. j, t, i .. "." .. j)
			end
		end
		return
	end
	local card = kit.el(box, "card", "div", { class = "bots-mail-card" })
	local function said(key: string, name: string, text: string)
		local part = kit.el(card, key, "div", { class = "bots-mail-part" })
		parts.avatar(part, "av", name, "xs")
		local body = kit.el(part, "body", "div", { class = "bots-mail-body" })
		parts.who(body, "who", name)
		if text ~= "" then
			md.render(S, kit.el(body, "text", "div", { class = "bots-prose" }), text)
		else
			kit.el(body, "none", "div", { class = "dim", text = "Said nothing" })
		end
	end
	if m.answer then
		said("answer", m.b, m.text)
	else
		said("ask", m.a, m.ask)
	end
	if #steps > 0 then
		local list_of = kit.el(card, "tools", "div", { class = "bots-tools" })
		for j, t in steps do
			tool(S, list_of, "t" .. j, t, i .. "." .. j)
		end
	end
	local other = if m.group then m.room elseif m.aid == model.sel then m.bid else m.aid
	if other and model.bots[other] then
		parts.button(kit.el(card, "foot", "div", { class = "bots-mail-foot" }), "open", "Open " .. model.bots[other].name, "quiet sm", function(ui)
			S.send(ui, "open", other)
		end)
	end
end

local ANSWER_KEYS = table.freeze({ enter = "answer" })

-- A question only you can answer: with a button, by ticking several and sending them, or in your own words.
function cards.question(S: any, body: any, L: any, i: number, q: any)
	local card = kit.el(body, "q", "div", { class = "bots-q", role = "group", ["aria-label"] = "Question" })
	local head = kit.el(card, "head", "div", { class = "bots-q-head" })
	parts.glyph(head, "i", if q.secret then "key" else "help")
	kit.el(head, "topic", "span", { class = "bots-q-topic", text = if q.secret then "Needs a secret" else "Question" })
	if q.part then
		kit.el(head, "part", "span", { class = "bots-q-part", text = q.part })
	end
	kit.el(card, "text", "div", { class = "bots-q-text", text = q.text })
	if q.why ~= "" then
		kit.el(card, "why", "div", { class = "bots-q-why", text = q.why })
	end
	-- What is typed and ticked stays here until it is sent, also when another bot's chat is opened in between.
	local id = S.model.sel .. "\n" .. q.id
	local picks = S.picks[id]
	if q.multi and not picks then
		picks = {}
		for _, k in q.picked do
			picks[k] = true
		end
		S.picks[id] = picks
	end
	local function send(ui: any, chosen: string, words: string)
		S.answers[id], S.picks[id] = nil, nil
		S.send(ui, "reply", q.id .. "\n" .. chosen .. "\n" .. words)
	end
	local function answer(ui: any)
		local words = S.answers[id] or q.initial
		local chosen = {}
		for k in q.options do
			if q.multi and picks[k] then
				table.insert(chosen, tostring(k))
			end
		end
		if #chosen > 0 or string.find(words, "%S") then
			send(ui, table.concat(chosen, ","), words)
		end
	end
	if #q.options > 0 then
		local opts = kit.el(card, "opts", "div", { class = "bots-q-opts", role = if q.multi then "group" else nil })
		for k, option in q.options do
			local on = q.multi and picks[k] == true
			local best = option == q.recommend
			local b = kit.button(opts, "o" .. k, {
				class = "btn bots-btn bots-q-opt" .. (if best then " accent" elseif on then " on" else ""),
				role = if q.multi then "checkbox" else nil, ["aria-checked"] = if not q.multi then nil elseif on then "true" else "false",
				on = { click = function(ui)
					if q.multi then
						picks[k] = if picks[k] then nil else true
						history.restyle(L, i)
						S.redraw(ui)
					else
						send(ui, tostring(k), "")
					end
				end },
			}, if on then "check" else nil, option, parts.LOOK)
			if best then
				kit.el(b, "best", "span", { class = "bots-q-best", text = "Suggested" })
			end
		end
	end
	local say = kit.el(card, "say", "div", { class = "bots-q-say" })
	if q.words then
		kit.field(say, "answer", {
			class = "bots-input", type = if q.secret then "password" else nil, value = S.answers[id] or q.initial,
			placeholder = q.placeholder or (if #q.options > 0 then "Or in your own words" elseif q.number then "A number" else "Your answer"),
			["aria-label"] = "Your answer", keys = ANSWER_KEYS,
			on = {
				input = function(_ui, ev)
					S.answers[id] = ev.value
				end,
				shortcut = function(ui, ev)
					if ev.value == "answer" then
						answer(ui)
					end
				end,
			},
		})
	else
		kit.el(say, "gap", "span", { class = "bots-grow" })
	end
	parts.button(say, "skip", "Skip", "quiet", function(ui)
		send(ui, "", "")
	end)
	if q.words or q.multi then
		parts.button(say, "send", "Answer", if #q.options > 0 and not q.multi then "" else "accent", answer, nil, if q.words then { "⏎" } else nil)
	end
end

return cards
