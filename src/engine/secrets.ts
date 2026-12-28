/**
 * The user's secrets, hidden from models the way omp hides them: a model reads a placeholder, and omp puts the value
 * back only in what a tool runs. Between chats and on disk ompa writes `@s:<id>`, omp's own way to name a secret;
 * neither the value nor a placeholder leaves the chat it was made for.
 */
import type { Settings } from "@oh-my-pi/pi-coding-agent";
import { getAgentDir } from "@oh-my-pi/pi-coding-agent";
import { isUnsafeSecretName } from "@oh-my-pi/pi-coding-agent/secrets/detect";
import { generateEphemeralSecretId, normalizeSecretId } from "@oh-my-pi/pi-coding-agent/secrets/id";
import type { NamedSecretEntry } from "@oh-my-pi/pi-coding-agent/secrets/obfuscator";
import { cfgSecretsEnabled, isSecretsPasteEnabled } from "@oh-my-pi/pi-coding-agent/secrets/settings";
import { UserSecretStore } from "@oh-my-pi/pi-coding-agent/secrets/store";

const MENTION = /@s:([a-z0-9][a-z0-9._-]*)/g;

/** What `text` names of `known`, longest first where it could be either: "@s:stripe." is stripe and a full stop. */
function mentioned(text: string, known: (id: string) => boolean): { at: number; id: string }[] {
	return [...text.matchAll(MENTION)].flatMap(match => {
		let id = match[1] ?? "";
		while (id && !known(id) && /[._-]$/.test(id)) id = id.slice(0, -1);
		return id && known(id) ? [{ at: match.index, id }] : [];
	});
}

/** `text` in pieces, each mention of one of `ids` on its own. */
export function pieces(text: string, ids: ReadonlySet<string>): (string | { id: string })[] {
	const out: (string | { id: string })[] = [];
	let from = 0;
	for (const { at, id } of mentioned(text, id => ids.has(id))) {
		if (at > from) out.push(text.slice(from, at));
		out.push({ id });
		from = at + 3 + id.length;
	}
	if (from < text.length) out.push(text.slice(from));
	return out;
}

/** Every string in `value` through `change`; the same object when none changed. */
export function eachText<T>(value: T, change: (text: string) => string): T {
	if (typeof value === "string") return change(value) as T;
	if (Array.isArray(value)) {
		const next = value.map(item => eachText(item, change));
		return next.some((item, i) => item !== value[i]) ? (next as T) : value;
	}
	if (value === null || typeof value !== "object") return value;
	const entries = Object.entries(value).map(([key, item]) => [key, eachText(item, change)] as const);
	return entries.some(([key, item]) => item !== (value as Record<string, unknown>)[key]) ? (Object.fromEntries(entries) as T) : value;
}

/** Named secrets are omp's, in the user's keychain-sealed store; the others live as long as the engine. */
export class Vault {
	readonly #passing = new Map<string, NamedSecretEntry>();
	#store: Promise<UserSecretStore> | undefined;

	constructor(readonly settings: Settings) {}

	/** omp's own switch, `secrets.enabled`. */
	get on(): boolean {
		return isSecretsPasteEnabled(cfgSecretsEnabled.get(this.settings));
	}

	#open(): Promise<UserSecretStore> {
		this.#store ??= UserSecretStore.open(getAgentDir());
		this.#store.catch(() => (this.#store = undefined));
		return this.#store;
	}

	/** The id under which `value` is kept already. */
	async known(value: string): Promise<string | undefined> {
		for (const secret of this.#passing.values()) if (secret.value === value) return secret.id;
		return (await this.#open()).findIdByValue(value);
	}

	/** Keeps `value`: as `name` for good, or without one until the engine ends. */
	async keep(value: string, name?: string): Promise<string> {
		if (!this.on) throw new Error("Hiding secrets is switched off in omp's settings");
		const before = await this.known(value);
		if (before) return before;
		if (name) {
			const id = normalizeSecretId(name);
			if (!id) throw new Error("A secret's name needs letters or digits");
			if (isUnsafeSecretName(name, value)) throw new Error("That name gives the secret away");
			const store = await this.#open();
			if (store.has(id)) throw new Error(`There is already another secret called ${id}`);
			store.set(id, value);
			return id;
		}
		const id = generateEphemeralSecretId(new Set(this.#passing.keys()));
		this.#passing.set(id, { id, value, ephemeral: true, n: this.#passing.size + 1 });
		return id;
	}

	async names(): Promise<string[]> {
		return this.on ? (await this.#open()).listMeta().map(({ id }) => id) : [];
	}

	async get(ids: Iterable<string>): Promise<NamedSecretEntry[]> {
		const out: NamedSecretEntry[] = [];
		for (const id of ids) {
			const passing = this.#passing.get(id);
			const value = passing ? undefined : (await this.#open()).get(id);
			if (passing) out.push(passing);
			else if (value !== undefined) out.push({ id, value, ephemeral: false });
		}
		return out;
	}

	/** The secrets `text` names. */
	async in(text: string): Promise<NamedSecretEntry[]> {
		if (!this.on || !text.includes("@s:")) return [];
		const store = await this.#open();
		return this.get(new Set(mentioned(text, id => this.#passing.has(id) || store.has(id)).map(({ id }) => id)));
	}
}
