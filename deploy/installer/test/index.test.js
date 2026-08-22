import assert from "node:assert/strict";
import test from "node:test";

import worker from "../src/index.js";

const installer = "#!/bin/sh\nprintf '%s\\n' installed\n";

function environment(status = 200) {
  return {
    ASSETS: {
      async fetch(request) {
        assert.equal(new URL(request.url).pathname, "/install.sh");
        return new Response(status === 200 ? installer : "missing", {
          status,
          headers: { ETag: '"installer-digest"' },
        });
      },
    },
  };
}

test("serves the installer directly with hardened headers", async () => {
  const response = await worker.fetch(
    new Request("https://agent.railspress.org/install.sh"),
    environment(),
  );

  assert.equal(response.status, 200);
  assert.equal(await response.text(), installer);
  assert.equal(response.headers.get("content-type"), "text/plain; charset=utf-8");
  assert.equal(response.headers.get("x-content-type-options"), "nosniff");
  assert.equal(response.headers.get("strict-transport-security"), "max-age=31536000; includeSubDomains");
  assert.equal(response.headers.get("cache-control"), "public, max-age=300, must-revalidate");
  assert.equal(response.headers.get("etag"), '"installer-digest"');
  assert.equal(response.headers.get("location"), null);
});

test("supports HEAD without returning the script body", async () => {
  const response = await worker.fetch(
    new Request("https://agent.railspress.org/install.sh", { method: "HEAD" }),
    environment(),
  );

  assert.equal(response.status, 200);
  assert.equal(await response.text(), "");
});

test("rejects other paths and methods", async () => {
  const missing = await worker.fetch(
    new Request("https://agent.railspress.org/anything-else"),
    environment(),
  );
  assert.equal(missing.status, 404);

  const post = await worker.fetch(
    new Request("https://agent.railspress.org/install.sh", { method: "POST" }),
    environment(),
  );
  assert.equal(post.status, 405);
  assert.equal(post.headers.get("allow"), "GET, HEAD");
});

test("does not turn a missing asset into an HTML success response", async () => {
  const response = await worker.fetch(
    new Request("https://agent.railspress.org/install.sh"),
    environment(404),
  );

  assert.equal(response.status, 503);
  assert.equal(response.headers.get("content-type"), "text/plain; charset=utf-8");
  assert.equal(response.headers.get("cache-control"), "no-store");
});

test("returns a plain-text failure when the asset binding fails", async () => {
  const response = await worker.fetch(
    new Request("https://agent.railspress.org/install.sh"),
    { ASSETS: { fetch: async () => { throw new Error("unavailable"); } } },
  );

  assert.equal(response.status, 503);
  assert.equal(response.headers.get("content-type"), "text/plain; charset=utf-8");
});
