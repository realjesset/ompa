<p align="center">
  <img src="site/media/banner.svg" alt="ompa: a team of bots for your terminal" width="100%">
</p>

**ompa** (omp-agents) puts a small team of bots inside [Tern](https://stencil.so/tern). Tell a bot what you want done. It gives the work to coding agents in Tern tabs, checks what they did, and asks you only what is yours to decide. It runs on [omp](https://omp.sh), with the models you are already signed in to.

![Foreman hands three tasks to three workers, checks them and reports back](site/media/hand-off.gif)

<sub>A real run on a small demo project, sped up.</sub>

- [Install](#install)
- [What it does](#what-it-does)
- [Keys and commands](#keys-and-commands)
- [Settings](#settings)
- [Permissions](#permissions)
- [Your data](#your-data)
- [Problems](#problems)
- [Working on ompa](#working-on-ompa)

## Install

You need a Mac with [Tern](https://stencil.so/tern) and git.

**1. Get omp**, if `omp` isn't on your machine yet, and run it once to sign in to a model:

```sh
curl -fsSL https://omp.sh/install | sh
omp
```

**2. Add ompa to Tern:**

```sh
tern plugin install github.com/realjesset/ompa/plugin
```

**3. Open it.** Click the two people at the top right of Tern, or press <kbd>⌘</kbd><kbd>⌥</kbd><kbd>B</kbd>. Choose Foreman and say what you want done.

You can also paste the source `github.com/realjesset/ompa/plugin` into Tern's **Settings › Plugins › Install…**

### Or let an agent install it

Paste this into omp, Claude Code or any agent with a shell:

```text
Install the ompa plugin for the Tern terminal on this Mac.
1. Run `tern --version`. If tern is missing, stop and tell me to get it from https://stencil.so/tern.
2. Run `omp --version`. If omp is missing, ask me before running: curl -fsSL https://omp.sh/install | sh
3. Run: tern plugin install github.com/realjesset/ompa/plugin
4. Run `tern plugin list` and check that ompa says "ready". If it doesn't, show me what it printed.
5. Tell me to press Cmd+Option+B in Tern, and to run `omp` once if I haven't signed in to a model.
```

### Update and remove

```sh
tern plugin install github.com/realjesset/ompa/plugin --force   # newest version, keeps your bots
tern plugin remove ompa                                         # keeps your data, see "Your data"
```

## What it does

### Hands out work, then checks it

A bot splits a job into tasks and shows you all of them on one card. Allow it once and each task starts in a Tern tab of its own. You can open any tab, watch, and type. When a worker stops, the bot reads the result, checks it, and sends it back if it isn't right. It settles technical questions itself; the ones about your product, money or access come to you as buttons.

### Works as a team

![Foreman adds two bots, asks one about a file, and both fix it in a group](site/media/teamwork.gif)

<sub>A real run on a small demo project, sped up.</sub>

- **Add bots by asking.** "I need a bot that fixes bugs and one that reviews security" shows one card with all of them. Allow it once and they are on the team. Or press **+**.
- **Bring one in with <kbd>@</kbd>.** Type `@` in a chat, pick a bot, and say what you want to know. The bot you are talking to writes to it in its own words and goes on with the answer.
- **See what they said, if you want to.** The exchange is one small tag in both chats, "Foreman messaged Security Review". Click it to read the message, the steps and the answer.
- **Groups.** Press **+** and choose **Group**, or let a bot open one when several have to work something out; you approve it. You see only what they say there. What they do stays in their own chats, folded. Write to everyone, call one with `@`, or let them hand work to each other the same way. `@you` means they need you.

A bot does one thing at a time: a message from another bot waits until it is free, and yours always goes first. An answer that needs a worker, another bot or a decision of yours is sent once that is done. No bot can say yes for you: a step that needs your OK still does, whoever asked for it.

After 10 messages in a row between bots they stop until you say something. Change the number, or turn it all off, in the settings under **Teamwork**.

### Works on a schedule

![The Routines tab: four routines with their times and last runs](site/media/routines.png)

Say "every weekday at 9, check my projects for failing tests" in a chat and approve the card, or add one yourself under **Routines**. A routine wakes its bot at a time on the days you pick, or every so often, in the same conversation. You can run it now, pause it or change it there.

Routines run while your Mac is awake, also with Tern's window closed. One that was due while it slept runs once when it wakes. After a restart of your Mac they run again once Tern has started: turn on **Start at login** under Tern's **Settings › Sessions › Daemon** to have that happen by itself.

### Goes on without a window

Bots live in Tern's background service, not in its window. Close the window or quit Tern in the middle of a task, and the bot finishes; its answer is there when you come back. Only work in tabs needs a window to start.

### Comes along on your phone

<img src="site/media/phone.png" alt="A bot's chat at phone size: a routine's report, a fix, and a question with two buttons" width="280">

<sub>The chat at phone size, drawn by Tern on a Mac, with made-up messages.</sub>

Every bot also has an ordinary Tern chat, in a session named **ompa**. Pair [Tern's phone app](https://stencil.so/tern) with your Mac (**Connect from mobile…** in the command palette), open that session, and each bot and group is a tab: write to it, allow or deny what it wants to do, answer its questions, stop it. Tern's own notifications tell you when a bot waits. Characters, routines and settings stay on the Mac, though a bot adds a routine, another bot or a group if you ask it to.

On the Mac you can leave that session alone: opening it takes you to the bot's own screen. Turn it off in ompa's settings, under **Chat**.

### Stays out of the way

![The team list slides in beside a terminal and a bot opens](site/media/team.gif)

The team list sits beside your terminals and shows who is working and who needs you. Click a bot to open its chat over the terminals, and close it to go back to where you were.

### Remembers

![Jumping between messages in a chat of 12,000 messages](site/media/traverse.gif)

<sub>A made-up chat of 12,000 messages.</sub>

Every bot has one conversation that survives restarts. The marks beside the scrollbar are the messages you sent: rest on one to read it, click it to go there, or step through them with <kbd>⌘</kbd><kbd>↑</kbd> and <kbd>⌘</kbd><kbd>↓</kbd>. Older messages load as you scroll, so a long chat stays quick.

### Has a character

Each bot has a `SOUL.md`: who it is, how it talks, what it avoids. Edit it under **Character**. New bots start with one written from what you typed in the New bot dialog.

## Keys and commands

| Key | Does |
| --- | --- |
| <kbd>⌘</kbd><kbd>⌥</kbd><kbd>B</kbd> | Show or hide the team |
| <kbd>⌃</kbd><kbd>N</kbd> | New bot or group |
| <kbd>@</kbd> | In a message: bring in a bot. <kbd>↑</kbd> <kbd>↓</kbd> choose, <kbd>⏎</kbd> or <kbd>⇥</kbd> take it |
| <kbd>⌃</kbd><kbd>L</kbd> | Show or hide the list beside a chat |
| <kbd>⌘</kbd><kbd>↑</kbd> / <kbd>⌘</kbd><kbd>↓</kbd> | The message you sent before or after |
| <kbd>⏎</kbd> | Send. In an empty message: allow the step that waits |
| <kbd>⇧</kbd><kbd>⏎</kbd> | New line |
| <kbd>⌘</kbd><kbd>V</kbd> | Paste text or a picture |
| <kbd>esc</kbd> | Close the open menu, picker or dialog |

| Type in a chat | Does |
| --- | --- |
| `/settings` | Opens the settings |
| `/context` | Shows how full the bot's context is |

**ompa settings…** is also in Tern's command palette.

## Settings

![The settings: search, pages, switches and menus](site/media/settings.gif)

| Page | What is there | Default |
| --- | --- | --- |
| Chat | Show the team at startup | off |
| | Animations | on |
| | Show bots in Tern's phone app | on |
| | Enter allows a waiting step | on |
| | Steps shown before a long run folds | 3 |
| Notifications | When a bot needs you | on |
| | When a bot is done | off |
| | When a routine ran | on |
| | Sound | on |
| New bots | Model, thinking, permissions, tabs or helpers | omp's default, medium, ask before writes, tabs |
| Workers | Most at once, for each bot | 12 |
| | Reuse open sessions | on |
| | Model and thinking | omp's defaults |
| Teamwork | Bots may message each other | on |
| | Messages in a row before you have to say something | 10 |
| Your bots | Permissions, clear chat, delete a bot or group | |
| About | Version, update command, data folder, restore defaults | |

A dot marks what you changed, with **Reset** beside it.

## Permissions

A bot runs as you, on your whole machine. It is not in a sandbox. What it may do without asking is set for each bot:

| Permission | The bot |
| --- | --- |
| Ask before writes | Reads and looks around freely. Every change, and every command that isn't a plain look, asks first |
| Ask for everything | Asks before commands, changes and every message to a worker |
| Read only | Has no tools that change anything and starts no workers |

A routine works under the same permission as its bot. When a step needs your OK and you are away, the bot waits, and tells you here and on your phone.

Workers are ordinary omp sessions and follow **your own omp settings**, not the bot's permission. ompa tells them not to push, delete, publish or message anyone unless you agreed, but that is an instruction, not a lock. If omp runs commands without asking on your machine, so do the workers.

## Your data

Chats, settings and characters stay on your Mac, in Tern's data folder for the plugin. **Settings › About › Open folder** shows it.

| | |
| --- | --- |
| `bots.db` | Chats, groups, routines and settings (SQLite) |
| `souls/<bot>/SOUL.md` | Characters |
| `agents/<bot>/` | omp's own session files and the briefs given to workers |
| `images/` | Pasted pictures, deleted after a day |

ompa has no server and sends nothing anywhere itself. Your messages go to the model providers you set up in omp. Removing the plugin keeps this folder, so delete it by hand to start over.

## Problems

| You see | Do this |
| --- | --- |
| "omp isn't installed on this Mac" | Install omp, run `omp` once to sign in, and send the message again |
| "That request failed" | The model provider refused. Run `omp` in a terminal to see whether it works there |
| "Open in another window" | Your bots show in one Tern window at a time. **Show them here** moves them over |
| A routine didn't run | Was the Mac asleep, or not started? It runs once when the Mac is awake and Tern has started |
| No **ompa** session on the phone | Open Tern's window on the Mac once: it creates the session. Check **Show bots in Tern's phone app** in ompa's settings, under **Chat** |
| "The Bots panel stopped" | Tern stops any plugin panel that takes longer than 50 ms, which a very busy Mac can cause. **Reload** brings the chat back; only unsent text is lost |
| No Bots button | `tern plugin list` shows whether ompa loaded, and why not |

Anything else: [open an issue](https://github.com/realjesset/ompa/issues) with what `tern --version`, `omp --version` and `tern plugin list` print.

### Known limits

- macOS only.
- The phone shows the chats, not characters, routines or settings.
- Tern has no hidden sessions: **ompa** still appears in its session list on the Mac.
- Bots can start work in tabs only while a Tern window is open.
- In a group, a step that needs your OK shows in the chat of the bot that wants it. The group says who waits and takes you there.
- Every turn of a bot in a group or an exchange is a model request of its own. A message to a whole group asks each member once.
- Each running bot and each worker is an omp process of a few hundred MB.
- Tern stops a panel whose update takes over 50 ms, which can happen on a badly overloaded Mac. Press **Reload** there, then **Show my bots**: the bots kept working, and only unsent text is gone.

## Working on ompa

```sh
git clone https://github.com/realjesset/ompa && cd ompa
tern plugin link plugin     # loads it from here; saving a file reloads it
tern plugin unlink ompa     # when you are done
```

If you installed ompa before, run `tern plugin remove ompa` first.

```text
plugin/            what gets installed, nothing else
  plugin.toml      name, version, entry points
  host.luau        the controller, in Tern's daemon: owns the team, runs the bots
  window.luau      the window half: shows the panel, opens tabs for workers
  desk.luau        the line between the two
  post.luau        messages between bots, groups, and the tools for both
  tags.luau        how `@` names are read
  routines.luau    the schedule, and the tools a bot uses to change it
  phone.luau       the chats the phone app shows
  agent.luau       a bot's omp process (omp --mode rpc)
  workers.luau     the agents in Tern tabs, and the tools a bot runs them with
  store.luau       saving, in SQLite (db.luau runs the Mac's own sqlite3)
  settings.luau    the settings and their defaults
  guide.md         what every bot is told about its job
  souls/           the characters bots start with
  panel.luau       the screens; chat, cards, composer, tagger, picker, pages and prefs draw the parts
  ompa.css         all styles, on Tern's own colors
site/              ompa.dev, a static page, and the pictures used here
```

**To add a setting:** give it a default in `settings.luau`, a row in `prefs.luau`, and read it with `settings.get`.

**To release:** raise `version` in `plugin/plugin.toml` and push to `main`. Installing always takes the tip of `main`, so keep it working.

## License

[MIT](LICENSE)
