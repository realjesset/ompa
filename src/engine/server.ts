/** The engine's socket: screens connect, ask, and are told what changes. */
import * as fs from "node:fs";
import * as net from "node:net";
import * as path from "node:path";
import { logger } from "@oh-my-pi/pi-coding-agent";
import { type FileLockHandle, tryAcquireFileLock } from "@oh-my-pi/pi-utils";
import type { LiveTool } from "../ui/blocks";
import { Feed } from "./feed";
import { root, socketPath } from "./paths";
import { cleanOrAsIs } from "./photos";
import { type News, type Op, type Ops, PROTOCOL, type Reply, type Request } from "./protocol";
import { shown } from "./session";
import { page } from "./store";
import type { Team } from "./team";

const PAGE = 60;
/** Replies being written are sent whole, so not for every token. */
const PARTIAL_MS = 50;
/** A screen this far behind is hung; it connects again and starts over. */
const MOST_BEHIND = 64 * 1024 * 1024;

interface Stream {
	of: Feed;
	partial: unknown;
	tools: Map<string, LiveTool>;
	timer?: Timer;
}

interface Client {
	socket: net.Socket;
	watching: string | null;
	/** Set once it has offered tools: takes the calls. */
	calls?: (news: News) => void;
	partial?: { timer: Timer; news: News };
	/** For a screen that takes blocks: the chats it watches or follows, with what of each is not in the session yet. */
	feeds: Map<string, Stream>;
	/** It watches in blocks. */
	blocks: boolean;
	follows: Set<string>;
}

export class Server {
	readonly #clients = new Set<Client>();
	#net: net.Server | undefined;
	#lock: FileLockHandle | null = null;
	team!: Team;

	constructor(
		readonly build: string,
		readonly quit: () => void,
	) {}

	get clients(): number {
		return this.#clients.size;
	}

	watched = (id: string): boolean => {
		for (const client of this.#clients) if (client.watching === id) return true;
		return false;
	};

	/** Somebody gets what happens in it, looking at it or not. */
	streamed = (id: string): boolean => {
		for (const client of this.#clients) if (client.watching === id || client.follows.has(id)) return true;
		return false;
	};

	/** Resolves `false` when another engine runs. */
	async listen(): Promise<boolean> {
		const file = socketPath();
		fs.mkdirSync(root(), { recursive: true, mode: 0o700 });
		// Held by the system for as long as this process lives, however it ends.
		this.#lock = tryAcquireFileLock(path.join(root(), "engine.lock"));
		if (!this.#lock) return false;
		fs.rmSync(file, { force: true });
		const server = net.createServer(socket => this.#accept(socket));
		this.#net = server;
		const { promise, resolve, reject } = Promise.withResolvers<void>();
		server.once("error", reject);
		server.listen(file, resolve);
		await promise;
		fs.chmodSync(file, 0o600);
		// For `connect.sh`, which can't work out the path of a deep folder's socket.
		fs.writeFileSync(path.join(root(), "engine.addr"), file, { mode: 0o600 });
		return true;
	}

	close(): void {
		this.#net?.close();
		for (const { socket } of this.#clients) socket.end();
	}

	news = (news: News): void => {
		for (const client of this.#clients) {
			const about = news.ev === "entry" || news.ev === "partial" || news.ev === "tool" ? news.bot : news.ev === "line" ? news.room : undefined;
			if (news.ev === "team") for (const feed of client.feeds.values()) this.#feedSoon(client, feed);
			const feed = about === undefined ? undefined : client.feeds.get(about);
			if (feed) {
				if (news.ev === "partial") feed.partial = news.message;
				else if (news.ev === "entry") feed.partial = null;
				else if (news.ev === "tool") feed.tools.set(news.id, { result: news.result, done: news.done });
				this.#feedSoon(client, feed);
				continue;
			}
			if (about !== undefined && client.watching !== about) continue;
			if (news.ev === "partial" && news.message !== null) {
				if (client.partial) client.partial.news = news;
				else {
					const waiting = { news: news as News, timer: setTimeout(() => {
						client.partial = undefined;
						this.#write(client, waiting.news);
					}, PARTIAL_MS) };
					client.partial = waiting;
				}
				continue;
			}
			if (news.ev === "entry" || news.ev === "partial") this.#dropPartial(client);
			this.#write(client, news);
		}
	};

	#feedSoon(client: Client, feed: Stream): void {
		feed.timer ??= setTimeout(() => {
			feed.timer = undefined;
			void this.#feed(client, feed).catch(error => logger.warn("ompa: a chat could not be shown", { error: String(error) }));
		}, PARTIAL_MS);
	}

	/** Tells a screen that takes blocks what is new in a chat; `back`: and a page of what was before. */
	async #feed(client: Client, feed: Stream, back = false): Promise<void> {
		const { chat } = feed.of;
		// Off the team since.
		if (!this.team.has(chat)) return this.#dropFeed(client, chat);
		if (this.team.isRoom(chat)) {
			const news = feed.of.next(this.team.lines(chat), back);
			if (news) this.#write(client, news);
			return;
		}
		const bot = this.team.history(chat);
		const entries = (await bot.manager()).getBranch().filter(shown);
		// The screen has let go of it meanwhile, or gets it anew.
		if (client.feeds.get(chat) !== feed) return;
		const news = feed.of.next({ entries, partial: feed.partial, tools: feed.tools, name: bot.spec.name, resting: this.team.resting(chat) }, back);
		if (news) this.#write(client, bot.shown(news));
	}

	#dropFeed(client: Client, chat: string): void {
		clearTimeout(client.feeds.get(chat)?.timer);
		client.feeds.delete(chat);
	}

	/** Lets go of the feeds the screen has no use for any more, and sends those of `fresh` whole. */
	async #feeds(client: Client, fresh: readonly string[]): Promise<void> {
		for (const chat of [...client.feeds.keys()]) if (!client.follows.has(chat) && !(client.blocks && client.watching === chat)) this.#dropFeed(client, chat);
		await Promise.all(fresh.map(chat => {
			this.#dropFeed(client, chat);
			const feed: Stream = { of: new Feed(chat), partial: null, tools: new Map() };
			client.feeds.set(chat, feed);
			return this.#feed(client, feed);
		}));
	}

	#dropPartial(client: Client): void {
		clearTimeout(client.partial?.timer);
		client.partial = undefined;
	}

	#write(client: Client, message: News | Reply): void {
		if (client.socket.destroyed) return;
		client.socket.write(`${JSON.stringify(message)}\n`);
		if (client.socket.writableLength > MOST_BEHIND) client.socket.destroy();
	}

	#accept(socket: net.Socket): void {
		const client: Client = { socket, watching: null, feeds: new Map(), blocks: false, follows: new Set() };
		this.#clients.add(client);
		socket.setEncoding("utf8");
		let rest = "";
		socket.on("data", (chunk: string) => {
			const lines = (rest + chunk).split("\n");
			rest = lines.pop() ?? "";
			for (const line of lines) if (line) void this.#request(client, JSON.parse(line) as Request);
		});
		socket.on("error", () => {});
		socket.on("close", () => {
			this.#dropPartial(client);
			for (const chat of [...client.feeds.keys()]) this.#dropFeed(client, chat);
			this.#clients.delete(client);
			if (client.calls) this.team.offers.gone(client.calls);
		});
	}

	async #request(client: Client, request: Request): Promise<void> {
		try {
			const handler = this.#ops[request.op] as (params: unknown, client: Client) => unknown;
			if (!handler) throw new Error(`Unknown request ${request.op}`);
			this.#write(client, { id: request.id, ok: true, result: (await handler(request.params, client)) ?? null });
		} catch (error) {
			this.#write(client, { id: request.id, ok: false, error: error instanceof Error ? error.message : String(error) });
		}
	}

	readonly #ops: { [K in Op]: (params: Ops[K][0], client: Client) => Ops[K][1] | Promise<Ops[K][1]> | void | Promise<void> } = {
		hello: () => ({ protocol: PROTOCOL, build: this.build, pid: process.pid, team: this.team.view() }),
		// Cleaned before the chat keeps them. One that can't be cleaned goes as it is, and the chat says so.
		send: async ({ to, text, images }) => this.team.send(to, text, images && (await Promise.all(images.map(cleanOrAsIs)))),
		stop: ({ to }) => this.team.stop(to),
		answer: ({ ask, value }) => this.team.answer(ask, value),
		watch: async ({ to, blocks }, client) => {
			this.#dropPartial(client);
			client.watching = to;
			client.blocks = blocks === true;
			if (to) this.team.seen(to);
			await this.#feeds(client, to && blocks ? [to] : []);
		},
		follow: async ({ to }, client) => {
			const before = client.follows;
			client.follows = new Set(to.filter(id => this.team.has(id)));
			await this.#feeds(client, [...client.follows].filter(id => !before.has(id)));
		},
		earlier: async ({ to }, client) => {
			const feed = client.feeds.get(to);
			if (feed) await this.#feed(client, feed, true);
		},
		history: async ({ to, before, limit = PAGE }) => {
			const bot = this.team.history(to);
			return bot.shown(page((await bot.manager()).getBranch().filter(shown), before, limit));
		},
		lines: ({ to, before, limit = PAGE }) => page(this.team.lines(to), before, limit),
		createBots: ({ bots }) => this.team.createBots(bots),
		createRoom: ({ name, topic = "", members }) => this.team.createRoom(name, topic, members),
		edit: ({ bot, ...change }) => this.team.edit(bot, change),
		remove: ({ id }) => this.team.remove(id),
		fresh: ({ bot }) => this.team.fresh(bot),
		soul: ({ bot, text }) => this.team.soul(bot, text),
		routine: ({ id, ...change }) => this.team.routine(id, change),
		saveRoutine: routine => this.team.saveRoutine(routine),
		members: ({ room, members }) => this.team.setMembers(room, members),
		folders: ({ bot, keep }) => this.team.keepFolders(bot, keep),
		learned: ({ forget = [] }) => {
			for (const { kind, name } of forget) this.team.lessons.remove(kind, name);
			return this.team.lessons.all;
		},
		secrets: () => this.team.host.vault.names(),
		secret: async ({ value, keep }) => (keep ? this.team.host.vault.keep(value, keep.name) : ((await this.team.host.vault.known(value)) ?? null)),
		settings: change => this.team.set(change),
		import: ({ dir }) => this.team.import(dir),
		offer: ({ tools, guide = "" }, client) => {
			client.calls ??= news => this.#write(client, news);
			this.team.offer(tools, guide, client.calls);
		},
		did: ({ id, ...came }) => this.team.offers.did(id, came),
		wake: ({ bot, ...news }) => this.team.wake(bot, news),
		quit: () => this.quit(),
	};
}
