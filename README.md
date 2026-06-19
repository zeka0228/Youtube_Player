# Youtube_Player

Flutter + YouTube Data API v3 기반 영상 재생 + **동적 추천** 모바일 앱.
(모바일 프로그래밍 기말 프로젝트 · 202310032 임준혁)

동기들이 영상 리스트를 하드코딩한 것과 달리, **API 기반 동적 추천**으로 차별화하는 것이 핵심 목표.

## 핵심 컨셉

- **재생**: `youtube_player_iframe` (`.fromVideoId`, 재생엔 API 키 불필요)
- **추천**: YouTube Data API v3 검색 1회(100유닛)로 → 동일 채널 영상 + 관련 타 채널 2개 영상(랜덤) 파싱
- **차별점**: 영상 클릭 시마다 추천 리스트가 동적으로 갱신

> `search.list`의 `relatedToVideoId`는 2023-06-12 deprecated. 키워드 검색 결과에서 관련 채널을 파생시켜 근사한다.

## 기술 스택

| 영역 | 선택 |
|---|---|
| 재생 | `youtube_player_iframe` |
| HTTP | `http` |
| 상태관리 | `setState` + `StatefulWidget` |
| API 키 | `--dart-define=YT_API_KEY=...` (하드코딩 금지) |

## 실행

```bash
flutter pub get
flutter run --dart-define=YT_API_KEY=<YOUR_KEY>
```

> ⚠️ **API 키는 절대 커밋 금지.** `--dart-define`으로 런타임 주입하며, `.env`·`api_keys.dart` 등은 `.gitignore`로 차단되어 있음.

## 디렉터리 구조

```
lib/
 ├─ main.dart
 ├─ config/      # --dart-define 키 읽기 (api_config.dart)
 ├─ models/      # VideoItem, VideoDetail, Recommendations
 ├─ services/    # youtube_api.dart (Data API v3)
 ├─ logic/       # recommendation_engine.dart (추천 파싱)
 ├─ widgets/     # player_box.dart, video_card.dart
 └─ screens/     # home_screen.dart
```

## 개발 로드맵

1. 프로젝트 셋업 — 생성, 패키지, GCP에서 Data API v3 활성화 + 키 발급
2. 서비스 레이어 — `youtube_api.dart` + 데이터 모델
3. 플레이어 — `player_box.dart` + `home_screen` 골격
4. 추천 엔진 — `recommendation_engine.dart` (검색 1회 → 3종 파싱)
5. UI — 다크 카드 + 섹션 + 현재 재생 하이라이트
6. 마무리 — 검색바 + 캐싱 + 에러/로딩 처리

## 기여 워크플로

- 새 기능마다 브랜치 생성 → 커밋 → 푸시 → PR
