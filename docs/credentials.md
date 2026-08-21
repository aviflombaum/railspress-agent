# RailsPress Credentials

RailsPress stores local agent credentials in:

```text
~/.railspress_token
```

The file is a shell-compatible env file with one token assignment per RailsPress site:

```sh
RAILSPRESS_KARENHOA_TOKEN=rp_production_...
RAILSPRESS_EXAMPLE_TOKEN=rp_production_...
```

## File Permissions

Use owner-only permissions:

```sh
touch ~/.railspress_token
chmod 600 ~/.railspress_token
```

## Loading Tokens

Load all RailsPress token variables:

```sh
set -a
. ~/.railspress_token
set +a
```

Avoid printing token values. Prefer confirming which variable was loaded.

## Updating One Token

Use the helper:

```sh
scripts/upsert-token RAILSPRESS_KARENHOA_TOKEN "$RAILSPRESS_KARENHOA_TOKEN"
```

The helper preserves other site tokens and replaces only the named assignment.

## Token Types

RailsPress uses two token types:

- `rpb_...` bootstrap tokens: short-lived, one-time exchange tokens.
- `rp_...` API keys: bearer tokens for content endpoints.

Persist exchanged `rp_...` API keys. Do not persist `rpb_...` bootstrap tokens by default.
