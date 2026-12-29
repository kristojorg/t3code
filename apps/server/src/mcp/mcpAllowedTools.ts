// A configured HTTP server's X-T3-Tools header names the only tools agents get from it. It is a
// header so that every client, older ones too, keeps it when the server is edited. T3 reads it
// and never sends it on.
import type { McpServerTransport } from "@t3tools/contracts/agentTools";
import * as Option from "effect/Option";
import * as Schema from "effect/Schema";
import * as Stream from "effect/Stream";

export const isAllowedToolsHeader = (name: string) => name.toLowerCase() === "x-t3-tools";

/** Undefined when the server is not limited; an empty header allows nothing. */
export const allowedTools = (transport: McpServerTransport): ReadonlySet<string> | undefined => {
  if (transport.type !== "http") return undefined;
  const header = transport.headers.find(({ name }) => isAllowedToolsHeader(name));
  return header && new Set(header.value.split(/[\s,]+/).filter(Boolean));
};

const Json = Schema.fromJsonString(Schema.Unknown);
const decodeJson = Schema.decodeUnknownOption(Json);
const encodeJson = Schema.encodeSync(Json);
const isRecord = Schema.is(Schema.Record(Schema.String, Schema.Unknown));

/**
 * The message to send on, encoded again so the server reads exactly what was checked, or the
 * JSON-RPC error that answers a call to another tool. Undefined for a batch or unreadable JSON.
 */
export const checkToolCall = (body: Uint8Array, tools: ReadonlySet<string>) => {
  const message = Option.getOrUndefined(decodeJson(new TextDecoder().decode(body)));
  if (!isRecord(message)) return undefined;
  const name = isRecord(message.params) ? message.params.name : undefined;
  if (message.method === "tools/call" && !(typeof name === "string" && tools.has(name))) {
    return {
      refusal: {
        jsonrpc: "2.0",
        id: message.id ?? null,
        error: {
          code: -32602,
          message: `T3 Code's settings hide this tool. Use: ${[...tools].join(", ")}.`,
        },
      },
    };
  }
  return { body: new TextEncoder().encode(encodeJson(message)) };
};

const withoutHidden = (tools: ReadonlySet<string>) => {
  const inMessage = (message: unknown): unknown =>
    Array.isArray(message)
      ? message.map(inMessage)
      : isRecord(message) && isRecord(message.result) && Array.isArray(message.result.tools)
        ? {
            ...message,
            result: {
              ...message.result,
              tools: message.result.tools.filter(
                (tool) => isRecord(tool) && typeof tool.name === "string" && tools.has(tool.name),
              ),
            },
          }
        : message;
  return (text: string) =>
    Option.match(decodeJson(text), {
      onNone: () => text,
      onSome: (message) => encodeJson(inMessage(message)),
    });
};

/** A response without the tools that are not allowed, in whichever message lists them. */
export const hideTools = <E>(
  response: Stream.Stream<Uint8Array, E>,
  tools: ReadonlySet<string>,
  contentType: string | undefined,
): Stream.Stream<Uint8Array, E> => {
  const filter = withoutHidden(tools);
  const text = Stream.decodeText(response);
  if (!contentType?.startsWith("text/event-stream")) {
    return Stream.fromEffect(Stream.mkString(text)).pipe(Stream.map(filter), Stream.encodeText);
  }
  const filterEvent = (event: ReadonlyArray<string>) => {
    const data = event.flatMap((line) =>
      line.startsWith("data:") ? [line.slice(5).replace(/^ /, "")] : [],
    );
    if (data.length === 0) return event.join("\n");
    const rest = event.filter((line) => !line.startsWith("data:"));
    return [
      ...rest,
      ...filter(data.join("\n"))
        .split("\n")
        .map((line) => `data: ${line}`),
    ].join("\n");
  };
  return text.pipe(
    Stream.splitLines,
    Stream.mapAccum(
      (): ReadonlyArray<string> => [],
      (event, line) => (line === "" ? [[], [`${filterEvent(event)}\n\n`]] : [[...event, line], []]),
      { onHalt: (event) => (event.length === 0 ? [] : [filterEvent(event)]) },
    ),
    Stream.encodeText,
  );
};
