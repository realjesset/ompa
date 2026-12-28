/** How bots are called in text: `@security-review` is the bot named "Security Review". */
const EVERYONE = new Set(["everyone", "all"]);
const USER = new Set(["you", "user"]);
const TAG = /(?<![\p{L}\p{N}_.@/])@([\p{L}\p{N}_-]+)/gu;

export function tagOf(name: string): string {
	return name.toLowerCase().replace(/[^\p{L}\p{N}_]+/gu, "-").replace(/^-+|-+$/g, "");
}

export function reserved(tag: string): boolean {
	return EVERYONE.has(tag) || USER.has(tag);
}

/** The tags of `text` that `known` knows, each once. "@patch-" is @patch and a dash. */
export function tagsIn(text: string, known: (tag: string) => boolean): string[] {
	const found = new Set<string>();
	for (const match of text.matchAll(TAG)) {
		let tag = (match[1] ?? "").toLowerCase();
		while (tag && !known(tag) && tag.endsWith("-")) tag = tag.slice(0, -1);
		if (tag && known(tag)) found.add(tag);
	}
	return [...found];
}

export function callsEveryone(text: string): boolean {
	return tagsIn(text, tag => EVERYONE.has(tag)).length > 0;
}
