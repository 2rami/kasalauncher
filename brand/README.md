# 브랜드

`brand.json` 하나가 맥 화면·Windows 화면·엔진 알림·브라우저 로그인 완료 페이지의 이름·색·글을 정한다. 색은 `[밝은 판, 어두운 판]` 쌍,
글은 `text.ko`·`text.en` 두 벌이다(같은 열쇠를 둘 다 채운다 — `zig build test` 가 빠진 열쇠를 잡는다). 앱 이름·소개의 영어판은 카탈로그의 `name_en`·`tagline_en`.
빌드에 그대로 박히니 이 파일만 바꿔 다시 구우면 옷이 바뀐다.

- `launcher-icon.png`: 런처 앱 아이콘 — 우산(카사) 하나 아래 넷이 같이 비를 피하는 그림. 윗줄 츠유(카사텀)·아메(카사펫), 아랫줄 시라유키(카사라이트)·시즈쿠(카사브라우저), 네 얼굴 크기를 고르게. 얼굴은 각 캐릭터 원화 기준.
  맥은 격자 여백을 둔 `macos/AppIcon-1024.png`, Windows 는 `windows/app.ico` 로 굽는다. 판 머리·로그인 페이지는 `launcher-icon-128.png`.
- `apps/<id>.png`: 앱 줄의 아이콘(160px). 안 깔린 앱도 그 얼굴로 보이게 런처가 싣는다. 카사스튜디오의 「하스」는 이 런처를 위해 새로 뽑았고, 카사라이트는 나기에서 시라유키로 바뀌었다(앱 아이콘과 같음).

`providers/` 의 로고는 각 회사의 것이다 — 이 레포의 MIT 라이선스에 들지 않는다.

- `github.svg`: [Primer Octicons](https://github.com/primer/octicons) `mark-github-24` (MIT, GitHub Inc.). GitHub 로그인 단추에만 쓴다.
- `google.svg`: Google 이 올려 둔 「G」 로고(`gstatic.com/firebasejs/ui/2.0.0/images/auth/google.svg`). Google 로그인 단추에만,
  [Google 로그인 브랜딩 지침](https://developers.google.com/identity/branding-guidelines)대로 바꾸지 않고 쓴다.
