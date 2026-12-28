--!strict
-- The settings, drawn with the classes of Tern's own settings pages (`.pf`), as omp's /settings is. The controller
-- holds the values (settings.luau); the page, the search and a delete waiting to be confirmed live here.
local kit = tern.kit
local parts = require("parts")

local prefs = {}

prefs.ROOT = "prefs"
prefs.SEARCH = "prefs/card/nav/find/q"

local MOST_OPTIONS = 60 -- Tern's menus take 64 rows
-- One table for good: another one, though equal, presents the settings anew, and focus goes to the terminal.
local LAYER = table.freeze({ tier = "modal", trap = "stage" })

-- The logo, as in icons/mark.svg: panels can't read files.
local MARK = '<svg xmlns="http://www.w3.org/2000/svg" viewBox="32 32 448 448"><rect x="32" y="32" width="448" height="448" rx="100" fill="#FEF2E2"/><path fill="#CB5B32" fill-rule="evenodd" d="M277 103C224 110 193 157 206 209C206 211 206 211 205 210C204 208 197 216 196 220C196 225 196 227 200 231C203 234 203 234 196 249C183 276 177 296 174 312C174 315 173 317 173 317C171 316 170 324 170 334C171 350 175 363 182 374C184 377 185 379 185 380C185 381 186 382 187 382C189 382 193 384 196 387C209 398 229 403 254 404C264 404 264 405 260 397C256 390 254 382 254 376C254 372 254 372 258 372C262 373 270 366 267 362C267 361 268 362 270 363C274 365 277 362 274 358C272 357 270 355 270 353C266 346 263 344 261 346C258 348 256 346 258 343C260 341 260 341 257 339C256 338 255 336 255 334C255 331 255 331 260 334C263 336 265 338 265 337C265 337 266 338 267 338C270 342 277 337 279 332C280 331 280 331 282 332C284 334 284 334 286 331C289 329 289 328 288 327C286 326 286 325 289 322C292 318 293 316 292 312C292 312 291 310 290 309C288 306 288 306 286 308C283 310 279 306 281 303C284 300 272 290 269 293C268 294 267 295 268 295C268 296 267 295 265 294C262 291 261 289 263 291C265 292 267 289 269 284C271 279 271 279 274 280C327 304 324 303 340 287C346 282 350 277 350 277C352 279 358 291 357 292C357 292 356 292 356 293C356 293 355 296 352 300C350 303 348 307 349 307C349 308 349 308 348 308C346 310 347 313 349 316C350 317 351 319 351 321C351 324 355 328 357 326C358 325 359 324 358 324C358 323 358 323 359 324C360 325 361 325 363 324C365 323 365 323 363 325C361 328 361 328 363 329C365 331 365 331 366 330C367 329 368 328 369 328C370 328 370 328 369 329C369 330 368 333 368 336C368 371 349 389 306 392C292 393 290 393 292 391C293 389 293 389 292 387C291 386 291 386 292 384C294 382 295 371 293 369C292 369 292 368 292 368C293 367 291 365 290 363C287 359 284 359 281 362C280 363 279 363 278 363C278 362 277 363 276 364C274 365 274 365 276 368C278 370 278 370 282 367C286 364 288 366 287 375C287 380 287 383 288 384C289 385 289 385 288 387C287 388 286 389 286 390C287 391 287 392 286 392C286 393 285 395 285 396C284 397 283 400 282 402C278 407 280 409 284 404C287 401 287 401 301 401C316 400 327 398 339 394C349 391 372 392 380 397C387 400 395 400 391 396C390 395 389 395 389 396C388 397 387 397 387 396C386 396 385 395 385 395C376 394 381 367 393 356C396 353 396 352 394 352C393 352 392 351 391 347C390 342 386 336 382 332C377 329 377 324 380 320C393 303 387 276 364 251C358 244 357 244 355 249C354 256 339 276 330 284C323 289 324 289 304 281C249 259 202 229 207 220C208 219 210 221 214 223C243 243 301 254 333 246C345 243 360 234 358 232C358 231 362 225 368 220C369 218 381 213 389 211C390 211 390 211 389 209C388 208 387 208 386 209C386 210 385 210 384 210C384 209 383 210 382 210C382 211 381 211 381 211C381 210 380 210 380 211C379 212 378 212 378 211C378 211 377 211 376 212C375 213 374 214 373 214C373 213 372 214 371 214C370 215 369 216 368 216C367 216 364 216 360 217C351 220 339 220 331 219C326 218 321 217 314 218C285 219 265 199 286 189C292 186 295 183 299 179C315 162 332 161 348 174C356 181 374 189 377 187C377 186 378 186 379 187C379 188 380 188 381 187C382 185 382 185 380 184C378 184 377 183 376 180C375 177 374 174 373 172C372 169 370 164 369 160C360 121 321 97 277 103M352 161C352 168 357 170 358 164C359 161 357 157 355 157C352 157 352 157 352 161M271 163C268 168 271 173 275 173C279 173 281 168 279 163C278 160 272 160 271 163M284 199C282 201 282 201 285 204C293 213 308 219 312 216C315 213 314 212 304 207C299 205 294 201 292 199C288 195 287 195 284 199M129 265C130 266 132 267 132 267C134 265 144 272 148 277C150 280 153 282 153 281C154 281 154 281 153 282C152 284 156 292 158 290C160 289 153 278 148 273C141 266 124 258 129 265M106 269C101 273 96 280 98 280C100 280 112 267 111 267C111 266 108 267 106 269M93 306C93 312 98 324 100 323C101 322 101 321 99 320C99 319 98 318 98 317C99 317 99 316 98 315C97 315 97 314 97 313C98 313 97 312 97 311C96 311 96 310 96 309C97 308 96 307 95 306C93 304 93 304 93 306M124 354C122 355 123 356 129 360C138 366 149 372 149 371C151 369 143 364 141 366C140 367 140 367 140 366C140 365 138 363 136 362C134 360 130 357 128 356C126 354 124 353 124 354M404 355C401 357 400 357 399 356C399 355 398 355 397 356C395 359 399 361 403 359C405 357 407 356 409 356C411 357 411 354 409 353C408 353 406 354 404 355M164 375C163 377 168 379 178 381C183 381 183 381 181 379C179 378 178 377 177 378C177 379 176 379 175 378C174 377 173 376 173 377C172 377 171 377 171 376C170 375 169 375 169 376C168 376 167 376 167 375C166 374 165 374 164 375"/><path fill="#F4B642" fill-rule="evenodd" d="M175 201C177 209 182 216 187 218C190 219 190 219 185 222C182 223 178 226 175 230C170 235 170 235 173 237C182 240 195 239 202 234C204 232 204 232 202 230C198 225 199 217 204 213C206 211 206 211 202 207C196 201 190 199 180 199C174 199 174 199 175 201M205 218C203 222 204 226 210 231C231 249 262 267 304 284C325 292 323 292 331 285C352 266 365 242 360 233C358 231 358 231 356 232C327 254 254 247 214 220C207 215 207 215 205 218M345 279C339 286 328 296 325 297C321 297 304 291 281 280C270 275 270 275 266 284C265 286 264 288 263 288C262 288 263 290 265 292C268 295 270 296 270 295C271 294 271 294 271 296C271 297 272 297 273 298C274 299 274 299 274 298C274 297 274 297 275 298C276 298 276 299 276 299C275 299 276 300 277 301C278 302 278 302 278 301C278 300 278 300 279 301C280 301 280 301 280 302C279 302 280 304 282 306C284 307 286 310 287 311C287 313 289 314 289 313C290 313 290 313 290 314C290 314 289 315 289 315C288 316 288 316 289 316C289 316 290 317 290 317C290 318 290 318 289 318C288 317 285 319 286 320C286 321 286 321 285 321C284 321 284 322 284 325C284 329 284 329 281 329C279 329 277 329 277 330C277 331 277 331 276 331C275 330 271 335 272 336C272 337 271 337 270 337C269 337 268 337 268 336C268 336 266 333 262 331C256 327 251 325 252 328C252 328 252 331 252 334C252 339 255 345 255 341C255 340 255 340 256 341C257 341 257 341 257 342C256 343 261 348 262 347C263 347 263 347 263 348C264 349 264 349 263 349C263 349 264 351 265 354C267 359 269 360 270 359C271 359 271 359 271 360C270 361 276 366 277 365C278 365 278 366 279 366C279 368 280 368 282 366C285 363 287 364 288 367C288 369 289 370 290 370C291 370 291 372 291 377C291 381 291 383 290 383C289 383 288 384 288 385C288 387 288 388 289 388C290 388 290 388 290 389C290 390 290 390 289 389C287 388 287 392 289 394C292 396 295 396 310 395C350 391 370 372 371 336C371 329 371 328 369 328C368 328 366 327 365 326C364 325 363 324 361 324C359 324 357 324 356 323C356 322 355 322 355 323C354 323 354 322 354 321C354 320 354 319 355 320C357 321 357 317 356 315C354 314 354 314 353 315C353 316 352 316 352 315C351 314 351 314 352 314C353 314 353 314 352 313C352 312 351 312 351 313C350 313 350 312 350 311C350 310 350 309 351 309C352 310 353 308 353 307C354 305 356 301 358 298C361 294 362 289 361 289C360 289 358 286 356 283C351 271 351 271 345 279"/><path fill="#252121" fill-rule="evenodd" d="M351 156C348 158 349 165 351 168C356 174 364 168 361 159C359 154 354 152 351 156M271 159C271 159 269 160 268 162C263 172 275 182 281 173C287 165 280 155 271 159M317 164C310 166 304 170 299 177C295 181 292 183 287 185C275 191 272 197 275 204C281 215 297 222 314 221C321 220 326 221 331 222C343 224 357 222 375 216C380 214 388 211 393 211C406 209 411 205 411 199C411 191 405 188 390 186C370 184 359 180 348 171C338 163 328 160 317 164M285 200C284 203 299 212 307 214C311 214 311 214 303 210C299 207 293 204 292 202C288 199 287 198 285 200M115 264C101 269 92 284 93 302C96 340 136 375 183 381C191 382 191 382 187 376C178 364 174 350 173 330C173 317 173 317 170 313C168 311 165 305 163 300C153 278 148 271 139 266C132 263 122 262 115 264M252 274C252 282 261 294 271 301C278 306 285 313 285 315C285 316 284 316 282 316C279 316 279 316 279 319C281 327 282 326 276 326C272 326 271 326 271 329C271 333 271 333 264 328C260 326 254 323 250 322C234 318 222 309 215 296C212 290 211 290 211 293C210 305 228 322 248 327C253 328 258 330 262 332C268 337 272 337 275 333C276 331 277 331 280 331C284 331 286 329 286 324C285 321 285 320 287 320C292 318 288 309 280 302C268 293 261 286 258 280C254 273 252 271 252 274M361 274C361 274 361 278 361 283C360 292 360 292 356 300C350 308 350 313 353 315C354 316 355 318 355 320C355 324 356 326 361 326C363 326 364 327 365 328C367 332 378 328 378 323C378 321 378 321 374 323C369 326 368 326 368 322C368 320 368 320 361 321C359 322 359 321 361 315C361 312 361 312 358 312C354 312 354 311 360 302C364 294 366 290 365 284C364 280 361 273 361 274M228 334C225 335 225 336 234 337C252 340 268 356 263 366C262 370 262 370 257 369C252 369 251 369 251 376C251 388 259 404 266 408C280 415 290 401 290 377C290 363 288 360 282 364C278 367 278 367 276 364C275 362 273 361 272 360C270 360 268 358 267 355C260 341 239 329 228 334M390 355C386 359 381 370 378 379C375 391 379 399 388 398C401 398 427 366 417 363C415 363 414 363 413 363C412 364 412 363 412 360C412 353 410 352 404 355C399 358 399 358 398 355C396 351 394 351 390 355"/></svg>'

local function label_of(list: { any }, id: any): string
	for _, item in list do
		if item.id == id then
			return item.label
		end
	end
	return tostring(id)
end

local function sends(S: any, name: string, value: string): (ui: any) -> ()
	return function(ui)
		S.send(ui, name, value)
	end
end

-- The pages. A row with `key` is a setting; its control follows from `options`, `range` or its value's type.
local function pages(S: any): { any }
	local model = S.model
	local catalog = { { id = "", label = "omp's default" } }
	for k = 1, math.min(#model.models, MOST_OPTIONS) do
		local m = model.models[k]
		table.insert(catalog, { id = m.id, label = m.label, icon = m.icon })
	end
	local efforts = { { id = "", label = "omp's default" } }
	table.move(model.efforts, 1, #model.efforts, 2, efforts)
	local access = {}
	for _, a in model.access do
		table.insert(access, { id = a, label = a })
	end

	local grown = model.prefs.grow
	local learned: { any }, changes: { any } = {}, {}
	for _, l in grown.learned do
		table.insert(learned, { id = l.kind .. "-" .. l.name, label = l.about, hint = (if l.kind == "tool" then "Tool" else "Skill") .. (if l.by and l.by ~= "" then " · from " .. l.by else ""),
			button = { label = "Forget", click = sends(S, "forget", l.kind .. "/" .. l.name) } })
	end
	if #learned == 0 then
		table.insert(learned, { id = "none", label = "Nothing yet", hint = "After a tricky job, or when you correct a bot, it notes what would have helped. All bots share it.", text = true })
	end
	for _, c in grown.changes do
		table.insert(changes, { id = c.id, label = c.title, hint = c.date, off = grown.busy, button = { label = "Undo", click = sends(S, "change_undo", c.id) } })
	end
	if #changes == 0 then
		table.insert(changes, { id = "none", text = true, label = if grown.linked then "Linked from a folder" else "ompa is as it was released",
			hint = if grown.linked then "This ompa runs from your own checkout, so git there keeps its changes." else "Ask any bot for a change, such as “make the bot list wider” or “add a button that…”. You see it before it is installed." })
	else
		local sure = S.prefs.sure == "original"
		table.insert(changes, { id = "original", label = "Back to the original", hint = "Takes all of them out.", off = grown.busy,
			button = { label = if sure then "Yes, take them out" else "Restore", tone = if sure then "danger" else "", click = function(ui)
				if S.prefs.sure == "original" then
					S.prefs.sure = nil
					S.send(ui, "change_reset", "")
				else
					S.prefs.sure = "original"
					S.redraw(ui)
				end
			end } })
	end

	local team: { any } = {}
	local bots = 0
	for _, bot in model.bots do
		bots += if bot.group then 0 else 1
	end
	local alone = bots == 1
	for _, id in model.order do
		local bot = model.bots[id]
		if bot.live then
			local sure = S.prefs.sure
			local function confirm(what: string, label: string, act: string): any
				return { label = if sure == what .. id then "Yes, " .. string.lower(label) else label, tone = if sure == what .. id then "danger" else "",
					click = function(ui)
						if S.prefs.sure == what .. id then
							S.prefs.sure = nil
							S.send(ui, act, id)
						else
							S.prefs.sure = what .. id
							S.redraw(ui)
						end
					end }
			end
			if bot.group then
				table.insert(team, { id = id, title = bot.name, rows = {
					{ id = "clear", label = "Clear chat", hint = "Empties the group's chat. What its members remember of it stays.", button = confirm("clear", "Clear chat", "clear") },
					{ id = "delete", label = "Delete group", hint = "Its members stay on your team.", button = confirm("delete", "Delete group", "delete") },
				} })
				continue
			end
			local space = model.prefs.spaces[id]
			local rows: { any } = {
				{ id = "place", label = "Where it works", hint = if bot.place == "mac" then parts.find(model.places, "mac").detail .. "."
					else (space.label or "Made with its first command") .. (if space.kit then " · " .. space.kit else ""), options = model.places, value = bot.place,
					pick = function(ui, value)
						S.send(ui, "place", id .. "\n" .. value)
					end },
			}
			for k, f in if bot.place == "mac" then {} else space.folders do
				table.insert(rows, { id = "folder" .. k, label = f.path, hint = if f.write then "Open to it, to change too" else "Open to it, to read only",
					button = { label = "Close", click = sends(S, "folder_close", id .. "\n" .. f.path) } })
			end
			if bot.place ~= "mac" and space.label then
				table.insert(rows, { id = "files", label = "Its files", hint = "What it has in its space.", button = { label = "Open folder", click = sends(S, "space_files", id) } })
			end
			table.move({
				{ id = "access", label = "Permissions", hint = "What " .. bot.name .. " may do without asking you.", options = access, value = bot.access,
					pick = function(ui, value)
						S.send(ui, "access", id .. "\n" .. value)
					end },
				{ id = "clear", label = "Clear chat", hint = "Starts over with an empty memory. Its character stays.", button = confirm("clear", "Clear chat", "clear") },
				{ id = "delete", label = "Delete bot", hint = if alone then "Your only bot. Add another before you delete it." else "Removes its chat, its memory and its character for good. The files in its space go to the Trash.",
					button = confirm("delete", "Delete bot", "delete"), off = alone },
			}, 1, 3, #rows + 1, rows)
			table.insert(team, { id = id, title = bot.name, rows = rows })
		end
	end

	return {
		{ id = "chat", label = "Chat", icon = "message", lead = "How the team and its chats behave.", sections = {
			{ id = "window", title = "Window", rows = {
				{ key = "start", label = "Show the team at startup", hint = "Opens the bot list with every new Tern window." },
				{ key = "motion", label = "Animations", hint = "Moving faces, slides and glows. Off keeps everything still." },
			} },
			{ id = "phone", title = "Phone", rows = {
				{ key = "phone", label = "Show bots in Tern's phone app", hint = "Keeps a chat for each bot in a session named ompa. On this Mac, opening one brings you here." },
			} },
			{ id = "messages", title = "Messages", rows = {
				{ key = "enter", label = "Enter allows a waiting step", hint = "With an empty message field, Enter approves what the bot asks for. Off means approving takes a click." },
				{ key = "steps", label = "Steps shown", hint = "A long run of steps folds to its last few.", range = { 1, 12 } },
			} },
			{ id = "browsing", title = "Browsing", rows = (function()
				local bi = model.prefs.browsers
				local bnames, cnames = {}, {}
				for _, b in (bi and bi.browsers) or {} do
					table.insert(bnames, b.name)
				end
				for _, c in (bi and bi.clis) or {} do
					table.insert(cnames, c.name .. " (" .. c.drives .. ")")
				end
				local rec = bi and bi.recommendation
				local rec_label = if rec and rec.cli and rec.cli ~= "" then "Recommended for " .. (bi.platform or "this machine") .. ": " .. rec.cli else "Recommendation"
				local rec_hint = if rec and rec.reason then rec.reason .. (if rec.install and rec.install ~= "" then " Install: " .. rec.install else "") else "Click Rescan to check installed browsers and CLIs."
				return {
					{
						key = "browser",
						label = "Browser CLI",
						hint = if bi and bi.active_label then "Active in Auto: " .. bi.active_label .. ". Bots in container-only mode always browse inside their container."
							else "Which browser CLI bots use on this machine. Bots never reuse your personal sign-ins.",
						options = {
							{ id = "auto", label = "Auto (best available)" },
							{ id = "agent-browser", label = "agent-browser" },
							{ id = "ardia", label = "Ardia (if installed)" },
							{ id = "playwright", label = "Playwright CLI" },
							{ id = "container", label = "Container Chromium only" },
						},
					},
					{
						id = "browsers_found",
						label = "Installed browsers",
						hint = if #bnames > 0 then table.concat(bnames, ", ") else "None detected yet",
						button = { label = "Rescan", click = sends(S, "rescan_browsers", "") },
					},
					{
						id = "clis_found",
						label = "Available browser CLIs",
						hint = if #cnames > 0 then table.concat(cnames, " · ") else "None installed on host (container Chromium used if available)",
						text = true,
					},
					{
						id = "browser_rec",
						label = rec_label,
						hint = rec_hint,
						text = true,
					},
				}
			end)() },
		} },
		{ id = "tell", label = "Notifications", icon = "bell", lead = "macOS notifications, only while Tern is in the background.", sections = {
			{ id = "when", title = "Notify me when", rows = {
				{ key = "tell_needs", label = "A bot needs me", hint = "It waits for an approval or an answer." },
				{ key = "tell_done", label = "A bot is done", hint = "It finished its turn and has nothing to ask." },
				{ key = "tell_routine", label = "A routine ran", hint = "With its result." },
			} },
			{ id = "how", title = "Sound", rows = {
				{ key = "tell_sound", label = "Play a sound" },
			} },
		} },
		{ id = "bots", label = "New bots", icon = "plus", lead = "What the New bot dialog starts with. Bots you already have stay as they are.", sections = {
			{ id = "brain", title = "Model", rows = {
				{ key = "bot_model", label = "Model", options = catalog },
				{ key = "bot_effort", label = "Thinking", hint = "Higher is slower and more careful.", options = model.efforts },
			} },
			{ id = "work", title = "Work", rows = {
				{ key = "bot_access", label = "Permissions", hint = "What they do without asking. In a space of its own a bot is free, and only what leaves it asks.", options = access },
				{ key = "bot_place", label = "Where it works", hint = parts.find(model.places, model.settings.bot_place).detail .. ".", options = model.places },
				{ key = "bot_setup", label = "Sets up its own space", hint = "A new bot installs what its job needs and says hello. Takes one turn of its model." },
				{ key = "bot_mode", label = "Bigger work", hint = parts.find(model.modes, model.settings.bot_mode).detail .. ".", options = model.modes },
			} },
		} },
		{ id = "workers", label = "Workers", icon = "terminal", lead = "The agents your bots start in Tern tabs.", sections = {
			{ id = "count", title = "How many", rows = {
				{ key = "most", label = "Most at once", hint = "For each bot. Every worker is an omp session of its own, at a few hundred MB.", range = { 1, 12 } },
				{ key = "reuse", label = "Reuse open sessions", hint = "A bot must consider an idle agent already in the right folder before it opens a tab." },
			} },
			{ id = "brain", title = "Model", rows = {
				{ key = "worker_model", label = "Model", hint = "A cheaper model here saves the most.", options = catalog },
				{ key = "worker_effort", label = "Thinking", options = efforts },
			} },
		} },
		{ id = "talk", label = "Teamwork", icon = "repeat", lead = "What your bots do with each other.", sections = {
			{ id = "talk", title = "Between bots", rows = {
				{ key = "talk", label = "Bots may message each other", hint = "One bot asks another for its part, and groups work. The exchange shows as a folded line in both chats." },
				{ key = "hops", label = "Messages in a row", hint = "So often bots may go back and forth before you have to say something. Each one costs a turn of its model.", range = { 1, 30 } },
			} },
		} },
		{ id = "grow", label = "Growing", icon = "sparkle", lead = "How your bots get better with use, and what they made of ompa for you. All of it survives updates.", sections = {
			{ id = "how", title = "What they may do", rows = {
				{ key = "learn", label = "Learn from work", hint = "Skills are notes on how you like things done; tools are small scripts they wrote.",
					options = { { id = "auto", label = "By themselves" }, { id = "ask", label = "Ask me first" }, { id = "off", label = "Off" } } },
				{ key = "evolve", label = "Offer changes to ompa", hint = "When you ask for one. You always see and approve it, and it is taken back if ompa doesn't start with it." },
			} },
			{ id = "learned", title = "Learned", rows = learned },
			{ id = "changes", title = "Your changes to ompa", rows = changes },
		} },
		{ id = "team", label = "Your bots", icon = "users", lead = "Where each works, what it may do, and clean-up.", sections = team },
		{ id = "about", label = "About", icon = "info", lead = "ompa " .. model.prefs.version .. ", a team of bots for Tern that runs on omp.", sections = {
			{ id = "plugin", title = "Plugin", rows = {
				{ id = "update", label = "Update", hint = "Copies the command that installs the newest version.", button = { label = "Copy command", click = sends(S, "update", "") } },
				{ id = "site", label = "Website and help", hint = "ompa.dev", button = { label = "Open", click = sends(S, "site", "") } },
			} },
			{ id = "data", title = "Data", rows = {
				{ id = "folder", label = "Chats and characters", hint = model.prefs.data, button = { label = "Open folder", click = sends(S, "folder", "") } },
				{ id = "reset", label = "Restore default settings", hint = "Your bots and chats stay.", button = { label = "Restore", click = sends(S, "reset", "") } },
			} },
		} },
	}
end

-- Drawing -----------------------------------------------------------------------------------------------------------

local function button(parent: any, key: string, label: string, class: string, off: boolean?, click: (ui: any) -> ())
	local b = kit.button(parent, key, { class = "btn sm " .. class, disabled = off, on = { click = click } })
	kit.el(b, "t", "span", { text = label })
end

local function row(S: any, parent: any, key: string, r: any)
	local model = S.model
	local value: any = r.value
	local changed = false
	if r.key then
		value = model.settings[r.key]
		changed = value ~= model.prefs.defaults[r.key]
	end
	local function set(ui: any, to: any)
		if r.pick then
			r.pick(ui, to)
		else
			S.send(ui, "set", r.key .. "\n" .. tostring(to))
		end
	end
	local box = kit.el(parent, key, "div", { class = "pf-row" .. (if changed then " changed" else "") .. (if r.off then " off" else "") })
	if changed then
		kit.el(box, "dot", "span", { class = "pf-dot", ["aria-hidden"] = "true" })
	end
	local text = kit.el(box, "lbl", "div", { class = "pf-lbl" })
	kit.el(text, "t", "div", { class = "t", text = r.label })
	if r.hint then
		kit.el(text, "h", "div", { class = "h", text = r.hint })
	end
	local ctl = kit.el(box, "ctl", "div", { class = "pf-ctl" })
	if changed then
		button(ctl, "reset", "Reset", "quiet pf-reset", nil, sends(S, "reset", r.key))
	end
	if r.text then
		return
	elseif r.button then
		button(ctl, "act", r.button.label, r.button.tone or "", r.off, r.button.click)
	elseif r.options then
		local options = r.options
		if not parts.find(options, value) then
			-- A model omp no longer lists.
			options = table.clone(options)
			table.insert(options, { id = value, label = label_of(model.models, value) })
		end
		parts.select(ctl, "pick", S.menu_props("btn sm ompa-pick", r.label), options, value, set)
	elseif r.range then
		local step = kit.el(ctl, "step", "div", { class = "pf-step", role = "group", ["aria-label"] = r.label })
		local less = kit.button(step, "less", { ["aria-label"] = "Less", disabled = value <= r.range[1], on = { click = function(ui)
			set(ui, value - 1)
		end } })
		parts.glyph(less, "i", "minus", "ico")
		kit.el(step, "v", "span", { class = "v", text = tostring(value) })
		local more = kit.button(step, "more", { ["aria-label"] = "More", disabled = value >= r.range[2], on = { click = function(ui)
			set(ui, value + 1)
		end } })
		parts.glyph(more, "i", "plus", "ico")
	else
		local switch = kit.button(ctl, "sw", { class = if value then "pf-sw on" else "pf-sw", role = "switch", ["aria-label"] = r.label,
			["aria-checked"] = if value then "true" else "false", on = { click = function(ui)
				set(ui, not value)
			end } })
		kit.el(switch, "k", "i", { class = "knob" })
	end
end

local function section(S: any, doc: any, key: string, title: string, rows: { any })
	local sec = kit.el(doc, key, "section", { class = "pf-sec" })
	kit.el(sec, "t", "h2", { class = "pf-sec-t", text = title })
	local box = kit.el(sec, "rows", "div", { class = "pf-rows" })
	for _, r in rows do
		row(S, box, "r-" .. (r.key or r.id), r)
	end
end

-- The rows whose words match the search, under their page's name.
local function found(S: any, doc: any, all: { any }, query: string)
	local any = false
	for _, page in all do
		local rows = {}
		for _, sec in page.sections do
			for _, r in sec.rows do
				-- A bot's rows are alike but for its name, so they show only on their own page.
				if r.key and string.find(string.lower(r.label .. " " .. (r.hint or "") .. " " .. sec.title .. " " .. page.label), query, 1, true) then
					table.insert(rows, r)
				end
			end
		end
		if #rows > 0 then
			any = true
			section(S, doc, "f-" .. page.id, page.label, rows)
		end
	end
	if not any then
		local none = kit.el(doc, "none", "div", { class = "pf-none", role = "status" })
		kit.el(none, "t", "div", { class = "t", text = "No settings match “" .. S.prefs.query .. "”" })
	end
end

function prefs.draw(S: any, root: any, handlers: any)
	local model = S.model
	local p = S.prefs
	local function close(ui)
		S.send(ui, "settled", "")
	end
	local on = table.clone(handlers)
	on.dismiss = close
	on.click = function(ui, ev)
		if ev.target == prefs.ROOT then
			close(ui)
		else
			handlers.click(ui)
		end
	end
	local scrim = kit.el(root, prefs.ROOT, "div", {
		class = if model.settings.motion then "ompa-prefs" else "ompa-prefs still", tabindex = "-1",
		layer = LAYER, on = on,
	})
	kit.style(scrim, parts.LOOK)
	local card = kit.el(scrim, "card", "div", { class = "pf on sheet wide", role = "dialog", ["aria-label"] = "ompa settings" })

	local all = pages(S)
	local current = parts.find(all, p.page) or all[1]
	local query = string.lower(string.match(p.query, "^%s*(.-)%s*$") or "")

	local nav = kit.el(card, "nav", "nav", { class = "pf-nav" })
	local brand = kit.el(nav, "brand", "div", { class = "pf-brand" })
	kit.el(brand, "mark", "span", { class = "ompa-mark", ["aria-hidden"] = "true", svg = MARK })
	kit.el(brand, "t", "span", { class = "pf-brand-t", text = "ompa settings" })
	local find = kit.el(nav, "find", "div", { class = "pf-search" })
	parts.glyph(find, "i", "search", "ico")
	kit.field(find, "q", { type = "search", placeholder = "Search settings", value = p.query, ["aria-label"] = "Search settings",
		on = { input = function(ui, ev)
			p.query, p.sure = ev.value, nil
			S.redraw(ui)
		end } })
	local items = kit.el(kit.el(nav, "groups", "div", { class = "pf-groups" }), "items", "div", { class = "pf-items" })
	for _, page in all do
		local id = page.id
		local n = 0
		for _, sec in page.sections do
			for _, r in sec.rows do
				n += if r.key and model.settings[r.key] ~= model.prefs.defaults[r.key] then 1 else 0
			end
		end
		local here = query == "" and page == current
		local item = kit.button(items, id, { class = if here then "nav-row on" else "nav-row", ["aria-current"] = here,
			on = { click = function(ui)
				p.page, p.query, p.sure = id, "", nil
				S.view.field(ui, prefs.SEARCH, "")
				S.redraw(ui)
			end } })
		parts.glyph(item, "i", page.icon, "ico")
		kit.el(item, "t", "span", { class = "pf-txt", text = page.label })
		if n > 0 then
			kit.el(item, "n", "span", { class = "meta", text = tostring(n), ["aria-label"] = n .. " changed" })
		end
	end

	local shut = kit.button(card, "close", { class = "icon-btn pf-close", ["aria-label"] = "Close settings", title = "Close  esc", on = { click = close } })
	parts.glyph(shut, "i", "x", "ico")

	-- Another scroller for each page, so each starts at its top.
	local view = kit.el(card, if query == "" then "p-" .. current.id else "found", "div", { class = "pf-scroll" })
	local doc = kit.el(view, "doc", "div", { class = "pf-doc" })
	local head = kit.el(doc, "head", "header", { class = "pf-head" })
	kit.el(head, "t", "h1", { class = "pf-title", text = if query == "" then current.label else "Results" })
	if query ~= "" then
		found(S, doc, all, query)
		return
	end
	kit.el(head, "lead", "p", { class = "pf-lead", text = current.lead })
	for _, sec in current.sections do
		section(S, doc, "s-" .. sec.id, sec.title, sec.rows)
	end
end

return prefs
