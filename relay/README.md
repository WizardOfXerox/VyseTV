# Self-Hosted Watch-Party Relay (Cloudflare Workers)

Optional zero-central-server WebSocket relay for VyseTV watch parties, modeled after `HarborCommunity/Harbor`'s `cf_relay.rs`.

## Setup

1. Install Wrangler: `npm i -g wrangler`
2. Authenticate: `wrangler login`
3. Create `wrangler.toml` in `relay/`:

```toml
name = "vysetv-relay"
main = "worker.js"
compatibility_date = "2026-01-01"

[[durable_objects.bindings]]
name = "ROOMS"
class_name = "PartyRoom"

[[migrations]]
tag = "v1"
new_sqlite_classes = ["PartyRoom"]
```

4. Deploy: `npx wrangler deploy`
5. Verify: `curl https://<your-worker>.workers.dev/health`
6. Paste `wss://<your-worker>.workers.dev` into VyseTV's custom relay setting (`play.partyRelayUrl`).
