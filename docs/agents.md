# Connect agents

The MCP server is at `https://todo.example.com/mcp`. It works once the [server](install.md) has HTTPS and a password.

An agent sends you to a sign-in page on your own server, where you enter the owner password and choose what it may do:

| Permission | Allows | On the sign-in page |
| --- | --- | --- |
| Read | See lists, projects and to-dos | On |
| Add | Add to-dos and projects | On |
| Edit | Change, complete and move items to the Trash | **Off** until you tick it |

An agent only sees the tools you allowed. To change your mind, disconnect and connect again. No agent can delete for good. Everything an agent adds shows "Added by" with its name in the app.

To-dos can contain text from elsewhere, such as an email an agent filed. Leave Edit off for agents that work unattended, unless they need it.

These products change often. The notes below are from December 2026. None of these connections has been tried with the real products yet. The server has been tested with the official MCP clients for Python (with sign-in) and TypeScript (with a token).

## Claude and Claude Duet

1. In Claude on the web, open Settings, then Connectors, and add a custom connector.
2. Enter `https://todo.example.com/mcp`. Leave the client ID and secret empty.
3. Connect, and sign in on your server's page.

Claude's Free plan allows one custom connector.

**Duet is unconfirmed.** Anthropic's pages say Duet uses the connectors you have connected in Claude, and that web connectors also work there, some with limited features. They do not say whether custom ones count, and other sites disagree. After connecting, ask Duet: "What is on my What Next Today list?"

## ChatGPT and Dot

1. In ChatGPT on the web, open Plugins, choose +, then Add custom MCP server.
2. Enter `https://todo.example.com/mcp` and choose OAuth.

OpenAI's help page lists custom servers that can write under the Business, Enterprise and Edu plans. Reports about Plus and Pro differ, and some say Pro can only read. Dot's announcement does not mention custom servers, and says its background work is read-only.

## Gemini

1. On <https://gemini.google.com>, open Settings, then Connected Apps, and add a custom connector.
2. Enter `https://todo.example.com/mcp`.

Reports say this needs the web app, a personal account, English, and an age of 18 or over. They disagree about the plan. Nothing found confirms that Gemini Agent uses custom connectors.

## Claude Code and other MCP clients

Clients that can send a header can use a token instead of signing in:

```sh
sudo whatnext token "Claude Code" read,add        # on the server
claude mcp add --transport http what-next https://todo.example.com/mcp --header "Authorization: Bearer TOKEN"
```

## If an agent cannot connect

- `curl https://todo.example.com/.well-known/oauth-protected-resource/mcp` should print JSON from outside your network.
- `base_url` in `/var/www/whatnext/config.php` must be exactly the address the agent uses, without a trailing slash.
- `sudo whatnext connections` shows what is connected and when it was last used.
- An agent without a way to add MCP servers can still use the [API](api.md) if it can make web requests.
