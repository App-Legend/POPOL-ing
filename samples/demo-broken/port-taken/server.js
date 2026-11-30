// demo-shop 의 web 과 같은 5174 포트를 써요. demo-shop 이 떠 있으면 포트 충돌이 나요.
const http = require('http');

http.createServer((req, res) => res.end('port-taken')).listen(5174, () => console.log('port-taken: http://localhost:5174 에서 기다리는 중'));
