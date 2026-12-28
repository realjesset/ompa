/** ompa in omp: `/bots`, its shortcut, and a line over the composer while bots work or wait. */
import type { ExtensionAPI, ExtensionContext, Settings } from "@oh-my-pi/pi-coding-agent";
import { Client } from "./client";
import { type News, type Op, type Ops, PROTOCOL } from "./engine/protocol";
import { engine } from "./launch";
import { type Link, Model } from "./ui/model";
import { showScreen, showStrip } from "./ui/open";

const KEYS = "ctrl+alt+b";
/** How often a terminal looks for an engine another one started. */
const LOOK_MS = 15_000;

/** The engine as this terminal sees it: found when it runs, started only for the screen. */
class Line implements Link {
	#client: Client | undefined;
	#opening: Promise<Client> | undefined;
	#shown = false;
	readonly model = new Model(this);

	#news = (news: News): void => this.model.news(news);

	#gone = (): void => {
		this.#client = undefined;
		if (this.#shown) void this.open().then(() => this.model.load(), error => this.model.notice.set(String(error.message ?? error)));
		// Nothing runs, so nothing works or waits.
		else this.model.team.set({ ...this.model.team.peek(), bots: [], rooms: [] });
	};

	/** The team of a running engine, for the strip. */
	async look(): Promise<void> {
		if (this.#client || this.#opening) return;
		const client = await Client.connect(this.#news, this.#gone);
		if (!client) return;
		if (this.#client || this.#opening) return client.close();
		await this.#greet(client);
	}

	async #greet(client: Client): Promise<void> {
		const hello = await client.ask("hello", { protocol: PROTOCOL, build: "" });
		// An older or newer engine is replaced or refused when the screen opens.
		if (hello.protocol !== PROTOCOL) return client.close();
		this.#client = client;
		this.model.news({ ev: "team", team: hello.team });
	}

	async open(): Promise<Client> {
		if (this.#client) return this.#client;
		this.#opening ??= engine(this.#news, this.#gone).then(async client => {
			await this.#greet(client);
			return client;
		}).finally(() => (this.#opening = undefined));
		return this.#opening;
	}

	async ask<K extends Op>(op: K, params: Ops[K][0]): Promise<Ops[K][1]> {
		return (await this.open()).ask(op, params);
	}

	async show(ctx: ExtensionContext, settings: Settings): Promise<void> {
		if (this.#shown) return;
		this.#shown = true;
		try {
			await this.open();
			const waiting = this.model.nextWaiting();
			await this.model.open(waiting ?? this.model.sel.peek());
			this.model.list.set(!waiting);
			await showScreen(ctx, this.model, settings);
			// Read here no longer: what comes now counts as unread.
			await this.#client?.ask("watch", { to: null });
		} catch (error) {
			ctx.ui.notify(error instanceof Error ? error.message : String(error), "error");
		} finally {
			this.#shown = false;
		}
	}

	close(): void {
		this.#client?.close();
	}
}

export default function ompa(pi: ExtensionAPI): void {
	// The bots' own omp loads no screens.
	if (process.env.OMPA_ENGINE) return;
	const line = new Line();
	let looking: Timer | undefined;
	pi.registerCommand("bots", { description: "Your team of bots", handler: async (_args, ctx) => line.show(ctx, pi.pi.settings) });
	pi.registerShortcut(KEYS, { description: "Your team of bots", handler: ctx => line.show(ctx, pi.pi.settings) });
	pi.on("session_start", (_event, ctx) => {
		if (ctx.mode !== "tui") return;
		showStrip(ctx, line.model, KEYS);
		if (looking) return;
		void line.look();
		looking = setInterval(() => void line.look(), LOOK_MS);
		looking.unref();
	});
	pi.on("session_shutdown", () => {
		clearInterval(looking);
		looking = undefined;
		line.close();
	});
}
