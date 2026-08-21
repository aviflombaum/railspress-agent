# RailsPress Bootstrap Flow

Use this flow when a RailsPress admin page provides a bootstrap token.

## One-Time Exchange

```sh
export RAILSPRESS_BOOTSTRAP_TOKEN="<YOUR_BOOTSTRAP_TOKEN>"
export RAILSPRESS_KARENHOA_TOKEN="$(
  curl -s -X POST \
    -H "Authorization: Bearer ${RAILSPRESS_BOOTSTRAP_TOKEN}" \
    https://karenhoa.ai/railspress/api/v1/agent_keys/exchange \
    | ruby -rjson -e 'print JSON.parse(STDIN.read).dig("data","api_key","token")'
)"
```

## Persist the Exchanged API Key

```sh
~/.railspress/agent/scripts/upsert-token \
  RAILSPRESS_KARENHOA_TOKEN \
  "$RAILSPRESS_KARENHOA_TOKEN"
```

This writes or replaces one line in `~/.railspress_token`:

```sh
RAILSPRESS_KARENHOA_TOKEN=rp_production_...
```

## Verify

```sh
curl -H "Authorization: Bearer $RAILSPRESS_KARENHOA_TOKEN" \
  https://karenhoa.ai/railspress/api/v1/prime
```

Successful verification means future sessions can load `~/.railspress_token` and reuse the integration.
