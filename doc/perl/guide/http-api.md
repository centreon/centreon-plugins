# HTTP API

How a plugin talks to an HTTP API through its custom mode, for whoever writes or reviews one. The client is [`http.pm`](../../../src/centreon/plugins/http.pm) with its backends in [`backend/http/`](../../../src/centreon/plugins/backend/http/); the custom mode is loaded by [`script_custom.pm`](../../../src/centreon/plugins/script_custom.pm). Terms: [glossary](../glossary.md).

## Rules

### Custom mode

- `plugin.pm` inherits `centreon::plugins::script_custom` and lists `custom/api.pm` in `custom_modes`. Modes never build a request: they call methods of `$options{custom}` (`get_jobs`, `request_api`).
- `new` declares the options ([options and filters](options-and-filters.md#validation)), creates `centreon::plugins::http->new(%options, default_backend => 'curl')` and, for a token, a `centreon::plugins::statefile`. `check_options` keeps only what a declaration cannot say; `settings` adds the headers once and calls `$self->{http}->set_options(%{$self->{option_results}})`.
- A new custom has no `set_options` nor `set_defaults` (`script_custom` fills `option_results` without them), no test on `$options{output}` or `$options{options}` in `new`, and reads `$self->{option_results}` directly.
- `--timeout` is declared with an explicit default. Other request settings are passed only when they differ from `http.pm` (`proto => 'http'`, `timeout => 5`, the `unknown_status` below): `request` ignores `undef` values and keeps its own.
- HTTP status thresholds are `--unknown-http-status`, `--warning-http-status`, `--critical-http-status`, never `--unknown-status`: the counter template creates that one for a status counter named `status`, and both would share one value. The default (`%{http_code} < 200 or %{http_code} >= 300`) makes `request` exit UNKNOWN with the code.
- Responses are decoded with `json_decode($content, output => $self->{output}, errstr => MSG_JSON_DECODE_ERROR)` from [`misc.pm`](../../../src/centreon/plugins/misc.pm), which exits UNKNOWN itself. An empty body is tested before (`is_empty`).

### Authentication

| The API wants... | Pattern |
|---|---|
| a login and password on each request | Basic: `credentials => 1, basic => 1`, `username`, `password`. A hand-built header uses `encode_base64($value, '')`. |
| a static token | An option such as `--api-token`, sent in `Authorization` or the product header. |
| a login call that returns a token with a lifetime | Token kept in a statefile named with `sha256_hex` of host, port and user, with its expiry; on a code outside 2xx, the token is cleaned and the request retried once. |
| OAuth2 client credentials | Same as a login token, with `--client-id` and `--client-secret`. |

The request that may get a stale token passes `unknown_status => ''`, `warning_status => ''`, `critical_status => ''`, tests `get_code()` itself, then retries with the user thresholds.

### Pagination

| The list is paged by... | Pattern |
|---|---|
| `offset`/`skip` and `limit`, with a total | Loop until the total, and also stop on an empty page or a missing total. |
| a next link or token in the body | Loop while it is present. |
| a `Link` header | Read it with `get_header(name => 'Link')`. |

### Server-side computation

When the API can compute the value (an aggregate, a rate, a server-side filter, such as PromQL `rate` and `sum` on a Prometheus API), the mode asks for the computed value instead of downloading raw series and computing them in Perl: smaller answers, and the API handles counter resets and missing points.

## Pitfalls

| Symptom | Cause | Fix |
|---|---|---|
| UNKNOWN on an expired token instead of a new login | The default HTTP threshold exits in `request` before the custom sees the code | Empty thresholds on that call, test the code, retry once. |
| Mandatory option refused although `--pass-manager` provides it | Declarative validation (`not_empty`) runs when options are parsed, before the password manager fills them | No `not_empty` on an option the password manager can set. |
| The POST body is not sent | With `curl`, `query_form_post` is sent only with a `Content-Type` header | Add the header. |
| A request takes 5 s to time out though no timeout is set | The custom does not declare `--timeout`: the `http.pm` default applies | Declare it with a default. |
| `HEAD` or `OPTIONS` sent as `GET` | The `curl` backend knows only `GET`, `POST`, `PUT`, `DELETE`, `PATCH` | Use `GET`. |
| Credentials in a pasted `--debug` output | The curl command and the headers are printed as is | Mask them before sharing. |
| `Cannot decode response` | The body is not JSON (error page, proxy, wrong path) | `--debug` shows it; check the URL and the authentication. |

## Reference implementations

- Custom mode, login token with retry, `skip`/`limit` pagination: [`apps/backup/veeam/vbr/restapi/custom/api.pm`](../../../src/apps/backup/veeam/vbr/restapi/custom/api.pm).
- OAuth2 client credentials: [`cloud/zscaler/ztb/restapi/custom/api.pm`](../../../src/cloud/zscaler/ztb/restapi/custom/api.pm).
- Continue token: [`cloud/openshift/api/custom/api.pm`](../../../src/cloud/openshift/api/custom/api.pm). `Link` header and HTTP 429: [`network/cisco/meraki/cloudcontroller/restapi/custom/api.pm`](../../../src/network/cisco/meraki/cloudcontroller/restapi/custom/api.pm).
