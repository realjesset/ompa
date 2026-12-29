/**
 * The team behind the terminal on the front page: what `/bots` shows in omp, with bots that follow a script.
 * No model and no network: whatever is typed stays in this object.
 */
export type State = "ready" | "working" | "needs";

export interface Step {
	id: string;
	name: string;
	target: string;
	state: "running" | "done" | "stopped";
	out: string;
}

/** A piece of a reply. Text may hold `**strong**` and backticks. */
export type Part = string | { code: string } | { table: string[][] } | { bars: { label: string; value: number; text: string; tone: "bad" | "good" }[] };

export type Block =
	| { kind: "user"; id: string; text: string }
	| { kind: "say"; id: string; by: string; at: string; parts: Part[]; live: boolean }
	| { kind: "steps"; id: string; steps: Step[] }
	/** One line for what bots say to each other; opened, the words. */
	| { kind: "line"; id: string; title: string; text: string }
	| { kind: "note"; id: string; text: string };

export interface Ask {
	id: string;
	kind: "approval" | "question";
	title: string;
	/** What an approval would do, in full. */
	detail?: string;
	options: string[];
}

export interface Bot {
	id: string;
	name: string;
	role: string;
	runs: string;
	where: string;
	may: string;
	state: State;
	line: string;
	at: string;
	unread: number;
	ask?: Ask;
}

export interface Room {
	id: string;
	name: string;
	topic: string;
	line: string;
	unread: number;
	writing?: string;
}

export interface Routine {
	id: string;
	bot: string;
	name: string;
	task: string;
	when: string;
	next: string;
	on: boolean;
}

export interface View {
	bots: Bot[];
	room: Room;
	routines: Routine[];
	logs: Record<string, Block[]>;
	/** The open chat: a bot, the group or `routines`. */
	sel: string;
	/** On a narrow screen: the list, or the chat. */
	list: boolean;
	/** The form for a new bot is open. */
	making: boolean;
	notice?: string;
	/** Said aloud by screen readers. */
	news: string;
	/** Suggestions already taken. */
	used: string[];
}

export const ROUTINES = "routines";
export const ROOM = "104-days";
const MOST_BOTS = 8;

let ids = 0;
const nextId = (): string => `d${ids++}`;

/** Thrown inside a script whose bot was stopped, or whose demo was started over. */
class Stopped extends Error {}

export class Team {
	#view: View;
	#listeners = new Set<() => void>();
	/** Each bot does one thing after another. */
	#queues = new Map<string, Promise<unknown>>();
	#stops = new Map<string, AbortController>();
	#answers = new Map<string, (answer: string) => void>();
	#round = 0;
	#began = 0;

	constructor(
		readonly first: () => View,
		/** What the bots are at when the page opens. */
		readonly opening: (team: Team) => void,
	) {
		this.#view = first();
	}

	readonly view = (): View => this.#view;
	readonly subscribe = (listener: () => void): (() => void) => {
		this.#listeners.add(listener);
		return () => this.#listeners.delete(listener);
	};

	set(change: Partial<View>): void {
		this.#view = { ...this.#view, ...change };
		for (const listener of this.#listeners) listener();
	}

	start(): void {
		this.#began = Date.now();
		this.opening(this);
	}

	startOver(): void {
		this.#round++;
		for (const stop of this.#stops.values()) stop.abort();
		this.#queues.clear();
		this.#stops.clear();
		this.#answers.clear();
		this.set({ ...this.first(), notice: undefined, news: "The demo started over" });
		this.start();
	}

	/** The time in the demo: it is 19:36 in Danville when the page opens. */
	clock(): string {
		const minutes = 19 * 60 + 36 + Math.floor((Date.now() - this.#began) / 60_000);
		return `${String(Math.floor(minutes / 60) % 24).padStart(2, "0")}:${String(minutes % 60).padStart(2, "0")}`;
	}

	bot(id: string): Bot | undefined {
		return this.#view.bots.find(bot => bot.id === id);
	}

	name(id: string): string {
		return this.bot(id)?.name ?? (id === ROOM ? this.#view.room.name : "Routines");
	}

	change(id: string, change: Partial<Bot>): void {
		this.set({ bots: this.#view.bots.map(bot => (bot.id === id ? { ...bot, ...change } : bot)) });
	}

	room(change: Partial<Room>): void {
		this.set({ room: { ...this.#view.room, ...change } });
	}

	// ─── Looking around ───────────────────────────────────────────────────

	get chats(): string[] {
		return [...this.#view.bots.map(bot => bot.id), ROOM, ROUTINES];
	}

	open(id: string): void {
		this.set({ sel: id, list: false, making: false, notice: undefined });
		this.#read(id);
	}

	#read(id: string): void {
		if (this.bot(id)?.unread) this.change(id, { unread: 0 });
		if (id === ROOM && this.#view.room.unread) this.room({ unread: 0 });
	}

	/** Whether what comes in `id` now is seen. */
	#seen(id: string): boolean {
		return this.#view.sel === id && !(this.#view.list && matchMedia("(width < 48rem)").matches);
	}

	/** The next chat that waits for the user, else the next with something unread. */
	nextWaiting(): string | undefined {
		const { bots, room, sel } = this.#view;
		const chats = [...bots.map(bot => ({ id: bot.id, waits: bot.ask !== undefined, unread: bot.unread })), { id: ROOM, waits: false, unread: room.unread }];
		const at = chats.findIndex(chat => chat.id === sel);
		const round = [...chats.slice(at + 1), ...chats.slice(0, Math.max(0, at))];
		return (round.find(chat => chat.waits) ?? round.find(chat => chat.unread > 0))?.id;
	}

	// ─── The chats ────────────────────────────────────────────────────────

	put(chat: string, block: Block): void {
		const { logs } = this.#view;
		this.set({ logs: { ...logs, [chat]: [...(logs[chat] ?? []), block] } });
	}

	patch(chat: string, id: string, change: (block: Block) => Block): void {
		const { logs } = this.#view;
		this.set({ logs: { ...logs, [chat]: (logs[chat] ?? []).map(block => (block.id === id ? change(block) : block)) } });
	}

	/** A chat has something new to read. */
	arrived(chat: string, line: string): void {
		const seen = this.#seen(chat);
		const at = this.clock();
		if (chat === ROOM) this.room({ line, unread: seen ? 0 : this.#view.room.unread + 1 });
		else this.change(chat, { line, at, unread: seen ? 0 : (this.bot(chat)?.unread ?? 0) + 1 });
		if (!seen) this.set({ news: `New message in ${this.name(chat)}` });
	}

	// ─── Work ─────────────────────────────────────────────────────────────

	/** Has `id` do `job` once it is done with what it is at. Resolves to how that ended; "gone" when the demo started over. */
	run(id: string, job: (turn: Turn) => Promise<void>): Promise<"done" | "stopped" | "gone"> {
		const round = this.#round;
		const task = (this.#queues.get(id) ?? Promise.resolve()).then(async () => {
			if (round !== this.#round) return "gone" as const;
			const stop = new AbortController();
			this.#stops.set(id, stop);
			this.change(id, { state: "working" });
			try {
				await job(new Turn(this, id, stop.signal));
			} catch (error) {
				if (!(error instanceof Stopped)) throw error;
				if (round !== this.#round) return "gone" as const;
				this.#settle(id);
				return "stopped" as const;
			}
			this.change(id, { state: "ready", ask: undefined });
			return "done" as const;
		});
		this.#queues.set(id, task);
		return task;
	}

	/** Leaves nothing half done in the chat of a stopped bot. */
	#settle(id: string): void {
		const { logs } = this.#view;
		for (const chat of [id, ROOM]) {
			for (const block of logs[chat] ?? []) {
				if (block.kind === "say" && block.live && block.by === this.name(id)) this.patch(chat, block.id, now => ({ ...now, live: false }) as Block);
				if (block.kind === "steps" && chat === id) this.patch(chat, block.id, now => (now.kind === "steps" ? { ...now, steps: now.steps.map(step => (step.state === "running" ? { ...step, state: "stopped" } : step)) } : now));
			}
		}
		if (this.#view.room.writing === id) this.room({ writing: undefined });
		this.put(id, { kind: "note", id: nextId(), text: "Stopped" });
		this.change(id, { state: "ready", ask: undefined, line: "Stopped" });
	}

	stop(id: string): void {
		if (this.bot(id)?.state === "ready") this.set({ notice: `${this.name(id)} isn't doing anything` });
		else this.#stops.get(id)?.abort();
	}

	/** Holds a script until the user has answered. */
	waitFor(ask: Ask, signal: AbortSignal): Promise<string> {
		return new Promise((resolve, reject) => {
			this.#answers.set(ask.id, resolve);
			signal.addEventListener("abort", () => (this.#answers.delete(ask.id), reject(new Stopped())), { once: true });
		});
	}

	answer(bot: string, answer: string): void {
		const ask = this.bot(bot)?.ask;
		if (!ask) return;
		this.change(bot, { ask: undefined, state: "working" });
		this.#answers.get(ask.id)?.(answer);
		this.#answers.delete(ask.id);
	}

	/** Adds a bot; undefined, with a notice, when it can't. */
	hire(name: string, role: string): Bot | undefined {
		const id = name.toLowerCase().replace(/[^\p{L}\p{N}]+/gu, "-").replace(/^-|-$/g, "");
		const taken = !id || id === ROOM || id === ROUTINES || this.bot(id);
		const problem = taken ? (id ? `There is already a ${name}` : "A name needs a letter or a number") : this.#view.bots.length >= MOST_BOTS ? "That's a full house for a demo. omp has room for more" : undefined;
		if (problem) {
			this.set({ notice: problem });
			return undefined;
		}
		const bot: Bot = { id, name, role, runs: "claude-opus-5-5", where: "Kiri container", may: "", state: "ready", line: role, at: this.clock(), unread: 0 };
		this.set({ bots: [...this.#view.bots, bot], logs: { ...this.#view.logs, [id]: [] } });
		return bot;
	}
}

const calm = (): boolean => matchMedia("(prefers-reduced-motion: reduce)").matches;
const plain = (part: Part): string => (typeof part === "string" ? part.replace(/\*\*|`/g, "") : "");

/** One bot at work: every call shows in its chat, and throws once the bot is stopped. */
export class Turn {
	constructor(
		readonly team: Team,
		readonly id: string,
		readonly signal: AbortSignal,
	) {}

	wait(ms: number): Promise<void> {
		return new Promise((resolve, reject) => {
			if (this.signal.aborted) return reject(new Stopped());
			const timer = setTimeout(resolve, ms);
			this.signal.addEventListener("abort", () => (clearTimeout(timer), reject(new Stopped())), { once: true });
		});
	}

	/** Steps one after another in one block, each with the time it takes. */
	async steps(...steps: [name: string, target: string, ms: number, out?: string][]): Promise<void> {
		const block = nextId();
		this.team.put(this.id, { kind: "steps", id: block, steps: [] });
		const change = (to: (steps: Step[]) => Step[]): void => this.team.patch(this.id, block, now => (now.kind === "steps" ? { ...now, steps: to(now.steps) } : now));
		for (const [name, target, ms, out = ""] of steps) {
			const id = nextId();
			change(had => [...had, { id, name, target, state: "running", out: "" }]);
			await this.wait(ms);
			change(had => had.map(step => (step.id === id ? { ...step, state: "done", out } : step)));
		}
		await this.wait(250);
	}

	/** Says `parts` as a model does, a few words at a time. */
	async say(...parts: Part[]): Promise<void> {
		await this.sayIn(this.id, ...parts);
	}

	async sayIn(chat: string, ...parts: Part[]): Promise<void> {
		const { team } = this;
		const id = nextId();
		const by = team.name(this.id);
		await this.wait(500);
		const said = plain(parts[0] ?? "").replace(/\s+/g, " ");
		if (calm()) team.put(chat, { kind: "say", id, by, at: team.clock(), parts, live: false });
		else {
			team.put(chat, { kind: "say", id, by, at: team.clock(), parts: [], live: true });
			const show = (shown: Part[], live = true): void => team.patch(chat, id, block => (block.kind === "say" ? { ...block, parts: shown, live } : block));
			for (const [i, part] of parts.entries()) {
				const before = parts.slice(0, i);
				if (typeof part === "string") {
					const words = part.split(/(?<=\s)/);
					for (let at = 2; at < words.length; at += 2) {
						show([...before, words.slice(0, at).join("")]);
						await this.wait(45);
					}
				}
				show([...before, part]);
				await this.wait(150);
			}
			show(parts, false);
		}
		team.arrived(chat, chat === ROOM ? `${by}: ${said}` : said);
	}

	line(title: string, text: string): void {
		this.team.put(this.id, { kind: "line", id: nextId(), title, text });
	}

	/** Asks the user; the bot rests until there is an answer. */
	async ask(ask: Omit<Ask, "id">): Promise<string> {
		if (this.signal.aborted) throw new Stopped();
		const open = { ...ask, id: nextId() };
		const what = ask.kind === "approval" ? "needs your OK" : "has a question";
		this.team.change(this.id, { state: "needs", ask: open, at: this.team.clock() });
		this.team.set({ news: `${this.team.name(this.id)} ${what}` });
		return this.team.waitFor(open, this.signal);
	}

	/** Hands `text` to another bot. It works on that by itself; what comes of it is a new turn. */
	send(to: string, text: string): void {
		this.line(`${this.team.name(this.id)} messaged ${this.team.name(to)}`, text);
	}
}

export const block = {
	user: (text: string): Block => ({ kind: "user", id: nextId(), text }),
	note: (text: string): Block => ({ kind: "note", id: nextId(), text }),
};
