<p align="center">
  <img src="site/public/media/banner.svg" alt="ompa: a team of agents for your omp terminal" width="100%">
</p>

**ompa** (omp-agents) gives [omp](https://omp.sh) a small team of bots. Tell one what you want done. It does the work in a container of its own, away from your files, asks the others when it needs them, and comes to you only with what is yours to decide. They keep going when you close the terminal, with the models you are already signed in to.

<img src="site/public/media/omp-chat.png" alt="The bots' screen in an omp terminal: the team on the left, a chat with a table, code and a figure on the right" width="100%">

<sub>Made-up bots and messages, in an ordinary terminal.</sub>

Working in [Tern](https://stencil.so/tern)? ompa has a [screen for it](#in-tern) too: the same bots and the same chats, with tabs you can watch.

**ompa creates ompa.** Everything here is self-made by ompa's own AI agent.

- [Install](#install)
- [What it does](#what-it-does)
- [In Tern](#in-tern)
- [Keys and commands](#keys-and-commands)
- [Settings](#settings)
- [Permissions](#permissions)
- [Your data](#your-data)
- [Problems](#problems)
- [Working on ompa](#working-on-ompa)

## Install

**1. Get omp**, if `omp` isn't on your machine yet, and run it once to sign in to a model:

```sh
curl -fsSL https://omp.sh/install | sh
omp
```

**2. Add ompa:**

```sh
omp plugin install github:realjesset/ompa
```

**3. Open it.** Start `omp` and type `/bots`, or press <kbd>ctrl</kbd><kbd>alt</kbd><kbd>B</kbd>. Say hello to Monogram and tell it what you want done.

For Tern, there is one more line, and it is enough by itself:

```sh
tern plugin install github.com/realjesset/ompa/plugin
```

It puts ompa into omp when it starts, from the same version, then adds its screen. Click the two people at the top right of Tern, or press <kbd>⌘</kbd><kbd>⌥</kbd><kbd>B</kbd>.

### Or let an agent install it

Paste this into omp, Claude Code or any agent with a shell:

```text
Install ompa, a team of bots for the omp coding agent.
1. Run `omp --version`. If omp is missing, ask me before running: curl -fsSL https://omp.sh/install | sh
2. Run: omp plugin install github:realjesset/ompa
3. Run `omp plugin list` and check that ompa is in it. If it isn't, show me what it printed.
4. Run `tern --version`. If I have Tern, also run: tern plugin install github.com/realjesset/ompa/plugin
5. Tell me to start `omp` and type /bots, and to sign in to a model there if I haven't.
```

### Update and remove

```sh
omp plugin upgrade ompa        # newest version, keeps your bots
omp plugin uninstall ompa      # keeps your data, see "Your data"

tern plugin install github.com/realjesset/ompa/plugin --force    # the same for Tern; brings omp's half along
tern plugin remove ompa
```

If you had bots start at login, turn that off in `/settings` before you remove ompa.

**Coming from ompa 0.5?** Your bots, their memory, groups, routines, characters and settings move into omp the first time Tern opens the new version. What 0.5 kept stays where it was. Routines that were to run only once arrive paused, since there are only repeating ones now, and work still open in tabs stays an ordinary Tern tab. Bots can't change ompa itself any more.

## What it does

### Works in a space of its own

Every bot gets its own small computer inside yours. In there it installs, tries and breaks what it likes. It can't see or touch your files.

- **It uses the container app you already have:** OrbStack, Kiri, Dory, Docker, Colima, Rancher Desktop or Podman, and starts it when needed. On a Mac with none of them, a bot works in a sandbox around one folder instead.
- **What crosses the border asks you first.** It asks to look into one folder, read only unless the card says otherwise, and it asks before it puts a result on your computer. Your home folder as a whole, hidden folders and `~/Library`, where settings and keys live, stay closed even if you say yes. A file it replaces is kept.
- **It browses without your sign-ins.** Public pages open in `agent-browser` or Ardia if you have one of them, else in a browser inside the container. Addresses on your own network stay closed.
- **It has helpers.** For bigger work it starts agents that work in the same space and see no more than it does.
- **It can work on your computer itself** if you say so: `/where computer`. There it asks before each change.

### Asks you in the chat

<img src="site/public/media/omp-question.png" alt="A question in the omp terminal, with options and a field for an answer in your own words" width="100%">

A question comes up right over the message box, with the chat still in sight. Pick an answer or type your own. A step that needs your OK shows all of what it would do.

Paste a password or a key into a message and ompa offers to hide it: the bot can use it, and neither its model nor the chat ever has it.

### Works as a team

- **Add bots by asking.** "I need a bot that fixes bugs and one that reviews security" shows one card with all of them. Allow it once and they are on the team. Or press <kbd>ctrl</kbd><kbd>N</kbd>.
- **Bring one in with <kbd>@</kbd>.** Type `@` in a chat, pick a bot, and say what you want to know. The bot you are talking to writes to it in its own words and goes on with the answer.
- **See what they said, if you want to.** The exchange is one line in both chats, "Monogram messaged Irving". Open it to read the message and the answer.
- **Groups.** Open one with `/group`, or let a bot do it when several have to work something out; you approve it. Write to everyone, call one with `@`, or let them hand work to each other the same way. `@you` means they need you.

A bot does one thing at a time: a message from another bot waits until it is free, and yours always goes first. No bot can say yes for you: a step that needs your OK still does, whoever asked for it. After 10 messages in a row between bots they stop until you say something.

### Gets better with use

After a tricky job, or when you correct it, a bot saves a **skill**: a note on how something is done or how you like it. When it does the same thing twice, it makes a **tool**: a small script. The whole team shares both. A tool runs freely in a bot's own space; on your computer it always asks, and shows its script. `/learned` lists all of it, and forgets what you untick.

What they learn stays with the bots. Your other omp sessions never see it, so nothing a bot picked up on a web page ends up there.

### Works on a schedule

Say "every weekday at 9, check my projects for failing tests" in a chat and approve the card. A routine wakes its bot at a time on the days you pick, or every so often, in the same conversation. Under **Routines** in the list you can run it now, pause it or delete it.

Routines run while your computer is awake, also with every terminal closed. One that was due while it slept runs once when it wakes. To have them go on after a restart of your Mac, turn on **Start your bots when you log in** in `/settings`.

### Goes on without a terminal

The bots live in one quiet omp of their own, not in your terminal. Close it in the middle of a task and the bot finishes; its answer is there when you come back, in any terminal and in Tern. A line over omp's message box says who is at work and who waits for you. With nothing left to do, that omp ends by itself.

### Has a character

Each bot has a `SOUL.md`: who it is, how it talks, what it avoids. Edit it with `/soul`. New bots start with one written from what you typed when you made them.

## In Tern

![A bot hands three tasks to three workers, checks them and reports back](site/public/media/hand-off.gif)

<sub>A real run on a small demo project, sped up.</sub>

In [Tern](https://stencil.so/tern) the team sits beside your terminals and shows who is working and who needs you. It is only another screen: the bots, their chats and their settings are the ones you have in omp, at the same time.

![The team list slides in beside a terminal and a bot opens](site/public/media/team.gif)

What Tern adds:

- **Work in tabs you can watch.** A bot can split a job into tasks and show you all of them on one card. Allow it once and each task starts in a Tern tab of its own. Open any tab, watch, and type. When a worker stops, the bot reads the result, checks it, and sends it back if it isn't right. These workers run on your computer, not in the bot's space.
- **A long chat you can find your way in.** The marks beside the scrollbar are the messages you sent: rest on one to read it, click it to go there.
- **Your phone.** Every bot is also a chat in Tern's phone app. Pair it with your Mac (**Connect from mobile…** in the command palette) and open the session **ompa**: write, allow or deny a step, answer a question.

![A bot adds two more, asks one about a file, and both fix it in a group](site/public/media/teamwork.gif)

<sub>A real run on a small demo project, sped up.</sub>

## Keys and commands

In the omp terminal, on the bots' screen:

| Key | Does |
| --- | --- |
| <kbd>ctrl</kbd><kbd>alt</kbd><kbd>B</kbd> | Open the bots, from anywhere in omp |
| <kbd>↑</kbd> <kbd>↓</kbd> | Another chat, with nothing typed |
| <kbd>ctrl</kbd><kbd>G</kbd> | The next chat that waits for you |
| <kbd>ctrl</kbd><kbd>N</kbd> | New bot |
| <kbd>⏎</kbd> | Send. With nothing typed: open what the bot asks |
| <kbd>⇧</kbd><kbd>⇥</kbd> | Back to the question |
| <kbd>@</kbd> | Bring in a bot |
| <kbd>ctrl</kbd><kbd>O</kbd> | Show or fold every step |
| <kbd>ctrl</kbd><kbd>V</kbd> | Paste a picture; its hidden data is taken out first |
| <kbd>ctrl</kbd><kbd>C</kbd> | Clear what is typed, or stop the bot |
| <kbd>esc</kbd> | Back to omp |

| Type in a chat | Does |
| --- | --- |
| `/settings` | Teamwork, learning, browsing, and what new bots start with |
| `/new` | A new conversation; the old one stays in omp |
| `/stop` | Stops what the bot is doing |
| `/model`, `/effort` | Which model it runs on, and how hard it thinks |
| `/access ask`, `read` or `full` | What it may do without asking |
| `/where space` or `computer` | Where it works |
| `/folders` | Your folders that are open to it, to close them |
| `/soul` | Who it is |
| `/group` | Open a group |
| `/learned` | What the bots learned |
| `/remove <bot>` | Takes it off the team |

In Tern:

| Key | Does |
| --- | --- |
| <kbd>⌘</kbd><kbd>⌥</kbd><kbd>B</kbd> | Show or hide the team |
| <kbd>⌃</kbd><kbd>N</kbd> | New bot or group |
| <kbd>⌃</kbd><kbd>L</kbd> | Show or hide the list beside a chat |
| <kbd>⌘</kbd><kbd>↑</kbd> / <kbd>⌘</kbd><kbd>↓</kbd> | The message you sent before or after |
| <kbd>⏎</kbd> | Send. In an empty message: allow the step that waits |
| <kbd>esc</kbd> | Close what is open over the chat, then the chat: back to your terminal |

## Settings

`/settings` in any chat. They are the same in omp and in Tern.

| | Default |
| --- | --- |
| Bots may message each other | yes |
| Messages between them in a row before you have to say something | 10 |
| How they save skills and tools: by themselves, ask me first, not at all | by themselves |
| What bots in a container open public pages in | the best there is |
| Start your bots when you log in (Mac) | no |
| Steps shown before a run of them folds | 3 |
| Where a new bot works, and what it may do with your files | its own container, ask before changes |
| A new bot's model and thinking | omp's own |

A bot that another bot adds always starts in a container and asks before changes, whatever you set for your own.

Tern has a few more, for what only it has: animations, notifications, the phone, and how many workers a bot may run at once and on which model.

## Permissions

| `/access` | In a space of its own | On your computer |
| --- | --- | --- |
| `ask` | Does what it likes in there. Opening a folder and delivering a file ask | Reads freely. Every change and every command asks |
| `read` | The same in there; it can't change or deliver anything of yours | Can only look |
| `full` | As `ask` | Runs commands and changes files without asking |

A bot in its own space can use the internet, so what you let it read could leave your computer. Open the folder it needs, not more. A container is a strong wall but not a perfect one: don't use it to run software you know to be hostile.

A routine works under the same permission as its bot. When a step needs your OK and you are away, the bot waits.

Workers in Tern tabs are ordinary omp sessions and follow **your own omp settings**, not the bot's permission. If omp runs commands without asking on your machine, so do they.

## Your data

Everything is on your computer, in omp's folder:

| `~/.omp/agent/` | |
| --- | --- |
| `sessions/` | The bots' conversations, as ordinary omp sessions |
| `ompa/team.json` | The team, routines and settings |
| `ompa/bots/<bot>/` | Its character, and `space/`: what it has in its own space |
| `ompa/rooms/` | What was said in groups |
| `ompa/learned/` | Skills and tools |
| `ompa/removed/` | Folders of bots you took off the team |
| `ompa/engine.log` | What went wrong, if something did |

ompa has no server and sends nothing anywhere itself. Your messages go to the model providers you set up in omp. Photos lose their hidden data, such as where they were taken, before a model sees them. Removing the plugin keeps all of this, so delete `ompa/` by hand to start over.

## Problems

| You see | Do this |
| --- | --- |
| "No default model selected" | Run `omp` and sign in to a model |
| "The bots' engine did not start" | Look at the end of `~/.omp/agent/ompa/engine.log` |
| "This computer has no container app that ompa knows" | Install one of those [above](#works-in-a-space-of-its-own), or let the bot work on your computer with `/where computer` |
| "… did not start. Open it once" | The container app needs a first start or a sign-in by hand |
| "The bots run on a newer ompa" | This omp was open during an update. Restart it |
| A routine didn't run | Was the computer asleep, or restarted? See [Works on a schedule](#works-on-a-schedule) |
| No Bots button in Tern | `tern plugin list` shows whether ompa loaded, and why not |

Anything else: [open an issue](https://github.com/realjesset/ompa/issues) with what `omp --version` and `omp plugin list` print, and `tern plugin list` if you use Tern.

### Known limits

- Made and tested on macOS. The omp half should also run on Linux; starting at login and Tern's screen are for the Mac only.
- MCP servers you set up in omp are not available to a bot in a space of its own.
- The first page a bot opens inside its container takes a minute or two while the browser is installed there.
- A bot in a macOS sandbox, for want of a container app, has no `apt-get` and no root.
- Videos are sent as they are: only pictures have their hidden data taken out.
- A group takes text only. Send a picture to one bot.
- In a group, a step that needs your OK shows in the chat of the bot that wants it.
- Every turn of a bot in a group or an exchange is a model request of its own.

## Working on ompa

```sh
git clone https://github.com/realjesset/ompa && cd ompa
bun install
omp plugin link .              # omp loads it from here from its next start on
tern plugin link plugin        # the same for Tern, where saving a file reloads it
bun run check && bun run test
```

```text
src/               the omp plugin
  index.ts         /bots, its shortcut and the line over the message box
  launch.ts        starts the engine; connect.sh does it for screens that are not omp's
  engine/          the bots: one omp without a screen that every terminal and Tern talk to
    protocol.ts    what the engine and its screens say to each other
    team.ts        who is on the team, what each is at, and what waits
    session.ts     one bot's omp session
    space.ts       containers and the sandbox; space-tools.ts and browse.ts are what a bot has there
    learn.ts       skills and tools;  settings.ts, routines.ts, secrets.ts, photos.ts as they are called
    offers.ts      tools a screen brings along, such as Tern's tabs
  ui/              the screen in an omp terminal
plugin/            the Tern plugin: a screen over the same engine
test/              the engine end to end, with a model that does as it is told
site/              ompa.dev, built with Astro and shadcn/ui, and the pictures used here
```

**To release:** raise `version` in `package.json` and `plugin/plugin.toml`, which have to be the same, and push to `main`. Both plugins install from the tip of `main`, so keep it working.

## License

[MIT](LICENSE)
