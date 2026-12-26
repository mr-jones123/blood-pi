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
4. Before opening the browser, binds the loopback callback listener (`http.listen` on
   127.0.0.1:54545 or 127.0.0.1:1455). Each accepted request is parsed as `GET`; the path and
   `state` must match this login exactly and `code` must appear once. Bad callbacks answer
   `400 Bad Request` and the listener keeps waiting; a matching callback answers 200 and ends
   the wait (3-minute timeout). If the listener cannot bind, or no callback arrives, the paste
   prompt accepts only a full redirect URL with the same path and matching state.
5. `callback_code` percent-decodes `code`/`state`; bare codes are rejected. `prompt_paste` reads
   the pasted full URL and feeds it through `callback_code`.
6. `token_body` → JSON (Anthropic) or form (Codex); `http.ClientRequest.post(token_url)` with
   content-type, executed via `http.Client.execute` (`http.Client.Live` + `http.tls.Live`).
7. `parse_tokens` → `OAuthTokens { provider, access, refresh, expires_in, account_id, email,
   obtained_at }` (Anthropic `account` fields; Codex `id_token` JWT payload via `jwt_payload`).
8. `save_tokens` writes `$HOME/.config/bpi/auth/<provider>.json` (atomic write, then `fchmod`
   0600) and records `obtained_at`. `load_tokens` reads it back.
9. `ensure_access(provider)` returns a fresh access token, or refreshes within 300 s of expiry:
   Anthropic POSTs JSON to `https://platform.claude.com/v1/oauth/token` with the Claude Code
   scope set; Codex POSTs form to `https://auth.openai.com/oauth/token` with
   `refresh_reason=proactive_expiry`. Missing fields in the refresh response keep the stored
   values, and a failed refresh falls back to the stored access token.

## Native inference

`bpi run --provider anthropic` calls `Llm.Anthropic` (`src/anthropic.blood`): Anthropic Messages
JSON (system, grouped user/assistant blocks, tool_use/tool_result, images), SSE events mapped to
shared `Delta`, `Authorization: Bearer <access>`, `anthropic-version: 2023-06-01` and
`anthropic-beta: oauth-2025-04-20`. `bpi run --provider openai-codex` calls `Llm.Codex`
(`src/codex.blood`): Responses API JSON (instructions, input items, function_call/
function_call_output, tools), SSE events, `chatgpt-account-id`, `originator: bpi`,
`version: 0.172.0`, `x-codex-routing-hint: model=<model>`, and `store: false`.
`--base-url` points either adapter at a proxy or local fixture server.

`bpi setup` writes `~/.config/bpi/config.json` (`provider`, `model`); `effective_choice` gives
flag > saved default > ollama fallback for `run` and `tui`.

## Verification

Unit tests (`src/oauth_tests.blood`, `src/anthropic_tests.blood`, `src/codex_tests.blood`,
`src/config_tests.blood`): RFC 7636 PKCE vector, `url_encode`, authorize URLs, callback state
(missing, mismatched, duplicate, wrong path, percent-encoded valid), pasted redirect URL state
checks, JSON/form token and refresh bodies, Anthropic/Codex token and JWT parsing, freshness and
legacy expiry handling, provider table, request mapping, SSE assembly, stream errors and non-2xx
failures, config decoding and default precedence.

Local end-to-end fixture run (built binary, temp `HOME`, local HTTP server): `bpi setup` with
piped answers saved `deepseek`/`deepseek-v4-pro`; `bpi run` used that default and a later flag
override; stored-token `bpi run --provider anthropic` and `--provider openai-codex` sent the
expected auth headers and request bodies and streamed text; missing credentials exited 2; the
login loopback listener answered 400 for missing, mismatched and wrong-path states and kept
waiting. These are fixtures, not live provider sign-in.

Live status:
- Codex: an authenticated request using a fresh local Codex OAuth token reached the ChatGPT
  backend and was rejected with `429 usage_limit_reached`; no successful live completion yet.
- Anthropic: no fresh token was available locally without refreshing/rotating another client's
  stored grant, so live authenticated inference has not been run from this checkout.
- Interactive browser sign-in (`bpi login`) has not been completed with a real account here;
  callback handling and state rejection were exercised against the real loopback listener.

## Still missing

- Device-code flow for Codex headless login and Antigravity (`agy`) delegation.
- A successful live authenticated inference run for both providers (see above).
- Callback-paste concurrency while the browser listener is waiting (paste is offered after the
  3-minute wait or when the listener cannot bind).
- Credential directory (`~/.config/bpi/auth`) is created with the process umask; only the token
  file is explicitly chmod 0600.
