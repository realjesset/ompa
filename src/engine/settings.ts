/** The team's settings, the same on every screen. What only one kind of screen has is that screen's own. */
import type { Access, Place } from "./protocol";

export interface Settings {
	/** Longer runs of steps fold into a line. */
	steps: number;
	/** Bots may message each other, open groups, and call each other in one. */
	talk: boolean;
	/** Messages between bots in a row before the user has to say something. */
	hops: number;
	/** How bots save skills and tools. */
	learn: "auto" | "ask" | "off";
	/** Where bots in a space of their own open public pages; `auto` is the best there is. */
	browser: "auto" | "agent-browser" | "ardia" | "container";
	/** The engine starts when the user logs in, see `login.ts`. */
	login: boolean;
	/** What a new bot starts with. An empty model or level is omp's own default. */
	bot_model: string;
	bot_effort: string;
	bot_access: Access;
	bot_place: Place;
}

export const DEFAULTS: Readonly<Settings> = {
	steps: 3, talk: true, hops: 10, learn: "auto", browser: "auto", login: false,
	bot_model: "", bot_effort: "", bot_access: "ask", bot_place: "space",
};

const RANGES: Partial<Record<keyof Settings, [number, number]>> = { steps: [1, 12], hops: [1, 30] };
export const CHOICES = {
	learn: ["auto", "ask", "off"],
	browser: ["auto", "agent-browser", "ardia", "container"],
	bot_access: ["ask", "read", "full"],
	bot_place: ["space", "computer"],
} as const;

/** `null` goes back to the default. */
export type Change = { [K in keyof Settings]?: Settings[K] | null };

/** `now` with `change`, all of it or none. */
export function changed(now: Settings, change: Change): Settings {
	const next: Record<string, unknown> = { ...now };
	for (const [key, value] of Object.entries(change)) {
		if (!Object.hasOwn(DEFAULTS, key)) throw new Error(`There is no setting called ${key}`);
		const name = key as keyof Settings;
		if (value === null) {
			next[name] = DEFAULTS[name];
			continue;
		}
		const range = RANGES[name];
		const choices = (CHOICES as Partial<Record<string, readonly string[]>>)[name];
		if (typeof value !== typeof DEFAULTS[name] || Number.isNaN(value) || (choices && !choices.includes(String(value)))) throw new Error(`${name} can't be ${JSON.stringify(value)}`);
		next[name] = range ? Math.min(range[1], Math.max(range[0], Math.round(value as number))) : typeof value === "string" ? value.trim() : value;
	}
	return next as unknown as Settings;
}
