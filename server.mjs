import http from "node:http";
import { URL } from "node:url";
import { WebSocket, WebSocketServer } from "ws";
import { TikTokLiveConnection, isStreakEnd } from "@tokioapp/connector";

const PORT = Number(process.env.PORT || 10000);
const USERNAME = (process.env.TIKTOK_USERNAME || "bokbocegi10").replace(/^@/, "");
const ALLOWED_ORIGIN = process.env.ALLOWED_ORIGIN || "https://cannflyy0.github.io";

const server = http.createServer((req, res) => {
  if (req.url === "/health") {
    res.writeHead(200, { "content-type": "application/json; charset=utf-8", "cache-control": "no-store" });
    res.end(JSON.stringify({ ok: true, service: "bocek-live-bridge", tiktok: state, username: USERNAME }));
    return;
  }
  res.writeHead(200, { "content-type": "text/plain; charset=utf-8" });
  res.end("Bocek LIVE bridge is running. Connect through /live WebSocket.");
});

const wss = new WebSocketServer({ noServer: true });
const clients = new Set();
let connection = null;
let connecting = false;
let state = "idle";
let retryTimer = null;
let idleTimer = null;

function send(client, payload) {
  if (client.readyState === WebSocket.OPEN) client.send(JSON.stringify(payload));
}
function broadcast(payload) {
  for (const client of clients) send(client, payload);
}
function setState(next, detail = "") {
  state = next;
  broadcast({ type: "status", status: state, detail });
}

async function startTikTok() {
  if (connection || connecting || clients.size === 0) return;
  connecting = true;
  setState("connecting", "TikTok LIVE aranıyor: @" + USERNAME);
  const live = new TikTokLiveConnection(USERNAME);
  connection = live;

  live.on("gift", (gift) => {
    if (!isStreakEnd(gift)) return;
    const name = gift.gift?.name || gift.giftName || "Hediye";
    const count = Math.max(1, Number(gift.repeatCount || 1));
    const coins = Math.max(0, Number(gift.gift?.diamondCount || gift.diamondCount || 0)) * count;
    broadcast({
      type: "gift",
      username: gift.user?.nickname || gift.user?.uniqueId || "İzleyici",
      giftName: name,
      count,
      coins,
      giftId: gift.gift?.id || gift.giftId || null
    });
  });

  live.on("disconnected", ({ reason, willReconnect } = {}) => {
    if (willReconnect) setState("reconnecting", String(reason || "Bağlantı yenileniyor"));
    else setState("offline", String(reason || "Yayın bağlantısı kesildi"));
  });

  live.on("error", (error) => {
    broadcast({ type: "error", message: String(error?.message || error || "TikTok bağlantı hatası") });
  });

  try {
    await live.connect();
    setState("online", "@" + USERNAME + " yayınına bağlandı");
  } catch (error) {
    if (connection === live) connection = null;
    setState("offline", String(error?.message || "Yayın bulunamadı. LIVE açık mı?"));
    if (clients.size && !retryTimer) {
      retryTimer = setTimeout(() => {
        retryTimer = null;
        startTikTok();
      }, 15000);
    }
  } finally {
    connecting = false;
  }
}

server.on("upgrade", (request, socket, head) => {
  const origin = request.headers.origin;
  if (origin && origin !== ALLOWED_ORIGIN) {
    socket.write("HTTP/1.1 403 Forbidden\r\n\r\n");
    socket.destroy();
    return;
  }
  const url = new URL(request.url, "http://localhost");
  if (url.pathname !== "/live") {
    socket.write("HTTP/1.1 404 Not Found\r\n\r\n");
    socket.destroy();
    return;
  }
  wss.handleUpgrade(request, socket, head, (ws) => wss.emit("connection", ws, request));
});

wss.on("connection", (client) => {
  if (idleTimer) {
    clearTimeout(idleTimer);
    idleTimer = null;
  }
  clients.add(client);
  send(client, { type: "status", status: state, detail: "@" + USERNAME });
  startTikTok();

  client.on("close", () => {
    clients.delete(client);
    if (clients.size === 0) {
      idleTimer = setTimeout(async () => {
        if (clients.size || !connection) return;
        const old = connection;
        connection = null;
        try { await old.disconnect(); } catch {}
        setState("idle", "İzleyici paneli kapandı");
      }, 30000);
    }
  });
});

server.listen(PORT, "0.0.0.0", () => {
  console.log("Bocek LIVE bridge listening on " + PORT);
});
