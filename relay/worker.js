// Self-hosted Cloudflare Worker WebSocket relay for VyseTV watch parties.
// Inspired by HarborCommunity/Harbor's cf_relay.rs — zero central server required.
// Deploy via Wrangler (`npx wrangler deploy`) using a Durable Object room class.

export default {
  async fetch(request, env) {
    const url = new URL(request.url);
    if (url.pathname === '/health') {
      return new Response(JSON.stringify({ ok: true, service: 'vysetv-relay' }), {
        headers: { 'content-type': 'application/json' },
      });
    }
    const room = (url.searchParams.get('room') || '').trim();
    if (!room || !/^[a-zA-Z0-9_-]{4,64}$/.test(room)) {
      return new Response('Invalid or missing ?room=<id>', { status: 400 });
    }
    const id = env.ROOMS.idFromName(room);
    return env.ROOMS.get(id).fetch(request);
  },
};

export class PartyRoom {
  constructor(state) {
    this.state = state;
    this.clients = new Set();
  }

  async fetch(request) {
    if (request.headers.get('Upgrade') !== 'websocket') {
      return new Response('Expected WebSocket upgrade', { status: 426 });
    }
    const pair = new WebSocketPair();
    const [client, server] = Object.values(pair);
    server.accept();
    this.clients.add(server);

    const drop = () => {
      this.clients.delete(server);
      try { server.close(); } catch {}
    };

    server.addEventListener('message', (ev) => {
      for (const peer of this.clients) {
        if (peer !== server) {
          try { peer.send(ev.data); } catch { this.clients.delete(peer); }
        }
      }
    });
    server.addEventListener('close', drop);
    server.addEventListener('error', drop);

    return new Response(null, { status: 101, webSocket: client });
  }
}
