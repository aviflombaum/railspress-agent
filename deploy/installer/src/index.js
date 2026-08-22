const INSTALLER_PATH = "/install.sh";

const SECURITY_HEADERS = {
  "Cache-Control": "public, max-age=300, must-revalidate",
  "Content-Security-Policy": "default-src 'none'; frame-ancestors 'none'",
  "Content-Type": "text/plain; charset=utf-8",
  "Strict-Transport-Security": "max-age=31536000; includeSubDomains",
  "X-Content-Type-Options": "nosniff",
};

function textResponse(body, status, extraHeaders = {}) {
  return new Response(body, {
    status,
    headers: {
      ...SECURITY_HEADERS,
      "Cache-Control": "no-store",
      ...extraHeaders,
    },
  });
}

export default {
  async fetch(request, env) {
    const url = new URL(request.url);

    if (url.pathname !== INSTALLER_PATH) {
      return textResponse("Not found\n", 404);
    }

    if (request.method !== "GET" && request.method !== "HEAD") {
      return textResponse("Method not allowed\n", 405, { Allow: "GET, HEAD" });
    }

    const assetRequest = new Request(new URL(INSTALLER_PATH, url.origin), request);
    let asset;
    try {
      asset = await env.ASSETS.fetch(assetRequest);
    } catch {
      return textResponse("Installer temporarily unavailable\n", 503);
    }
    if (asset.status !== 200) {
      return textResponse("Installer temporarily unavailable\n", 503);
    }

    const headers = new Headers(asset.headers);
    for (const [name, value] of Object.entries(SECURITY_HEADERS)) {
      headers.set(name, value);
    }

    return new Response(request.method === "HEAD" ? null : asset.body, {
      status: 200,
      headers,
    });
  },
};
