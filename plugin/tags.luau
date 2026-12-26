--!strict
-- How bots are called in text: `@security-review` is the bot named "Security Review". Both halves use this, so it
-- touches neither `tern` nor the panel.
local tags = {}

local NAME = "[%w_%-\128-\255]+"

-- Whom a tag can mean besides a bot.
tags.EVERYONE = { everyone = true, all = true }
tags.USER = { you = true, user = true }

-- The tag of a name, without its `@`. "" when nothing in the name can be typed as one.
function tags.of(name: string): string
	local tag = string.gsub(string.lower(name), "[^%w_\128-\255]+", "-")
	return (string.gsub(string.gsub(tag, "^%-+", ""), "%-+$", ""))
end

-- The known tag whose `@` is byte `a` of `text`, and its last byte. An address such as me@home.dev has none.
function tags.at(text: string, a: number, known: (string) -> boolean): (string?, number)
	local _, b = string.find(text, "^@" .. NAME, a)
	if not b or (a > 1 and string.find(string.sub(text, a - 1, a - 1), "[%w_%.@/\128-\255]")) then
		return nil, a
	end
	local name = string.lower(string.sub(text, a + 1, b))
	-- "@patch-" is @patch and a dash.
	while name ~= "" and not known(name) and string.sub(name, -1) == "-" do
		name, b = string.sub(name, 1, -2), b - 1
	end
	return if name ~= "" and known(name) then name else nil, b
end

-- Calls `plain(text)` and `tag(name, text)` for the pieces of `text`, in order. `known(name)` says which tags count.
function tags.split(text: string, known: (string) -> boolean, plain: (string) -> (), tag: (string, string) -> ())
	local at, from = 1, 1
	while true do
		local a = string.find(text, "@", from, true)
		if not a then
			break
		end
		local name, b = tags.at(text, a, known)
		from = b + 1
		if name then
			if a > at then
				plain(string.sub(text, at, a - 1))
			end
			tag(name, string.sub(text, a, b))
			at = b + 1
		end
	end
	if at <= #text then
		plain(string.sub(text, at))
	end
end

-- The tags of `text` that `known` knows, each once, in order.
function tags.found(text: string, known: (string) -> boolean): { string }
	local out = {}
	tags.split(text, known, function() end, function(name)
		if not table.find(out, name) then
			table.insert(out, name)
		end
	end)
	return out
end

-- The tag being typed at byte `caret` of `text`: where its `@` is, and what follows it so far. nil when none is.
function tags.typing(text: string, caret: number): (number?, string?)
	local before = string.sub(text, 1, caret)
	local at = string.match(before, "()@[%w_%-\128-\255]*$") :: any
	if not at or (at > 1 and not string.find(string.sub(before, at - 1, at - 1), "[%s%(%[\"',]")) then
		return nil, nil
	end
	return at, string.lower(string.sub(before, at + 1))
end

return tags
