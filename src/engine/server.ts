/** The engine's socket: screens connect, ask, and are told what changes. */
import * as fs from "node:fs";
import * as net from "node:net";
import * as path from "node:path";
import { type FileLockHandle, tryAcquireFileLock } from "@oh-my-pi/pi-utils";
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

interface Client {
	socket: net.Socket;
	watching: string | null;
	partial?: { timer: Timer; news: News };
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
		const client: Client = { socket, watching: null };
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
			this.#clients.delete(client);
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
		watch: ({ to }, client) => {
			this.#dropPartial(client);
			client.watching = to;
			if (to) this.team.seen(to);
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
		folders: ({ bot, keep }) => this.team.keepFolders(bot, keep),
		secrets: () => this.team.host.vault.names(),
		secret: async ({ value, keep }) => (keep ? this.team.host.vault.keep(value, keep.name) : ((await this.team.host.vault.known(value)) ?? null)),
		hops: ({ most }) => this.team.setHops(most),
		quit: () => this.quit(),
	};
}
