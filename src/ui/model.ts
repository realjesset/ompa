/** What the bots screen shows, whatever draws it: the team, the open chat, the draft. */
import { type SessionEntry } from "@oh-my-pi/pi-coding-agent";
import type { ImageContent } from "@oh-my-pi/pi-ai";
import { batch, signal } from "@oh-my-pi/pi-tui";
import type { Ask, AskAnswer, BotView, News, Op, Ops, RoomLine, RoomView, TeamView } from "../engine/protocol";
import { DEFAULTS } from "../engine/settings";
import { tagOf } from "../engine/tags";
import { type Block, blocksOf, type LiveTool, roomBlocks } from "./blocks";
import type { Question } from "./question";

/** The engine, or sample data. */
export interface Link {
	ask<K extends Op>(op: K, params: Ops[K][0]): Promise<Ops[K][1]>;
}

export type Chat = BotView | RoomView;
export const ROUTINES = "routines";

/** Loaded per step back in time, and the most kept once the reader is at the end again. */
const PAGE = 60;
const KEEP = 120;

export interface Choice {
	id: string;
	label: string;
	note: string;
}

const COMMANDS: Choice[] = [
	{ id: "/new", label: "/new", note: "Start a new conversation; the old one stays in omp" },
	{ id: "/stop", label: "/stop", note: "Stop what it is doing" },
	{ id: "/model", label: "/model", note: "Which model it runs on" },
	{ id: "/effort", label: "/effort", note: "How hard it thinks" },
	{ id: "/access", label: "/access", note: "What it may do without asking: ask, read, full" },
	{ id: "/where", label: "/where", note: "Where it works: space, computer" },
	{ id: "/folders", label: "/folders", note: "Your folders that are open to it" },
	{ id: "/soul", label: "/soul", note: "Edit its character" },
	{ id: "/group", label: "/group", note: "Open a group" },
	{ id: "/learned", label: "/learned", note: "What your bots learned, to look at or forget" },
	{ id: "/settings", label: "/settings", note: "Teamwork, learning, browsing and new bots" },
	{ id: "/remove", label: "/remove", note: "Take it off the team" },
];

export class Model {
	readonly team = signal<TeamView>({ bots: [], rooms: [], routines: [], settings: DEFAULTS });
	readonly sel = signal<string>("monogram");
	readonly blocks = signal<readonly Block[]>([]);
	readonly more = signal(false);
	readonly draft = signal<{ text: string; cursor: number }>({ text: "", cursor: 0 });
	readonly images = signal<readonly ImageContent[]>([]);
	readonly expanded = signal(false);
	/** Folds the user turned the other way than `expanded`. */
	readonly turned = signal<ReadonlySet<string>>(new Set());
	/** On a narrow screen: the list, or the chat. */
	readonly list = signal(true);
	readonly notice = signal<string | undefined>(undefined);
	readonly choice = signal(0);
	readonly routine = signal(0);
	/** The names of the user's saved secrets, to complete `@s:`. */
	readonly secrets = signal<readonly string[]>([]);
	/** Pasted text with something secret in it, until the user has said what to do with that. */
	pasted: string | undefined;
	/** The open questions seen so far by their ask, with what was typed in them (see `question.tsx`); undefined for one that omp's dialogs ask. */
	readonly questions = new Map<string, Question | undefined>();
	/** First visible row as a block and an offset in it; undefined follows the end. */
	readonly anchor = signal<{ id: string; row: number } | undefined>(undefined);
	/** Where the last paint put things. */
	geometry: { ids: readonly string[]; starts: readonly number[]; total: number; height: number; top: number } = { ids: [], starts: [], total: 0, height: 1, top: 0 };
	#entries: SessionEntry[] = [];
	#lines: RoomLine[] = [];
	#partial: unknown = null;
	#tools = new Map<string, LiveTool>();
	#loading = false;
	#drafts = new Map<string, string>();
	#awaited: string | undefined;

	constructor(readonly link: Link) {}

	get chats(): Chat[] {
		const { bots, rooms } = this.team();
		return [...bots, ...rooms];
	}

	get chat(): Chat | undefined {
		return this.chats.find(chat => chat.id === this.sel());
	}

	/** The rows of the list, in order. */
	get rows(): string[] {
		return [...this.chats.map(chat => chat.id), ...(this.team().routines.length ? [ROUTINES] : [])];
	}

	get ask(): Ask | undefined {
		const chat = this.chat;
		return chat?.kind === "bot" ? chat.asks[0] : undefined;
	}

	async open(id: string): Promise<void> {
		const before = this.draft.peek().text;
		if (before) this.#drafts.set(this.sel.peek(), before);
		else this.#drafts.delete(this.sel.peek());
		const kept = this.#drafts.get(id) ?? "";
		this.#entries = [];
		this.#lines = [];
		this.#partial = null;
		this.#tools.clear();
		batch(() => {
			this.sel.set(id);
			this.blocks.set([]);
			this.more.set(false);
			this.anchor.set(undefined);
			this.turned.set(new Set());
			this.notice.set(undefined);
			this.draft.set({ text: kept, cursor: kept.length });
			this.images.set([]);
			this.choice.set(0);
		});
		await this.load(id);
	}

	/** Opens a chat just made, which the team's news may not have named yet. */
	async arrived(id: string): Promise<void> {
		this.list.set(false);
		if (this.chats.some(chat => chat.id === id)) return this.open(id);
		this.#awaited = id;
	}

	/** Reads the open chat. Watching first: what is said meanwhile comes as news and is merged by id. */
	async load(id = this.sel.peek()): Promise<void> {
		const chat = this.chats.find(chat => chat.id === id);
		await this.link.ask("watch", { to: chat ? id : null });
		if (!chat) return;
		if (chat.kind === "room") {
			const page = await this.link.ask("lines", { to: id, limit: PAGE });
			if (this.sel.peek() !== id) return;
			const known = new Set(page.items.map(line => line.id));
			this.#lines = [...page.items, ...this.#lines.filter(line => !known.has(line.id))];
			this.more.set(page.more);
		} else {
			const page = await this.link.ask("history", { to: id, limit: PAGE });
			if (this.sel.peek() !== id) return;
			const known = new Set(page.items.map(entry => entry.id));
			this.#entries = [...page.items, ...this.#entries.filter(entry => !known.has(entry.id))];
			this.more.set(page.more);
		}
		this.#build();
	}

	/** Another page of what came before, once the reader nears the top. */
	async older(): Promise<void> {
		const id = this.sel.peek();
		const chat = this.chat;
		if (this.#loading || !this.more.peek() || !chat) return;
		this.#loading = true;
		try {
			if (chat.kind === "room") {
				const page = await this.link.ask("lines", { to: id, before: this.#lines[0]?.id, limit: PAGE });
				if (this.sel.peek() !== id) return;
				this.#lines = [...page.items, ...this.#lines];
				this.more.set(page.more);
			} else {
				const page = await this.link.ask("history", { to: id, before: this.#entries[0]?.id, limit: PAGE });
				if (this.sel.peek() !== id) return;
				this.#entries = [...page.items, ...this.#entries];
				this.more.set(page.more);
			}
			this.#build();
		} finally {
			this.#loading = false;
		}
	}

	news(news: News): void {
		const sel = this.sel.peek();
		switch (news.ev) {
			case "team": {
				this.team.set(news.team);
				const made = this.chats.find(chat => chat.id === this.#awaited)?.id;
				if (made) {
					this.#awaited = undefined;
					void this.open(made);
					return;
				}
				if (sel !== ROUTINES && !this.chats.some(chat => chat.id === sel)) void this.open(this.chats[0]?.id ?? "");
				return;
			}
			case "entry":
				if (news.bot !== sel || this.#entries.some(entry => entry.id === news.entry.id)) return;
				this.#entries.push(news.entry);
				this.#partial = null;
				if (this.anchor.peek() === undefined && this.#entries.length > KEEP * 2) {
					this.#entries = this.#entries.slice(-KEEP);
					this.more.set(true);
				}
				break;
			case "partial":
				if (news.bot !== sel) return;
				this.#partial = news.message;
				break;
			case "tool":
				if (news.bot !== sel) return;
				this.#tools.set(news.id, { result: news.result, done: news.done });
				break;
			case "line":
				if (news.room !== sel || this.#lines.some(line => line.id === news.line.id)) return;
				this.#lines.push(news.line);
				break;
			default:
				return;
		}
		this.#build();
	}

	#build(): void {
		const chat = this.chat;
		if (!chat) return;
		const before = new Map(this.blocks.peek().map(block => [block.id, block]));
		const next = chat.kind === "room" ? roomBlocks(this.#lines) : blocksOf(this.#entries, this.#partial, this.#tools, chat.name, chat.state === "ready");
		// A block that reads the same keeps its node, so only what changed is drawn again.
		this.blocks.set(next.map(block => {
			const old = before.get(block.id);
			return old && Bun.deepEquals(old, block) ? old : block;
		}));
	}

	// ─── Reading ──────────────────────────────────────────────────────────

	scroll(by: number): void {
		const { ids, starts, total, height, top } = this.geometry;
		const to = Math.max(0, Math.min(total - height, top + by));
		if (to >= total - height) {
			this.anchor.set(undefined);
			if (this.#entries.length > KEEP) {
				this.#entries = this.#entries.slice(-KEEP);
				this.more.set(true);
				this.#build();
			}
			return;
		}
		let at = starts.findLastIndex(start => start <= to);
		if (at < 0) at = 0;
		const id = ids[at];
		if (id !== undefined) this.anchor.set({ id, row: to - (starts[at] ?? 0) });
		if (to < height) void this.older();
	}

	isOpen(block: string): boolean {
		return this.turned().has(block) !== this.expanded();
	}

	turn(block: string): void {
		const next = new Set(this.turned.peek());
		if (!next.delete(block)) next.add(block);
		this.turned.set(next);
	}

	/** The next chat that waits for the user, else the next with something unread. */
	nextWaiting(): string | undefined {
		const chats = this.chats;
		const at = chats.findIndex(chat => chat.id === this.sel.peek());
		const round = [...chats.slice(at + 1), ...chats.slice(0, at + 1)];
		return (round.find(chat => chat.kind === "bot" && chat.asks.length > 0 && chat.id !== this.sel.peek()) ?? round.find(chat => chat.unread > 0))?.id;
	}

	// ─── Writing ──────────────────────────────────────────────────────────

	/** What the word at the caret can become: a command at the start, a bot after an `@`. */
	choices(): Choice[] {
		const { text, cursor } = this.draft();
		const before = text.slice(0, cursor);
		const secret = /(?:^|[\s"'`(<=])@s:([\w.-]*)$/.exec(before)?.[1];
		if (secret !== undefined) return this.secrets().filter(id => id.startsWith(secret) && id !== secret).map(id => ({ id: `@s:${id}`, label: id, note: "Saved secret; the model never sees it" }));
		if (/^\/\w*$/.test(before)) return COMMANDS.filter(command => command.id.startsWith(before) && command.id !== before);
		const typed = /(?:^|[\s("'[,])@([\p{L}\p{N}_-]*)$/u.exec(before)?.[1];
		if (typed === undefined) return [];
		const chat = this.chat;
		const known = chat?.kind === "room" ? this.team().bots.filter(bot => chat.members.includes(bot.id)) : this.team().bots.filter(bot => bot.id !== chat?.id);
		return known
			.filter(bot => bot.tag.startsWith(typed.toLowerCase()) && bot.tag !== typed.toLowerCase())
			.map(bot => ({ id: `@${bot.tag}`, label: `@${bot.tag}`, note: bot.role }));
	}

	take(choice: Choice): void {
		const { text, cursor } = this.draft.peek();
		const before = text.slice(0, cursor).replace(/(?:@s:[\w.-]*|[/@][\p{L}\p{N}_-]*)$/u, `${choice.id} `);
		batch(() => {
			this.draft.set({ text: before + text.slice(cursor).replace(/^ /, ""), cursor: before.length });
			this.choice.set(0);
		});
	}

	/** Puts `text` in at the caret. */
	insert(text: string): void {
		const { text: had, cursor } = this.draft.peek();
		this.draft.set({ text: had.slice(0, cursor) + text + had.slice(cursor), cursor: cursor + text.length });
	}

	async run<T>(what: Promise<T>): Promise<T | undefined> {
		try {
			this.notice.set(undefined);
			return await what;
		} catch (error) {
			this.notice.set(error instanceof Error ? error.message : String(error));
			return undefined;
		}
	}

	async send(): Promise<void> {
		const chat = this.chat;
		const text = this.draft.peek().text.trim();
		const images = this.images.peek();
		if (!chat || (!text && !images.length)) return;
		batch(() => {
			this.draft.set({ text: "", cursor: 0 });
			this.images.set([]);
			this.anchor.set(undefined);
		});
		const [command = "", ...rest] = text.split(/\s+/);
		const value = rest.join(" ");
		if (chat.kind === "bot" && ["/new", "/stop", "/model", "/effort", "/access", "/where", "/remove"].includes(command)) {
			await this.run(this.#command(chat, command, value));
			return;
		}
		const sent = await this.run(this.link.ask("send", { to: chat.id, text, ...(images.length ? { images: [...images] } : {}) }));
		if (sent === undefined) {
			// Nothing the user wrote is lost.
			this.draft.set({ text, cursor: text.length });
			this.images.set(images);
		}
	}

	async #command(bot: BotView, command: string, value: string): Promise<null> {
		if (command === "/new") {
			await this.link.ask("fresh", { bot: bot.id });
			await this.open(bot.id);
		} else if (command === "/stop") await this.link.ask("stop", { to: bot.id });
		else if (command === "/model") await this.link.ask("edit", { bot: bot.id, model: value || null });
		else if (command === "/effort") await this.link.ask("edit", { bot: bot.id, effort: value || null });
		else if (command === "/access") {
			if (value !== "ask" && value !== "read" && value !== "full") throw new Error("Write /access ask, /access read or /access full");
			await this.link.ask("edit", { bot: bot.id, access: value });
		} else if (command === "/where") {
			if (value !== "space" && value !== "computer") throw new Error("Write /where space or /where computer");
			await this.link.ask("edit", { bot: bot.id, place: value });
		} else if (tagOf(value) !== bot.tag) throw new Error(`Write /remove ${bot.tag} to take ${bot.name} off the team`);
		else await this.link.ask("remove", { id: bot.id });
		return null;
	}

	async answer(ask: Ask, value: AskAnswer): Promise<void> {
		if ((await this.run(this.link.ask("answer", { ask: ask.id, value }))) === false) this.notice.set("Already answered on another screen");
	}
}
