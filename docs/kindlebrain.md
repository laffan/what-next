# Kindlebrain

[Kindlebrain](https://github.com/laffan/kindlebrain) runs on a Node server and serves plain forms, so it can call the What Next API itself. The Kindle never sees the token. Nothing in Kindlebrain has been changed yet; this is the piece it needs.

1. Create a token: `sudo whatnext token Kindlebrain read,add`
2. Add `WHATNEXT_URL` (such as `https://todo.example.com`) and `WHATNEXT_TOKEN` to its `.env`, and to `environment:` under `app` in `compose.yaml`.
3. Add this to `server.mjs`:

```js
const { WHATNEXT_URL, WHATNEXT_TOKEN } = process.env;

async function whatNext(path, options = {}) {
  const res = await fetch(`${WHATNEXT_URL}/api/v1${path}`, {
    ...options,
    headers: { authorization: `Bearer ${WHATNEXT_TOKEN}`, ...options.headers },
    signal: AbortSignal.timeout(10_000),
  });
  if (!res.ok) throw Error(`What Next answered ${res.status}`);
  return res;
}

// First line is the title, the rest are notes.
const addTodo = (text) =>
  whatNext("/todos", { method: "POST", headers: { "content-type": "text/plain" }, body: text });

// Plain text, ready for a page. Escape it with esc() like everything else.
const listText = async (list) =>
  (await whatNext(`/lists/${list}?format=text`)).text();
```

A button named `action` with the value `todo` beside Send could then call `addTodo(prompt)`, in the same place that handles `send`.
