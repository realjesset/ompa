/** What a bot gets back from a question answered on the bots' screen. */
import { expect, test } from "bun:test";
import type { KeyEvent } from "@oh-my-pi/pi-tui";
import { type HtmlFormResult } from "@oh-my-pi/pi-coding-agent/tools/html-form/data";
import { parseHtmlForm } from "@oh-my-pi/pi-coding-agent/tools/html-form/parse";
import { Question } from "../src/ui/question";

const WHO = `<fieldset><legend>Who?</legend><label><input type="radio" name="who" value="citizens" checked> Citizens</label><label><input type="radio" name="who" value="scientists"> Scientists</label></fieldset>`;
const WHERE = `<fieldset><legend>Where?</legend><label><input type="checkbox" name="to" value="site"> Site</label><label><input type="checkbox" name="to" value="mail"> Mail</label></fieldset>`;

function ask(fields: string) {
	const sent: HtmlFormResult["data"][] = [];
	const settled = Promise.withResolvers<void>();
	const question = new Question(parseHtmlForm(`<form>${fields}</form>`), true, ({ data }) => (sent.push({ ...data }), settled.promise));
	const press = (...ids: string[]) => ids.forEach(id => question.key({ id, kind: "press", raw: "" } as KeyEvent));
	/** As omp's text field reports what is typed at the highlight. */
	const type = (text: string) => {
		const stop = question.stops[question.at.peek()]!;
		const now = question.answer(stop.field!).text;
		question.edit(stop, { from: now.length, to: now.length, text, cursor: now.length + text.length, len: now.length });
	};
	return { question, sent, settled, press, type };
}

test("Enter on the only question sends the option under the highlight", () => {
	const { sent, press } = ask(WHO);
	press("down", "enter");
	expect(sent).toEqual([{ who: "scientists" }]);
});

test("own words stand in for an option, and an option chosen later for them", () => {
	const { question, press, type } = ask(WHO);
	press("down", "down", "enter"); // nothing typed: no answer yet, and what was preselected isn't sent
	type("Both\nof them");
	const [who] = question.form.fields;
	expect(question.value(who!)).toBe("Both of them");
	press("up", "space");
	expect(question.value(who!)).toBe("scientists");
});

test("own words join the boxes ticked, and nothing is sent before the end", () => {
	const { sent, press, type } = ask(`${WHO}${WHERE}<input type="hidden" name="id" value="7">`);
	press("enter", "space", "down", "down");
	type("The town square");
	expect(sent).toEqual([]);
	press("enter", "enter");
	expect(sent).toEqual([{ id: "7", who: "citizens", to: ["site", "The town square"] }]);
});

test("Enter twice sends once, and an answer that was not taken can be sent again", async () => {
	const { sent, settled, press, type } = ask(`<label>Town <input type="text" name="town"></label>`);
	type("Danville");
	press("enter", "enter");
	expect(sent.length).toBe(1);
	settled.resolve();
	await Bun.sleep(0);
	press("enter");
	expect(sent.length).toBe(2);
});

test("an edit against an older text is dropped", () => {
	const { question, type } = ask(`<label>Town <input type="text" name="town" value="Danville"></label>`);
	question.edit(question.stops[0]!, { from: 0, to: 0, text: "x", cursor: 1, len: 3 });
	type("!");
	expect(question.value(question.form.fields[0]!)).toBe("Danville!");
});
