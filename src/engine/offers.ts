/**
 * Tools a screen brings along, such as the tabs of a Tern: the bots call them, the screen does the work and says what
 * came of it. The newest screen to offer any is the one that is asked.
 */
import type { ExtensionAPI } from "@oh-my-pi/pi-coding-agent";
import type { News, OfferedTool } from "./protocol";
import type { Team } from "./team";
import { flat, say } from "./tools";

export interface Came {
	text: string;
	failed?: boolean;
	/** What of it goes on, by names of the screen's: the bot is woken about each (`wake`). */
	goes?: string[];
}

export class Offers {
	tools: readonly OfferedTool[] = [];
	guide = "";
	#send: ((news: News) => void) | undefined;
	readonly #calls = new Map<string, (came: Came) => void>();

	/** Returns whether bots have to be told of it. */
	offer(tools: OfferedTool[], guide: string, send: (news: News) => void): boolean {
		this.#send = send;
		if (guide === this.guide && Bun.deepEquals(tools, this.tools)) return false;
		this.tools = tools;
		this.guide = guide;
		return true;
	}

	/** The screen went away. The bots keep its tools, for it may come back. */
	gone(send: (news: News) => void): void {
		if (this.#send !== send) return;
		this.#send = undefined;
		for (const settle of [...this.#calls.values()]) settle({ text: "Tern went away before this was done. Look at what came of it before you try again", failed: true });
	}

	call(bot: string, tool: string, args: unknown, signal?: AbortSignal): Promise<Came> {
		const send = this.#send;
		if (!send) return Promise.resolve({ text: "Tern is not open, so its tabs can't be reached. Do what you can yourself, and say what has to wait", failed: true });
		signal?.throwIfAborted();
		const id = crypto.randomUUID();
		const { promise, resolve } = Promise.withResolvers<Came>();
		const stop = (): void => {
			send({ ev: "uncall", id });
			settle({ text: "Stopped", failed: true });
		};
		const settle = (came: Came): void => {
			this.#calls.delete(id);
			signal?.removeEventListener("abort", stop);
			resolve(came);
		};
		this.#calls.set(id, settle);
		signal?.addEventListener("abort", stop, { once: true });
		send({ ev: "call", id, bot, tool, args });
		return promise;
	}

	did(id: string, came: Came): void {
		this.#calls.get(id)?.(came);
	}
}

/** All of what a call would do, a line for each value; long texts whole, under their name. */
function spelled(value: unknown, name = "", depth = 0): string[] {
	const pad = "  ".repeat(depth);
	if (Array.isArray(value)) return value.flatMap((item, i) => spelled(item, `${name || "item"} ${i + 1}`, depth));
	if (value && typeof value === "object") {
		return [...(name ? [`${pad}${flat(name)}`] : []), ...Object.entries(value).flatMap(([key, item]) => spelled(item, key, name ? depth + 1 : depth))];
	}
	const text = String(value ?? "");
	return text.includes("\n") ? [`${pad}${flat(name)}:`, ...text.split("\n").map(line => `${pad}  ${line}`)] : [`${pad}${flat(name)}: ${text}`];
}

export function offeredTools(pi: ExtensionAPI, team: Team, self: string, seal: <T>(value: T) => T): void {
	for (const { name, label, description, parameters, asks } of team.offers.tools) {
		pi.registerTool({
			name,
			label,
			description,
			parameters,
			approval: () => (asks ? { tier: "exec" as const, policy: "prompt" as const } : { tier: "read" as const, policy: "allow" as const }),
			...{ formatApprovalDetails: (args: unknown) => spelled(args).join("\n") },
			loadMode: "essential",
			execute: async (_id, args, signal) => {
				const came = await team.offers.call(self, name, seal(args), signal);
				for (const what of came.goes ?? []) team.goesOn(self, what);
				if (came.failed) throw new Error(came.text);
				return say(came.text);
			},
		});
	}
}
