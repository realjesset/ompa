/**
 * A model that does as it is told, for tests: an OpenAI-compatible server. The last message decides:
 * `do <tool> <json>` calls the tool, `say <text>` answers with the text, `slow <ms> <text>` streams it with
 * pauses, `fail` is refused, `repeat` calls the last tool of the chat again, as the chat has it. After a tool result it answers "done: <result>".
 */
type Part = { type: string; text?: string; image_url?: { url: string } };
type Message = { role: string; content: string | Part[] | null; tool_calls?: { function: { name: string; arguments: string } }[] };

const textOf = (content: Message["content"]): string => (typeof content === "string" ? content : (content ?? []).flatMap(p => (p.text ? [p.text] : [])).join("\n"));

export interface FakeModel {
	port: number;
	/** The texts of every request's last message, in order. */
	seen: string[];
	/** The system prompts it was sent. */
	systems: string[];
	tools: string[][];
	/** Every request whole, but for its pictures. */
	bodies: string[];
	/** The pictures of every request, over all its messages. */
	images: Uint8Array[][];
	stop(): void;
}

export function fakeModel(): FakeModel {
	const seen: string[] = [];
	const systems: string[] = [];
	const tools: string[][] = [];
	const bodies: string[] = [];
	const images: Uint8Array[][] = [];
	const server = Bun.serve({
		port: 0,
		hostname: "127.0.0.1",
		idleTimeout: 60,
		async fetch(request) {
			if (request.method !== "POST") return new Response("{}", { status: 404 });
			const body = (await request.json()) as { messages: Message[]; tools?: { function: { name: string } }[] };
			const last = body.messages.findLast(message => message.role === "user" || message.role === "tool");
			const text = textOf(last?.content ?? "");
			// omp asks a model it doesn't know whether it thinks; that belongs to no test. It gets its answer: after a 400
			// omp asks in every other way it knows, and keeps each refusal in the user's own ~/.omp/logs.
			if (text.startsWith("What is 17 times 23?")) return Response.json({ id: "x", object: "chat.completion", created: 0, model: "echo", choices: [{ index: 0, message: { role: "assistant", content: "391" }, finish_reason: "stop" }] });
			seen.push(text);
			bodies.push(JSON.stringify(body, (key, value) => (key === "image_url" ? undefined : value)));
			images.push(body.messages.flatMap(m => (Array.isArray(m.content) ? m.content : []).flatMap(p => (p.image_url ? [Buffer.from(p.image_url.url.split(",")[1] ?? "", "base64")] : []))));
			systems.push(body.messages.flatMap(m => (m.role === "system" || m.role === "developer" ? [textOf(m.content)] : [])).join("\n"));
			tools.push((body.tools ?? []).map(tool => tool.function.name));
			const order = [...text.matchAll(/^(?:[\w ]+: )?(?:@[\w-]+ )?(do (\w+) (.+)|say ([^\n]+)|slow (\d+) (.+)|fail|repeat)$/gm)].at(-1);
			const before = order?.[1] === "repeat" ? body.messages.findLast(message => message.tool_calls)?.tool_calls?.[0]?.function : undefined;
			const tool = before ?? (order?.[2] ? { name: order[2], arguments: order[3] ?? "" } : undefined);
			if (last?.role !== "tool" && order?.[1] === "fail") return Response.json({ error: { message: "refused by the test", type: "invalid_request_error" } }, { status: 422 });
			const encoder = new TextEncoder();
			const event = (delta: object, finish: string | null = null) =>
				encoder.encode(`data: ${JSON.stringify({ id: "x", object: "chat.completion.chunk", created: 0, model: "echo", choices: [{ index: 0, delta, finish_reason: finish }] })}\n\n`);
			return new Response(
				new ReadableStream({
					async start(out) {
						try {
							if (last?.role === "tool") {
								out.enqueue(event({ role: "assistant", content: `done: ${text.slice(0, 200)}` }));
								out.enqueue(event({}, "stop"));
							} else if (tool) {
								out.enqueue(event({ role: "assistant", tool_calls: [{ index: 0, id: `call_${seen.length}`, type: "function", function: tool }] }));
								out.enqueue(event({}, "tool_calls"));
							} else if (order?.[5]) {
								for (const word of (order[6] ?? "").split(" ")) {
									out.enqueue(event({ role: "assistant", content: `${word} ` }));
									await Bun.sleep(Number(order[5]));
								}
								out.enqueue(event({}, "stop"));
							} else {
								out.enqueue(event({ role: "assistant", content: order?.[4] ?? "ok" }));
								out.enqueue(event({}, "stop"));
							}
							out.enqueue(encoder.encode("data: [DONE]\n\n"));
							out.close();
						} catch {} // the caller hung up
					},
				}),
				{ headers: { "content-type": "text/event-stream" } },
			);
		},
	});
	return { port: server.port ?? 0, seen, systems, tools, bodies, images, stop: () => void server.stop(true) };
}
