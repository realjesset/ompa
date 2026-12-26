--!strict
-- Made-up bots for working on the design: a very long chat, an approval, a table, a group, routines. Off unless the
-- plugin's kv.json has `"samples": true`. Nothing they do is real, and none of it is saved.
local samples = {}

local ACCESS = { "Ask before writes", "Ask for everything", "Read only" }

-- A long sample conversation: `turns` questions with their work and answers.
local ASKS = {
	"The export job is slow again. Can you see why?", "Rename the billing module and fix the imports.", "What changed in the API since Friday?",
	"Add a test for the empty cart.", "Why does the build take four minutes?", "Can you tidy the logging in the worker?",
	"Is it safe to upgrade the database driver?", "Write up what we decided about sessions.", "The dark theme has a white flash. Find it.", "Check the backup actually restores.",
}
local FINDS = {
	"Found it. `loadRows` runs once per row, so 4,000 rows make 4,000 queries. I batched them.",
	"Done. The change is mechanical:\n\n- **12 files** import the new path\n- the old name is gone\n- nothing else moved",
	"Two things matter:\n\n1. `GET /orders` pages by cursor now\n2. Dates come back in UTC\n\nThe rest is internal.",
	"The cause is the cache key. It holds the time, so nothing ever hits:\n\n```\nkey = hash(files) + now()\n```\n\nI dropped `now()` and the second run took 9 seconds.",
	"I checked it end to end and it holds. One risk is left: the retry has no limit, so a dead server keeps it busy.",
}

local function long(turns: number): { any }
	local log = {}
	local minute = 0
	for t = 1, turns do
		minute += 7
		local at = string.format("%02d:%02d", minute // 60 % 24, minute % 60)
		local file = "~/code/shop/src/part" .. t % 40 .. ".ts"
		table.insert(log, { from = "you", time = at, text = "#" .. t .. " " .. ASKS[t % #ASKS + 1] })
		table.insert(log, { from = "marathon", time = at, text = "Looking at it now.", tools = {
			{ name = "read", title = "Read", target = file .. ":1-120", targetKind = "path", status = "done", took = 120 },
			{ name = "bash", title = "Search", target = "rg -n part" .. t .. " ~/code/shop", targetKind = "command", status = "done", took = 1400 },
		} })
		table.insert(log, { from = "marathon", time = at, text = FINDS[t % #FINDS + 1], tools = {
			{ name = "edit", title = "Edit", target = file .. ":" .. t, targetKind = "path", status = "done", took = 300, meta = { "+" .. t % 9 + 1 .. " −" .. t % 4 } },
		} })
		table.insert(log, { from = "marathon", time = at, text = "Tests pass. That closes #" .. t .. "." })
	end
	return log
end

function samples.team(): any
	return {
		order = { "marathon", "patch", "scout", "herald", "launch" },
		bots = {
			marathon = {
				name = "Marathon", role = "Sample: a very long chat", model = "claude-sonnet-5-6", effort = "medium", access = ACCESS[1],
				status = "success", last = "Tests pass. That closes #600.", time = "22:00", ctx = 0.31, log = long(600),
			},
			patch = {
				name = "Patch", role = "Fixes bugs", model = "claude-fable-5-2", effort = "medium", access = ACCESS[1],
				status = "warning", last = "Wants to push a branch", time = "14:06", ctx = 0.18,
				log = {
					{ from = "you", time = "14:02", text = "The login redirect in the shop app loops when the session has expired. Can you fix it?" },
					{ from = "patch", time = "14:03", text = "Found it in `~/code/shop`. `refreshSession` returns the expired token, so the guard redirects again. I fixed the check and added a test.",
						tools = {
							{ name = "read", title = "Read", target = "~/code/shop/src/auth/session.ts:40-88", targetKind = "path", status = "done", took = 210 },
							{ name = "edit", title = "Edit", target = "~/code/shop/src/auth/session.ts:61", targetKind = "path", status = "done", took = 480, meta = { "+6 −2" } },
							{ name = "bash", title = "Test", target = "bun test auth", targetKind = "command", status = "done", took = 3100, note = "14 passed" },
						} },
					{ from = "patch", time = "14:06", text = "Ready to push. This leaves your machine, so I need your OK.",
						tools = { { ask = true, name = "bash", title = "Push branch", target = "git -C ~/code/shop push origin fix/login-loop", targetKind = "command", status = "ask" } } },
				},
			},
			scout = {
				name = "Scout", role = "Researches", model = "claude-fable-5-2", effort = "high", access = ACCESS[3],
				status = "pending", unread = 2, last = "Comparing 5 bot products", time = "now", working = "Reading docs", ctx = 0.42,
				log = {
					{ from = "you", time = "13:58", text = "Compare how other bot apps handle approvals." },
					{ from = "scout", time = "14:01", text = "Three patterns so far:\n\n| Pattern | What it does | Risk |\n|---|---|---|\n| **Ask each time** | Stops at every risky step | low |\n| **Remember** | Keeps a choice for the session | medium |\n| **Expire** | Drops requests nobody answers | low |\n\nI have read two of the five products. Sources are in `~/Documents/research/approvals.md`." },
				},
			},
			herald = {
				name = "Herald", role = "Writes release notes", model = "claude-opus-5-6", effort = "low", access = ACCESS[1],
				status = "success", last = "Nothing new to report", time = "09:00", ctx = 0.06,
				log = { { from = "herald", time = "09:00", text = "Morning check finished. Nothing merged in any of your 6 projects since yesterday, so there are no notes to write." } },
			},
			launch = {
				name = "Launch room", role = "Group", group = true, members = { "patch", "scout", "herald" },
				model = "claude-fable-5-2", effort = "medium", status = nil, last = "Patch: step 2 is fixed", time = "13:41", ctx = 0.11,
				log = {
					{ from = "you", time = "13:31", text = "@Scout what should the launch post cover? @Herald please draft it." },
					{ from = "scout", time = "13:33", text = "Lead with approvals and local-first. Those are what people ask about most." },
					{ from = "herald", time = "13:40", text = "The draft is ready in `~/Documents/launch.md`. @Patch can you check the install steps?" },
					{ from = "patch", time = "13:41", text = "Checked on a fresh user account. Step 2 was missing the reload, so I added it." },
				},
			},
		},
		routines = {
			{ id = "r1", bot = "herald", what = "Write release notes for merged work", when = "Weekdays 09:00", last = "Quiet", tone = "muted", on = true },
			{ id = "r2", bot = "patch", what = "Run the tests of every project", when = "Daily 02:00", last = "Passed", tone = "success", on = true },
			{ id = "r3", bot = "scout", what = "Check new issues", when = "Every 2 h", last = "3 new", tone = "accent", on = true },
			{ id = "r4", bot = "patch", what = "Update apps and dependencies", when = "Mon 10:00", last = "Failed", tone = "error", on = false },
		},
	}
end

return samples
