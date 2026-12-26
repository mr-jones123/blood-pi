# Login (`bpi login`)

`bpi login --provider anthropic|openai-codex` runs a browser OAuth authorization-code flow with
PKCE (S256), copied from oh-my-pi's provider rules (`packages/catalog/src/compat/rules/auth/*.kdl`,
`packages/ai/src/registry/oauth/*`). The implementation is `src/oauth.blood` + `Login(LoginArgs)`
in `src/main.blood`.

## Provider facts copied from oh-my-pi

| | Anthropic (Claude Pro/Max) | OpenAI Codex (ChatGPT) |
|---|---|---|
| client id | `9d1c250a-e61b-44d9-88ed-5944d1962f5e` | `app_EMoamEEZ73f0CkXaXp7hrann` |
| authorize URL | `https://claude.ai/oauth/authorize` | `https://auth.openai.com/oauth/authorize` |
| scopes | `org:create_api_key user:profile user:inference user:sessions:claude_code user:mcp_servers user:file_upload` | `openid profile email offline_access api.connectors.read api.connectors.invoke` |
| extra query | `code=true` | `id_token_add_organizations=true&codex_cli_simplified_flow=true&originator=bpi` |
| redirect URI | `http://localhost:54545/callback` (oh-my-pi lets `PI_ANTHROPIC_OAUTH_CALLBACK_PORT` override) | `http://localhost:1455/auth/callback` (OpenAI allowlists 1455, fallback 1457) |
| token request | POST **JSON** to `https://api.anthropic.com/v1/oauth/token` (includes `state`) | POST **form** to `https://auth.openai.com/oauth/token` |
| token response | `access_token`, `refresh_token`, `expires_in`, `refresh_token_expires_in`, `account.uuid`, `account.email_address`, `organization.*` | `access_token`, `refresh_token`, `expires_in`, `id_token` (JWT claims: `chatgpt_account_id`, profile `email`) |
| refresh (oh-my-pi) | `https://platform.claude.com/v1/oauth/token`, 5-min window, grants die after 30 days | `https://auth.openai.com/oauth/token` with `refresh_reason` |
| headless | — | device code: `/api/accounts/deviceauth/usercode` + `.../token`, user visits `/codex/device` |
| Antigravity (`agy`) | n/a | n/a — oh-my-pi delegates: runs `agy acp --login` in a temp dir, watches for the Google authorize URL, imports the token file the CLI wrote |

## What bpi does

1. `oauth_provider(id)` returns the table row.
2. `std.sys.Random.bytes(32)` → PKCE `verifier` (base64url no-pad); `bytes(16)` → `state`;
   `pkce_challenge(verifier)` = base64url(`std.crypto.sha256(verifier)`) (RFC 7636 S256).
3. `authorize_url(p, state, challenge)` builds the URL with `url_encode` percent-encoding; prints
   it and tries `open <url>`.
4. Prompts: `Paste the redirected URL or the code:`. `extract_code` takes `code=` from a pasted
   URL or the whole trimmed string as a bare code.
5. `token_body` → JSON (Anthropic) or form (Codex); `http.ClientRequest.post(token_url)` with
   content-type, executed via `http.Client.execute` (`http.Client.Live` + `http.tls.Live`).
6. `parse_tokens` → `OAuthTokens { provider, access, refresh, expires_in, account_id, email }`
   (Anthropic `account` fields; Codex `id_token` JWT payload via `jwt_payload`).
7. `save_tokens` writes `$HOME/.config/bpi/auth/<provider>.json` (atomic write).
   `load_tokens` reads it back.

## Tests (`src/oauth_tests.blood`)

RFC 7636 PKCE vector, `url_encode`, authorize URLs for both providers, code extraction
(URL/bare/empty), JSON and form token bodies, Anthropic and Codex token-response parsing
(crafted JWT id_token), unknown provider → `.None`. `bpi login --provider nope` exits 2 with
`unknown login provider`.

## Not wired yet

- The local loopback **callback server** (paste flow only; oh-my-pi also supports paste).
- **Token refresh** and expiry handling.
- Using stored OAuth tokens for `Llm.OpenAi` requests (`Authorization: Bearer <access>`, plus
  Anthropic's `anthropic-beta: oauth-2025-04-20` header and its API differences).
- Device-code flow and Antigravity (`agy`) delegation.
- The live browser round-trip to Anthropic/OpenAI has not been exercised offline (pure parts are
  unit-tested).
