import { createProxyHandler } from "../handler.mjs";

export const config = {
  runtime: "edge",
};

const handler = createProxyHandler(globalThis.process?.env ?? {});

export default function (request) {
  return handler(request);
}
