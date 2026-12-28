--!strict
-- The chat tab: the transcript, its marks, and the welcome of an empty bot.
local kit = tern.kit
local parts = require("parts")
local md = require("md")
local history = require("history")
local cards = require("cards")

local chat = {}

-- Node keys other modules focus or anchor to (see panel.luau's tree).
-- Each bot has its own message field: Tern skips a field write that repeats the last one it was sent, so one
-- shared field would keep the last bot's draft whenever the next bot's happened to equal that write.
function chat.draft(sel: string): string
	return kit.key({ prefix = "bots/main/dock/composer/" }, "draft-" .. sel) -- keyed in the card, see composer.luau
end

-- Each bot's transcript is its own scroller, so each keeps its own place.
function chat.log(sel: string): string
	return kit.key({ prefix = "bots/main/view/" }, "log-" .. sel)
end
chat.COMPOSER = "bots/main/dock/composer"
chat.SEARCH = "bots/models/main/find/q"

-- The transcript ----------------------------------------------------------------------------------------------------

local function message(S: any, L: any, list: any, i: number, m: any, before: any, fresh: boolean)
	local model = S.model
	local bot = model.bots[model.sel]
	local mine = m.from == "you"
	-- An event line ends the run of messages before it: what follows names its author again.
	local continued = before ~= nil and not before.event and before.from == m.from and before.time == m.time
	local enter = if fresh then " new" else ""
	if m.event == "mail" then
		cards.mail(S, list, L, i, m, enter)
		return
	elseif m.event then
		cards.event(S, list, i, m, enter)
		return
	end
	if mine and (bot.live or not bot.group) then
		-- Your side of the chat: a bubble at the right.
		local row = kit.el(list, "m" .. i, "div", { class = "bots-msg mine" .. enter })
		if m.images then
			local tray = kit.el(row, "images", "div", { class = "bots-shots" })
			for k, image in m.images do
				local shot = kit.el(tray, "i" .. k, "div", { class = "bots-shot" })
				parts.thumb(shot, "t", image, 96)
				parts.image_name(shot, "n", k)
			end
		end
		if m.text ~= "" then
			parts.sent_text(S, row, "text", "bots-bubble", m)
		end
		kit.el(row, "time", "div", { class = "bots-msg-time", text = m.time })
		return
	end
	local author = if mine then nil else model.bots[m.from]
	local name = if mine then "You" elseif author then author.name else m.by or "A bot"
	local row = kit.el(list, "m" .. i, "div", { class = (if continued then "bots-msg cont" else "bots-msg") .. enter })
	local gutter = kit.el(row, "gutter", "div", { class = "bots-msg-gutter" })
	local body = kit.el(row, "body", "div", { class = "bots-msg-body" })
	if not continued then
		if mine then
			kit.el(gutter, "av", "span", { class = "bots-av sm you", ["aria-hidden"] = "true", text = "You" })
		else
			parts.avatar(gutter, "av", name, "sm")
		end
		local head = kit.el(body, "head", "div", { class = "bots-msg-head" })
		kit.el(head, "name", "span", { class = "bots-msg-name", text = name })
		kit.el(head, "time", "span", { class = "bots-msg-time", text = m.time })
		if m.via then
			kit.el(head, "via", "span", { class = "bots-msg-via", text = m.via })
		end
	end
	if mine then
		parts.sent_text(S, body, "text", "bots-msg-plain", m)
	elseif L.native[i] then
		kit.el(body, "native", "div", { class = "bots-md", embed = { kind = "native", value = model.sel .. "-m" .. i } })
	elseif m.text ~= "" then
		md.render(S, kit.el(body, "text", "div", { class = "bots-prose" }), m.text)
	end
	if m.question then
		cards.question(S, body, m.question)
	end
	if m.tools and #m.tools > 0 then
		cards.steps(S, body, L, i, m)
	end
end

local function group_key(sel: string, i: number): string
	return chat.log(sel) .. "/list/g" .. history.group_of(i) .. "/m" .. i
end

-- The field of the question that has waited longest here.
function chat.answer(S: any): string?
	local sel = S.model.sel
	local left = S.model.bots[sel].questions or 0
	local L = history.log(S, sel)
	local found: string? = nil
	for i = L.n, 1, -1 do
		if left == 0 then
			break
		end
		local m = L.items[i]
		if m and m.question and m.question.status == "open" then
			left -= 1
			local key = group_key(sel, i) .. "/body/q/say/answer"
			found = if S.view.has(key) then key else found
		end
	end
	return found
end

-- Tells the controller where the reader is, roughly: it has Tern's Markdown view drawn for the replies near there.
function chat.near(S: any, ui: any, L: any)
	local at = if L.follow then "" else tostring(L.at // 16 * 16 + 8)
	if at ~= (L.told or "") then
		L.told = at
		S.send(ui, "near", at)
	end
end

-- Shows message `i` at the top of the view, drawing the messages around it first.
local function jump(S: any, ui: any, i: number)
	local sel = S.model.sel
	local L = history.log(S, sel)
	L.follow, L.at = false, i
	history.fill(L, history.group_of(i))
	S.redraw(ui)
	ui.scroll_into_view(group_key(sel, i), "start")
	chat.near(S, ui, L)
	history.work(S, ui)
end

-- Older messages came in above a reader who was at the top: keeps the message they were at where it was.
function chat.hold(S: any, ui: any)
	local L = history.log(S, S.model.sel)
	local i = L.hold
	if i then
		L.hold, L.at = nil, i
		history.fill(L, history.group_of(i))
		S.redraw(ui)
		ui.scroll_into_view(group_key(S.model.sel, i), "start")
	end
end

local function latest(S: any, ui: any)
	local L = history.log(S, S.model.sel)
	L.follow, L.at = true, L.n
	history.fill(L, history.group_of(math.max(L.n, 1)))
	S.redraw(ui)
	ui.scroll(chat.log(S.model.sel), 0, 10000000)
	chat.near(S, ui, L)
end

-- ⌘↑ and ⌘↓: to the message you sent before or after this place.
function chat.step(S: any, ui: any, by: number)
	local L = history.log(S, S.model.sel)
	local i = history.sent(L, if L.follow then L.n + 1 else L.at, by)
	if i then
		jump(S, ui, i)
	elseif by > 0 then
		latest(S, ui)
	end
end

local function scrolled(S: any, ui: any, ev: any)
	if not ev.scrollHeight then
		return
	end
	local L = history.log(S, S.model.sel)
	local top, height = ev.scrollTop, ev.scrollHeight
	L.top = top
	local follow = height - ev.clientHeight - top < 24
	local g = history.locate(L, top, height)
	local at = if follow then L.n else g * history.GROUP
	-- A burst says so as it starts and as it settles: older messages wait for the second.
	S.scrolling = true
	if S.settle then
		ui.cancel(S.settle)
	end
	S.settle = ui.after(180, function()
		S.settle, S.scrolling = nil, false
	end)
	local filled = history.fill(L, g)
	local moved = L.follow ~= follow or history.mark_at(L, L.at) ~= history.mark_at(L, at)
	L.follow, L.at = follow, at
	chat.near(S, ui, L)
	if filled or moved then
		S.redraw(ui)
	end
	history.work(S, ui)
end

-- omp's scrollbar marks: a line for each message you sent. Resting on one shows it, a click goes there.
local function rail(S: any, view: any, L: any)
	local here = history.mark_at(L, L.at)
	local box = kit.el(view, "rail-" .. S.model.sel, "div", { class = "bots-rail", role = "navigation", ["aria-label"] = "Your messages" })
	if kit.memo(box, L.stamp .. ":" .. here) then
		return
	end
	for k, m in L.marks do
		local i = m.i
		local b = kit.button(box, "k" .. k, {
			class = if k == here then "bots-mark on" else "bots-mark", ["--at"] = string.format("%.4f", m.at), tabindex = "-1",
			on = { click = function(ui)
				jump(S, ui, i)
			end },
		})
		kit.el(b, "line", "span", { class = "bots-mark-line" })
		local tip = kit.el(b, "tip", "span", { class = if m.at > 0.7 then "bots-mark-tip up" else "bots-mark-tip" })
		kit.el(tip, "t", "span", { class = "bots-mark-text", text = m.text })
		kit.el(tip, "d", "span", { class = "bots-mark-time", text = m.time .. (if m.more > 0 then " · and " .. m.more .. " more" else "") })
	end
end

local function transcript(S: any, col: any, bot: any)
	local sel = S.model.sel
	local L = history.log(S, sel)
	local view = kit.el(col, "view", "div", { class = "bots-view" })
	-- One scroller per bot: each keeps its own place, pinned to the newest message until you scroll back.
	local log = kit.el(view, "log-" .. sel, "div", { class = "bots-log", follow = L.follow, role = "log", ["aria-label"] = "Messages",
		on = { scroll = function(ui, ev)
			scrolled(S, ui, ev)
		end } })
	local list = kit.el(log, "list", "div", { class = "bots-measure bots-log-list" })
	if L.lo > 1 then
		parts.spinner(kit.el(list, "earlier", "div", { class = "bots-earlier" }), "s", "Loading earlier messages")
	end
	local today = S.model.today
	if L.n > 0 then
		local from, to, above, below = history.range(L)
		kit.el(list, "above", "div", { class = "bots-spacer", ["--h"] = tostring(above) })
		for g = from, to do
			local size = tostring(L.size[g] or 0)
			if not L.drawn[g] then
				-- Another key than the drawn group's, so neither has to turn into the other.
				kit.el(list, "s" .. g, "div", { class = "bots-sketch", ["--h"] = size, text = history.words(L, g) })
				continue
			end
			local box = kit.el(list, "g" .. g, "div", { class = "bots-group", ["--h"] = size })
			local first = (g - 1) * history.GROUP + 1
			local before = L.items[first - 1]
			if not kit.memo(box, (L.rev[g] or 0) .. "." .. (L.look[g] or 0) .. (if S.cheer == sel then "c" else "") .. (if before then "b" else "") .. #S.model.order .. today) then
				for i = first, math.min(first + history.GROUP - 1, L.n) do
					local m = L.items[i]
					if m then
						if not before or before.day ~= m.day then
							kit.el(kit.el(box, "d" .. i, "div", { class = "bots-day" }), "t", "span", { text = parts.day(today, m.day) })
							before = nil -- the first message of a day names its author again
						end
						message(S, L, box, i, m, before, i > L.first)
						before = m
					end
				end
			end
		end
		kit.el(list, "below", "div", { class = "bots-spacer", ["--h"] = tostring(below) })
	end
	if bot.working then
		local row = kit.el(list, "working", "div", { class = "bots-working" })
		parts.spinner(row, "spin")
		kit.el(row, "what", "span", { class = "bots-shimmer", text = bot.working .. "…" })
	end
	-- A member of this group that can't go on without you: its steps are in its own chat.
	for _, who in bot.stuck or {} do
		local id = who.id
		local row = kit.el(list, "stuck-" .. id, "div", { class = "bots-stuck" })
		parts.avatar(row, "av", who.name, "xs", nil, "warning")
		kit.el(row, "t", "span", { text = who.name .. " needs your OK for a step" })
		parts.button(row, "open", "Look at it", "sm", function(ui)
			S.send(ui, "open", id)
		end)
	end
	if #L.marks > 1 then
		rail(S, view, L)
	end
	if not L.follow then
		local b = kit.button(view, "latest", { class = "bots-latest", ["aria-label"] = "Newest message", title = "Newest message", on = { click = function(ui)
			latest(S, ui)
		end } })
		parts.glyph(b, "i", "chev")
	end
end

-- What a bot with no messages opens with.
-- The bot that runs the agents in the user's tabs: the first of the team.
local function model_first(S: any, bot: any): boolean
	return S.model.bots[S.model.order[1]] == bot
end

local function welcome(S: any, col: any, bot: any)
	local box = kit.el(col, "welcome", "div", { class = "bots-welcome" })
	parts.avatar(box, "av", bot.name, "xl", parts.faces(S.model, bot))
	if bot.live and bot.group then
		kit.el(box, "t", "div", { class = "bots-welcome-title", text = bot.name })
		kit.el(box, "d", "div", { class = "bots-welcome-text", text = (if bot.topic and bot.topic ~= "" then bot.topic .. ". " else "")
			.. "Write to all of them, or call one with @. You see what they say here; what they do is in their own chats." })
		return
	elseif bot.live and bot.mode == nil then
		kit.el(box, "t", "div", { class = "bots-welcome-title", text = "How should " .. bot.name .. " get work done?" })
		parts.modes(S, box, "modes")
		kit.el(box, "later", "div", { class = "bots-welcome-later", text = "You can change this later under Character." })
		return
	end
	kit.el(box, "t", "div", { class = "bots-welcome-title", text = bot.name .. " is ready" })
	kit.el(box, "d", "div", { class = "bots-welcome-text",
		text = if bot.live then (if bot.place == "mac" then "Say what you want done. It works on this Mac, and asks you before it changes anything."
			else "Say what you want done. It works in a space of its own, so nothing of yours can break, and asks you when it needs a folder.") else "It works across your whole machine: projects, apps, files and system. Risky steps ask you first." })
	local ideas = kit.el(box, "ideas", "div", { class = "bots-ideas" })
	for _, idea in if not bot.live then S.model.ideas elseif bot.place == "mac" or model_first(S, bot) then S.model.work_ideas else S.model.own_ideas do
		local text = idea.text
		local card = kit.button(ideas, idea.id, { class = "bots-idea", on = { click = function(ui)
			S.send(ui, "send", text)
		end } })
		parts.glyph(card, "i", idea.icon)
		local txt = kit.el(card, "txt", "span", { class = "bots-idea-txt" })
		kit.el(txt, "t", "span", { class = "bots-idea-t", text = idea.text })
		kit.el(txt, "d", "span", { class = "bots-idea-d", text = idea.detail })
	end
end

function chat.page(S: any, col: any, bot: any)
	if bot.count == 0 and not bot.working then
		welcome(S, col, bot)
	else
		transcript(S, col, bot)
	end
end

return chat
