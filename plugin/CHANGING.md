# Changing ompa

ompa is a plugin for the Tern terminal, written in Luau. You have a copy of all of it here. Change only what the user asked for, as little as does it.

## How it goes
1. Find the place: the list below, then `grep`.
2. Edit the files here. Follow the code around them: same names, same helpers, tabs, a comment only for what isn't obvious.
3. `ompa_check` tells you what changed and whether it reads as code.
4. `ompa_apply` shows the user the difference. After their yes it is tried in a hidden Tern, installed, and ompa restarts. If it does not start, the version before comes back and you are told why.

Every update of ompa brings the user's changes along by merging, line by line. So small changes in few places last, and rewriting or reformatting files breaks them at the next update. If an update left changes aside, `ompa_changes` shows them: take a fresh `ompa_source`, make them again there, check and apply.

## Often there is something smaller
A new ability for the bots is usually a skill or a tool (`skill_save`, `tool_save`): no restart, no approval, and updates never touch them. Change ompa for what the user sees, or for what every bot must be given.

## Where things are
- `ompa.css`: all looks. Use its variables, never fixed colors: people have light and dark themes.
- `panel.luau` the frame and the bot list, `chat.luau` the messages, `cards.luau` approvals and event lines, `composer.luau` the message box, `pages.luau` characters, routines and the New bot dialog, `prefs.luau` the settings, `parts.luau` buttons and avatars.
- `settings.luau`: a setting is a default there, a row in `prefs.luau`, and `settings.get` where it counts.
- `guide.md`, `space.md`, `learn.md`: what bots are told. `souls/`: the characters they start with.
- `host.luau` runs the bots, `agent.luau` one bot's omp, `post.luau` messages between bots, `workers.luau` agents in tabs, `routines.luau` the schedule, `place.luau` where bots work, `grow.luau` skills, tools and changes like this one.

## Rules
- Files that draw (`panel`, `chat`, `cards`, `composer`, `pages`, `prefs`, `parts`, `picker`, `tagger`, `md`, `images`, `toggle`) have 50 ms for each update, see only the model `host.luau` sends, and can't read files or start programs.
- Use only Tern functions that appear in this code. There is no way to look others up from your space; `browser` can read Tern's docs if they are online.
- Leave these alone: what an approval covers, `bin/place.sh`, `bin/place.sb`, `bin/border.sh`, `bin/evolve.sh` and `grow.luau`. They keep the user safe. If they ask for a change there, say plainly what it opens up before you do it.
- Leave `version` in `plugin.toml` as it is.
- An icon that Tern doesn't have stops the whole screen when it is drawn, and the trial may not see it. These exist: logo, tern, pi-mark, arrow-up, arrow-down, arrow-left, arrow-right, back, forward, chev, chev-r, chev-up, corner-down-right, expand, shrink, minimize, fit, zoom-in, zoom-out, more, grip, compass, check, x, x-circle, warn, info, help, bell, shield, shield-alert, slash, slash-circle, lock, key, key-round, plus, minus, clock, timer, doc, file, file-code, file-image, file-pdf, file-plus, files, folder, folder-go, folder-minus, folder-open, folder-plus, markdown, note, clipboard, save, inbox, image, newspaper, trash, branch, commit, merge, rebase, pull, push, fetch, stash, cherry, diff, unified, split, split-down, revert, history, play, pause, stop, rewind, fast-forward, frame-next, frame-prev, repeat, redo, undo, run, reel, mic, wave, vibrate, power, send, share, open, download, copy, scissors, bold, italic, underline, type, align-left, align-center, align-right, align-justify, pen, eraser, wand, cursor, selection, path-insert, prompt, vector, blur, ink, palette, columns, grid, sidebar, tabs-h, tabs-v, dock-up, dock-down, dock-left, dock-right, pip, pip-tl, pip-tr, pip-bl, pip-exit, layers, stack, kanban, canvas, diagram, flow, peek, tree, box, eye, eye-off, terminal, code, braces, binary, bug, cpu, database, server, laptop, monitor, gauge, activity, chart, plug, puzzle, wrench, gear, sliders, stethoscope, hash, tag, link, globe, broadcast, search, funnel, funnel-x, sort-x, swap, list, list-checks, pin, keyboard, user, users, message, brain, sparkle, lightbulb, bolt, flame, rocket, moon, sun, cart, footprints, scale, log-in, log-out.
