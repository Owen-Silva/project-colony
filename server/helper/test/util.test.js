import { test } from "node:test";
import assert from "node:assert/strict";
import { MAX_ERROR_LOG_CHARS, describeError, redactSecrets } from "../src/util.js";

const FAKE_KEY = "sk-ant-api03-FAKEFAKEFAKEFAKEFAKEFAKE_fake-FAKE0123456789abcdefAA";

test("redactSecrets: sk- keys, masked keys, long base64/hex runs and exact secrets", () => {
  assert.equal(redactSecrets(`Headers.append: "${FAKE_KEY}" is an invalid header value.`),
    'Headers.append: "<redacted>" is an invalid header value.');
  assert.equal(redactSecrets("key sk-ant-api03-abc…****wxyz here"), "key <redacted> here");
  assert.equal(redactSecrets("token 0123456789abcdef0123456789abcdef end"), "token <redacted> end");
  assert.equal(redactSecrets("b64 QUJDREVGR0hJSktMTU5PUFFSU1RVVg== end"), "b64 <redacted> end");
  assert.equal(redactSecrets("x hunter2hunter2 y", ["hunter2hunter2"]), "x <redacted> y");
  // ordinary diagnostic words stay readable
  const plain = '500 {"type":"error","error":{"type":"invalid_request_error","message":"boom"}}';
  assert.equal(redactSecrets(plain), plain);
  assert.equal(redactSecrets("APIConnectionError: Connection error."), "APIConnectionError: Connection error.");
  assert.equal(redactSecrets(undefined), "");
});

test("describeError: name + message, one cause level, redacted, capped, never throws", () => {
  assert.equal(describeError(new TypeError("bad thing")), "TypeError: bad thing");
  const wrapped = Object.assign(new Error("Connection error."), { name: "APIConnectionError" });
  wrapped.cause = new TypeError(`Headers.append: "${FAKE_KEY}" is an invalid header value.`);
  const d = describeError(wrapped);
  assert.match(d, /^APIConnectionError: Connection error\. \(cause TypeError: Headers\.append: "<redacted>"/);
  assert.ok(!d.includes("FAKE") && !d.includes("sk-"), d);
  assert.equal(describeError(new Error("")), "Error");
  assert.equal(describeError("boom"), "string: boom");
  assert.equal(describeError(null), "null");
  const long = describeError(new Error("x ".repeat(500)));
  assert.equal(long.length, MAX_ERROR_LOG_CHARS);
  const evil = { get name() { throw new Error("nope"); } };
  assert.equal(describeError(evil), "unreadable error");
  // a key split by the length cap still never leaks: redaction runs before the cut
  const nearCap = describeError(new Error("y".repeat(185) + " " + FAKE_KEY));
  assert.ok(!nearCap.includes("sk-ant"), nearCap);
});
