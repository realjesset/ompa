/**
 * A browser for a bot in a space of its own. Public pages open in what the user has, agent-browser or Ardia, in a
 * session without their sign-ins; everything else, and all of it when they have neither, in Chromium inside the
 * container. Both programs take the same commands.
 */
import * as fs from "node:fs";
import * as os from "node:os";
import * as path from "node:path";
import { isApprovalPublicUrl } from "@oh-my-pi/pi-coding-agent/tools/approval-targets";
import type { Settings } from "./settings";
import { PATH, type Ran, run, type Space } from "./space";

const SECONDS = 60;
const INSTALL_S = 900;
const PROFILE = "ompa";
const MAC = process.platform === "darwin";

export const ACTIONS = ["open", "look", "read", "click", "fill", "press", "scroll", "back", "shot", "close"] as const;
export interface Step {
	action: (typeof ACTIONS)[number];
	url?: string;
	ref?: string;
	text?: string;
}

/** Where a page is open. */
type Where = "agent-browser" | "ardia" | "container";

const ardia = (): string | undefined => Bun.which("ardia", { PATH }) ?? (MAC ? ["/Applications/Ardia.app/Contents/Resources/bin/ardia"].find(file => fs.existsSync(file)) : undefined);
const agentBrowser = (): string | undefined => Bun.which("agent-browser", { PATH }) ?? undefined;

/** A browser agent-browser can drive, so that it needs no download of its own. */
function chromium(): string | undefined {
	const apps = ["Google Chrome", "Chromium", "Brave Browser", "Microsoft Edge", "Vivaldi"].map(name => `/Applications/${name}.app/Contents/MacOS/${name}`);
	if (MAC) return apps.find(file => fs.existsSync(file));
	return ["google-chrome", "google-chrome-stable", "chromium", "chromium-browser", "brave-browser", "microsoft-edge"].map(name => Bun.which(name, { PATH })).find(file => file !== null);
}

const INSTALL = `command -v agent-browser >/dev/null && command -v chromium >/dev/null && exit 0
exec 2>&1
apt-get update -qq && apt-get install -y -qq --no-install-recommends chromium nodejs npm ca-certificates fonts-liberation && npm i -g --no-fund --no-audit agent-browser`;

function given(value: string | undefined, what: string): string {
	if (!value) throw new Error(`This needs ${what}.`);
	return value;
}

/** The step as the program takes it. What the bot wrote never stands where an option could. */
function command({ action, ref, text }: Step, where: Where): string[] {
	const at = (): string => {
		const [, name] = /^@?([a-z]+\d+)$/.exec(given(ref, "`ref`")) ?? [];
		if (!name) throw new Error("`ref` is what `look` shows for an element, such as e12.");
		return `@${name}`;
	};
	switch (action) {
		case "look":
			return ["snapshot", "-i"];
		case "click":
			return ["click", at()];
		case "fill": {
			const value = text ?? "";
			if (where === "ardia") return ["fill", at(), "--", value];
			// agent-browser has no mark for where its options end.
			if (/^--?[a-z]/i.test(value)) throw new Error("Text that starts like an option can't be filled in. Leave the dash out.");
			return ["fill", at(), value];
		}
		case "press":
			if (!/^[\w+]+$/.test(given(text, "`text`, the key"))) throw new Error("`text` is one key, such as Enter, Tab or Control+a.");
			return ["press", text ?? ""];
		case "scroll":
			return ["scroll", text === "up" ? "up" : "down", "700"];
		default:
			return [action];
	}
}

/** One agent's page. A bot and each of its helpers have their own. */
export class Browser {
	#where: Where | undefined;
	#last: Promise<unknown> = Promise.resolve();
	#signal: AbortSignal | undefined;
	readonly #session: string;

	constructor(
		readonly space: Space,
		agent: string,
		/** What the user has chosen for public pages. */
		readonly choice: () => Settings["browser"] = () => "auto",
	) {
		this.#session = `${space.name}-${agent.replace(/[^\w-]/g, "-")}`;
	}

	/** Models ask for several steps at once, meant one after the other. */
	step(step: Step, signal?: AbortSignal): Promise<{ text: string } | { picture: Buffer }> {
		const next = this.#last.then(() => {
			signal?.throwIfAborted();
			this.#signal = signal;
			return this.#step(step);
		});
		this.#last = next.catch(() => {});
		return next;
	}

	async #step(step: Step): Promise<{ text: string } | { picture: Buffer }> {
		if (step.action === "open") return { text: await this.#open(given(step.url, "`url`")) };
		if (!this.#where) throw new Error("No page is open. Start with `open`.");
		if (step.action === "close") {
			await this.close();
			return { text: "Closed." };
		}
		if (step.action === "shot") return { picture: await this.#shot() };
		const reads = step.action === "read" ? (this.#where === "ardia" ? ["read"] : ["get", "text", "body"]) : command(step, this.#where);
		const text = await this.#must(reads);
		await this.#stayPublic();
		return { text };
	}

	async close(): Promise<void> {
		if (!this.#where) return;
		this.#signal = undefined;
		await this.#run(["close"]).catch(() => {});
		this.#where = undefined;
	}

	async #open(url: string): Promise<string> {
		const page = URL.parse(url);
		if (page?.protocol !== "http:" && page?.protocol !== "https:") throw new Error("Only http and https pages can be opened.");
		const signal = this.#signal;
		await this.close();
		this.#signal = signal;
		const open = isApprovalPublicUrl(page.href);
		const choice = this.choice();
		const may = (which: Settings["browser"]): boolean => open && (choice === "auto" || choice === which);
		const where = may("agent-browser") && agentBrowser() ? "agent-browser" : may("ardia") && ardia() ? "ardia" : "container";
		if (where === "container") await this.#install(open);
		this.#where = where;
		try {
			if (where === "ardia") await this.#ardiaReady();
			// What an engine that ended badly left open.
			await this.#run(["close"]);
			const said = await this.#must(["open", page.href, ...(where === "ardia" ? ["--profile", PROFILE] : [])]);
			await this.#stayPublic();
			// Ardia's answer has the page in it already.
			return where === "ardia" ? said : `${said.trim()}\n${await this.#must(["snapshot", "-i"])}`;
		} catch (error) {
			await this.close();
			throw error;
		}
	}

	/** The user's browser is on their network; a public page can send it to a private one. */
	async #stayPublic(): Promise<void> {
		if (this.#where === "container") return;
		const at = (await this.#must(["get", "url"])).trim();
		if (at === "about:blank" || isApprovalPublicUrl(at)) return;
		await this.close();
		throw new Error("That led to an address on the user's own network, which stays closed. The page was closed.");
	}

	async #install(open: boolean): Promise<void> {
		await this.space.choose();
		if (this.space.spec.box?.kind !== "container") {
			throw new Error(open
				? "There is no browser for you here. Ask the user to install agent-browser (npm i -g agent-browser) or a container app, or read the page with `read`."
				: "That address is on the user's own network, which stays closed. Reach what runs in your space with `bash`.");
		}
		const { code, out } = await this.space.exec(["sh", "-c", INSTALL], { seconds: INSTALL_S, signal: this.#signal });
		if (code !== 0) throw new Error(`The browser could not be installed in your space: ${out.toString().trim().slice(-600)}`);
	}

	async #ardiaReady(): Promise<void> {
		const cli = ardia() ?? "";
		const profiles = (): Promise<Ran> => run([cli, "call", "profiles.list"], { seconds: 10 });
		let had = await profiles();
		if (had.code !== 0) {
			await run(["open", "-ga", "Ardia"]);
			for (const end = Date.now() + 20_000; had.code !== 0 && Date.now() < end; had = await profiles()) await Bun.sleep(500);
		}
		if (had.code !== 0) throw new Error("Ardia did not start.");
		if (new RegExp(`^\\s*name: ${PROFILE}$`, "m").test(had.out.toString())) return;
		const made = await run([cli, "call", "profiles.create", "-p", `name=${PROFILE}`, "-p", "color=green", "-p", "icon=🤖"]);
		if (made.code !== 0) throw new Error(`Ardia could not make a profile for bots: ${made.err.trim()}`);
	}

	#run(args: string[]): Promise<Ran> {
		if (this.#where === "container") {
			return this.space.exec([
				"env", `AGENT_BROWSER_SESSION=${this.#session}`, "AGENT_BROWSER_EXECUTABLE_PATH=/usr/bin/chromium", "AGENT_BROWSER_ARGS=--no-sandbox,--disable-dev-shm-usage",
				"agent-browser", ...args,
			], { seconds: SECONDS, signal: this.#signal });
		}
		const own = this.#where === "agent-browser" ? agentBrowser() : ardia();
		if (!own) throw new Error("The browser is not on this computer any more. Open the page again.");
		const program = this.#where === "agent-browser" ? chromium() : undefined;
		return run([own, ...(this.#where === "ardia" ? ["browse"] : []), ...args], {
			seconds: SECONDS,
			signal: this.#signal,
			env: { AGENT_BROWSER_SESSION: this.#session, ...(program ? { AGENT_BROWSER_EXECUTABLE_PATH: program } : {}) },
		});
	}

	async #must(args: string[]): Promise<string> {
		const { code, out, err } = await this.#run(args);
		if (code !== 0) throw new Error(err.trim() || out.toString().trim() || `The browser stopped with ${code}`);
		return out.toString();
	}

	async #shot(): Promise<Buffer> {
		if (this.#where === "container") {
			const file = `/tmp/${this.#session}.png`;
			await this.#must(["screenshot", file]);
			const { code, out, err } = await this.space.exec(["cat", file]);
			if (code !== 0) throw new Error(err.trim());
			return out;
		}
		const dir = await fs.promises.mkdtemp(path.join(os.tmpdir(), "ompa-page-"));
		try {
			const file = path.join(dir, "page.png");
			await this.#must(["screenshot", file]);
			await this.#stayPublic();
			return await fs.promises.readFile(file);
		} finally {
			await fs.promises.rm(dir, { recursive: true, force: true });
		}
	}
}
