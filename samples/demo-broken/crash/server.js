// 잘 뜬 뒤 5초쯤 지나 오류를 남기고 종료 코드 1로 꺼져요(실행 중 멈춤).
const http = require('http');

http.createServer((req, res) => res.end('ok')).listen(18091, () => {
  console.log('crash: http://localhost:18091 에서 기다리는 중');
  setTimeout(() => {
    console.error('Error: connect ECONNREFUSED 127.0.0.1:6379 (결제 대기열에 연결하지 못했어요)');
    process.exit(1);
  }, 5000);
});
