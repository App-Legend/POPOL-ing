// .env 의 PAYMENT_API_KEY 가 있어야 뜨는 서버예요. 값은 로그에 찍지 않아요.
const http = require('http');

if (!process.env.PAYMENT_API_KEY) {
  console.error('needs-env: PAYMENT_API_KEY 가 없어요. .env.example 을 복사해 .env 를 만들어 주세요.');
  process.exit(1);
}

http.createServer((req, res) => res.end('ok')).listen(18092, () => console.log('needs-env: http://localhost:18092 에서 기다리는 중'));
