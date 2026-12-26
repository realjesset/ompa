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
| <kbd>⌃</kbd><kbd>N</kbd> | New bot |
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
| | Enter allows a waiting step | on |
| | Steps shown before a long run folds | 3 |
| Notifications | When a bot needs you | on |
| | When a bot is done | off |
| | Sound | on |
| New bots | Model, thinking, permissions, tabs or helpers | omp's default, medium, ask before writes, tabs |
| Workers | Most at once, for each bot | 12 |
| | Reuse open sessions | on |
| | Model and thinking | omp's defaults |
| Your bots | Permissions, clear chat, delete bot | |
| About | Version, update command, data folder, restore defaults | |

A dot marks what you changed, with **Reset** beside it.

## Permissions

A bot runs as you, on your whole machine. It is not in a sandbox. What it may do without asking is set for each bot:

| Permission | The bot |
| --- | --- |
| Ask before writes | Reads and looks around freely. Every change, and every command that isn't a plain look, asks first |
| Ask for everything | Asks before commands, changes and every message to a worker |
| Read only | Has no tools that change anything and starts no workers |

Workers are ordinary omp sessions and follow **your own omp settings**, not the bot's permission. ompa tells them not to push, delete, publish or message anyone unless you agreed, but that is an instruction, not a lock. If omp runs commands without asking on your machine, so do the workers.

## Your data

Chats, settings and characters stay on your Mac, in Tern's data folder for the plugin. **Settings › About › Open folder** shows it.

| | |
| --- | --- |
| `bots.db` | Chats and settings (SQLite) |
| `souls/<bot>/SOUL.md` | Characters |
| `agents/<bot>/` | omp's own session files and the briefs given to workers |
| `images/` | Pasted pictures, deleted after a day |

ompa has no server and sends nothing anywhere itself. Your messages go to the model providers you set up in omp. Removing the plugin keeps this folder, so delete it by hand to start over.

## Problems

| You see | Do this |
| --- | --- |
| "omp isn't installed on this Mac" | Install omp, run `omp` once to sign in, and send the message again |
| "That request failed" | The model provider refused. Run `omp` in a terminal to see whether it works there |
| "Open in another window" | Your bots run in one Tern window at a time. Use that window, or close it and choose **Try again** |
| "The Bots panel stopped" | Tern stops any plugin panel that takes longer than 50 ms, which a very busy Mac can cause. **Reload** brings the chat back; only unsent text is lost |
| No Bots button | `tern plugin list` shows whether ompa loaded, and why not |

Anything else: [open an issue](https://github.com/realjesset/ompa/issues) with what `tern --version`, `omp --version` and `tern plugin list` print.

### Known limits

- macOS only.
- One Tern window at a time.
- The **Routines** tab is a preview. Bots can't run on a schedule yet.
- Each running bot and each worker is an omp process of a few hundred MB.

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
  window.luau      the controller: owns the team, runs the bots
  agent.luau       a bot's omp process (omp --mode rpc)
  workers.luau     the agents in Tern tabs, and the tools a bot runs them with
  store.luau       saving, in SQLite
  settings.luau    the settings and their defaults
  guide.md         what every bot is told about its job
  souls/           the characters bots start with
  panel.luau       the screens; chat, cards, composer, picker, pages and prefs draw the parts
  ompa.css         all styles, on Tern's own colors
site/              ompa.dev, a static page, and the pictures used here
```

**To add a setting:** give it a default in `settings.luau`, a row in `prefs.luau`, and read it with `settings.get`.

**To release:** raise `version` in `plugin/plugin.toml` and push to `main`. Installing always takes the tip of `main`, so keep it working.

## License

[MIT](LICENSE)
