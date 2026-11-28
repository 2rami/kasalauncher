# 브랜드

`brand.json` 하나가 맥 화면·Windows 화면·브라우저 로그인 완료 페이지의 이름·색·문구를 정한다. 색은 `[밝은 판, 어두운 판]` 쌍이다.
빌드에 그대로 박히니 이 파일만 바꿔 다시 구우면 옷이 바뀐다.

- `launcher-icon.png`: 런처 앱 아이콘 — 카사텀·카사데스크·카사라이트·카사브라우저 캐릭터 넷이 모인 그림(codex imagegen, 네 앱 아이콘을 참고 그림으로).
  맥은 격자 여백을 둔 `macos/AppIcon-1024.png`, Windows 는 `windows/app.ico` 로 굽는다. 판 머리·로그인 페이지는 `launcher-icon-128.png`.
- `apps/<id>.png`: 앱 줄의 아이콘(160px). 안 깔린 앱도 그 얼굴로 보이게 런처가 싣는다. 카사스튜디오의 「하스」는 이 런처를 위해 새로 뽑았다.

`providers/` 의 로고는 각 회사의 것이다 — 이 레포의 MIT 라이선스에 들지 않는다.

- `github.svg`: [Primer Octicons](https://github.com/primer/octicons) `mark-github-24` (MIT, GitHub Inc.). GitHub 로그인 단추에만 쓴다.
- `google.svg`: Google 이 올려 둔 「G」 로고(`gstatic.com/firebasejs/ui/2.0.0/images/auth/google.svg`). Google 로그인 단추에만,
  [Google 로그인 브랜딩 지침](https://developers.google.com/identity/branding-guidelines)대로 바꾸지 않고 쓴다.
