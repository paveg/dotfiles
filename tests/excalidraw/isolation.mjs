// Whether Chrome, launched the way the renderer launches it (launchChrome), lets a page reach anything over
// HTTP, WebSocket, or WebRTC's UDP. page.route is left out on purpose: it already refuses HTTP, and this checks the layer
// below it, which holds even if a request slips past the route.
//
//   node isolation.mjs <renderer lib dir> isolated   exit 0 when no listener heard anything
//   node isolation.mjs <renderer lib dir> open       exit 0 when every listener heard something (the control)
import { createServer } from "node:net";
import { createSocket } from "node:dgram";
import { createRequire } from "node:module";
import { join } from "node:path";
import { pathToFileURL } from "node:url";

const [libDir, mode] = process.argv.slice(2);
if (!libDir || !["isolated", "open"].includes(mode)) {
  console.error("usage: isolation.mjs <renderer lib dir> isolated|open");
  process.exit(2);
}
const { launchChrome } = await import(pathToFileURL(join(libDir, "lib.mjs")).href);
const { chromium } = createRequire(join(libDir, "render.mjs"))("playwright-core");

const heard = { tcp: 0, udp: 0 };
const tcp = createServer((socket) => {
  heard.tcp += 1;
  socket.destroy();
});
await new Promise((done) => tcp.listen(0, "127.0.0.1", done));
const udp = createSocket("udp4");
udp.on("message", () => {
  heard.udp += 1;
});
await new Promise((done) => udp.bind(0, "127.0.0.1", done));
const tcpPort = tcp.address().port;
const udpPort = udp.address().port;

const browser = mode === "isolated" ? await launchChrome(chromium) : await chromium.launch({ channel: "chrome", headless: true });
try {
  const page = await browser.newPage();
  await page.goto("about:blank");
  await page.evaluate(
    async ({ tcpPort, udpPort }) => {
      const settle = (ms) => new Promise((done) => setTimeout(done, ms));
      fetch(`http://127.0.0.1:${tcpPort}/fetch`, { mode: "no-cors" }).catch(() => {});
      try {
        new WebSocket(`ws://127.0.0.1:${tcpPort}/ws`);
      } catch {}
      const peer = new RTCPeerConnection({ iceServers: [{ urls: `stun:127.0.0.1:${udpPort}` }] });
      peer.createDataChannel("probe");
      await peer.setLocalDescription(await peer.createOffer());
      await settle(3000);
    },
    { tcpPort, udpPort },
  );
} finally {
  await browser.close();
  tcp.close();
  udp.close();
}

console.log(`${mode}: tcp ${heard.tcp}, udp ${heard.udp}`);
const reached = heard.tcp > 0 || heard.udp > 0;
const everyChannel = heard.tcp > 0 && heard.udp > 0;
process.exit(mode === "isolated" ? (reached ? 1 : 0) : everyChannel ? 0 : 1);
