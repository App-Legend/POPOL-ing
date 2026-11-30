// 일부러 설치하지 않은 패키지를 불러와요. "Cannot find module 'express'" 로 바로 끝나요.
console.log('nomodule: 시작하는 중');
const express = require('express');

express().listen(18090);
