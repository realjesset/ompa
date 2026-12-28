/** A chat as Tern gets it, piece by piece: put together it has to be the chat omp's own screen draws. */
import { expect, test } from "bun:test";
import type { SessionEntry } from "@oh-my-pi/pi-coding-agent";
import { type BotChat, Feed, FEED_PAGE } from "../src/engine/feed";
import { type FeedNews, MAIL } from "../src/engine/protocol";
import { plainForm } from "../src/engine/plain";
import { type Block, blocksOf, type LiveTool } from "../src/ui/blocks";

let made = 0;
const message = (message: object) => ({ type: "message", id: `e${made++}`, message }) as unknown as SessionEntry;
const user = (text: string) => message({ role: "user", content: text, timestamp: 1 });
const says = (text: string, ...calls: string[]) =>
	message({ role: "assistant", content: [{ type: "text", text }, ...calls.map(id => ({ type: "toolCall", id, name: "bash", arguments: { command: id } }))], timestamp: 2 });
const result = (id: string) => message({ role: "toolResult", toolCallId: id, content: [{ type: "text", text: `${id} ran` }], isError: false });
const custom = (customType: string) => ({ type: "custom_message", id: `e${made++}`, customType, details: { kind: "mail", name: "Carl", text: "Look at it" } }) as unknown as SessionEntry;

const none: ReadonlyMap<string, LiveTool> = new Map();
const chat = (entries: SessionEntry[], more: Partial<BotChat> = {}): BotChat => ({ entries, partial: null, tools: none, name: "Monogram", resting: false, ...more });
const whole = ({ entries, partial, tools, name, resting }: BotChat) => blocksOf(entries, partial, tools, name, resting);

/** What a screen has after each piece. */
class Screen {
	blocks: Block[] = [];
	lo = 0;
	take(news: FeedNews | undefined): number {
		if (!news) return 0;
		this.blocks.length = news.total;
		this.lo = news.lo;
		for (const { i, block } of news.items) this.blocks[i] = block;
		return news.items.length;
	}
}

test("pieces add up to the chat, at every step of a turn", () => {
	const feed = new Feed("monogram");
	const screen = new Screen();
	const entries: SessionEntry[] = [];
	const show = (more?: Partial<BotChat>) => {
		const now = chat([...entries], more);
		const sent = screen.take(feed.next(now));
		expect(screen.blocks).toEqual(whole(now));
		return sent;
	};
	show();
	entries.push(user("Fix the test"));
	show();
	show({ partial: { role: "assistant", content: [{ type: "text", text: "On" }] } });
	expect(show({ partial: { role: "assistant", content: [{ type: "text", text: "On it" }] } })).toBe(1);
	entries.push(says("On it", "a"));
	show();
	show({ tools: new Map([["a", { result: { content: [{ type: "text", text: "half" }] }, done: false }]]) });
	entries.push(result("a"));
	show();
	// Another bot writes; what omp notes for itself in that turn doesn't split its steps.
	entries.push(custom(MAIL), says("", "b"), result("b"), custom("omp.task"), says("", "c"));
	show();
	expect(screen.blocks.at(-1)).toMatchObject({ kind: "mail", steps: [{ id: "b" }, { id: "c" }] });
	entries.push(result("c"), says("Done"));
	show({ resting: true });
	expect(feed.next(chat([...entries], { resting: true }))).toBeUndefined();
	// Begun anew.
	entries.length = 0;
	show();
	entries.push(user("Hello again"));
	show();
});

test("a form becomes questions one by one, with what stands around each", () => {
	const { hidden, questions } = plainForm(`<form><input type="hidden" name="id" value="7"><p>Two are left.</p><img src="/a.png" alt="Both logos">
<fieldset><legend>Which logo?</legend><label><input type="radio" name="logo" value="a" checked> The <b>first</b></label><label><input type="radio" name="logo" value="b"> The second</label></fieldset>
<p><label>How many? <input type="number" name="count" value="3"></label></p>
<booldeck yes="Fix"><card name="badge"><p>Badge lags</p><p>After logout</p></card></booldeck></form>`);
	expect(hidden).toEqual({ id: "7" });
	expect(questions).toMatchObject([
		{ name: "logo", question: "Which logo?", options: [{ value: "a", label: "The first", chosen: true }, { value: "b", label: "The second", chosen: false }], multi: false, words: true },
		{ name: "count", question: "How many?", options: [], words: true, number: true, text: "3" },
		{ name: "badge", question: "Badge lags", context: "After logout", options: [{ value: true, label: "Fix" }, { value: false, label: "No" }], words: false },
	]);
	expect(questions[0]?.context).toContain("Two are left.");
	expect(questions[0]?.context).toContain("[Picture: Both logos]");
});

test("a long chat starts at its end, and goes back a page at a time", () => {
	const entries = Array.from({ length: 400 }, (_, i) => (i % 2 ? says(`Reply ${i}`) : user(`Message ${i}`)));
	const feed = new Feed("monogram");
	const screen = new Screen();
	expect(screen.take(feed.next(chat(entries)))).toBe(FEED_PAGE);
	expect(screen.lo).toBe(400 - FEED_PAGE);
	entries.push(user("One more"));
	expect(screen.take(feed.next(chat(entries)))).toBe(1);
	expect(screen.take(feed.next(chat(entries), true))).toBe(400 - FEED_PAGE);
	expect(screen.lo).toBe(0);
	expect(screen.blocks).toEqual(whole(chat(entries)));
	expect(feed.next(chat(entries), true)).toBeUndefined();
});

test("a new word in a long chat costs little", () => {
	const entries = Array.from({ length: 12_000 }, (_, i) => (i % 2 ? says(`Reply ${i}`, `t${i}`) : user(`Message ${i}`)));
	const feed = new Feed("monogram");
	feed.next(chat(entries));
	const start = performance.now();
	for (let i = 0; i < 20; i++) feed.next(chat(entries, { partial: { role: "assistant", content: [{ type: "text", text: "word ".repeat(i + 1) }] } }));
	const each = (performance.now() - start) / 20;
	console.log(`12,000 messages: ${each.toFixed(2)} ms a word`);
	// Words come every 50 ms.
	expect(each).toBeLessThan(10);
});
