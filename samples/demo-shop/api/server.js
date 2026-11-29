// 데모 API. 설치할 패키지 없이 Node 기본 모듈만 써요.
// /health 는 DB 포트(54329)에 연결되는지 보고 {"status":"ok","db":"up"} 처럼 답해요.
const http = require('http');
const net = require('net');

const PORT = 8081;

function dbUp() {
  return new Promise((resolve) => {
    const socket = net.connect({ host: '127.0.0.1', port: 54329 });
    socket.setTimeout(1000);
    socket.once('connect', () => { socket.destroy(); resolve(true); });
    socket.once('timeout', () => { socket.destroy(); resolve(false); });
    socket.once('error', () => resolve(false));
  });
}

const products = [
  { id: 1, name: '포폴링 머그컵', price: 12000 },
  { id: 2, name: '운동장 스티커', price: 3000 },
];

http.createServer(async (req, res) => {
  res.setHeader('Access-Control-Allow-Origin', '*');
  if (req.url === '/health') {
    const up = await dbUp();
    res.writeHead(up ? 200 : 503, { 'Content-Type': 'application/json' });
    res.end(JSON.stringify({ status: up ? 'ok' : 'db-down', db: up ? 'up' : 'down' }));
    return;
  }
  if (req.url === '/products') {
    res.writeHead(200, { 'Content-Type': 'application/json; charset=utf-8' });
    res.end(JSON.stringify(products));
    return;
  }
  res.writeHead(404);
  res.end();
}).listen(PORT, () => console.log(`api: http://localhost:${PORT} 에서 기다리는 중`));
