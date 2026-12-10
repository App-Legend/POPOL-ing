// 데모 웹. index.html 하나를 보여 주고, 화면에서 API(8081)의 상품 목록을 불러와요.
const http = require('http');
const fs = require('fs');
const path = require('path');

const PORT = 5174;
const page = fs.readFileSync(path.join(__dirname, 'index.html'));

http.createServer((req, res) => {
  res.writeHead(200, { 'Content-Type': 'text/html; charset=utf-8' });
  res.end(page);
}).listen(PORT, () => console.log(`web: http://localhost:${PORT} 에서 열려 있어요`));
