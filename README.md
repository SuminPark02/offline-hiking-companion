# Offline Hiking Companion

## Demo video

[산행 앱 데모 영상 보기](docs/media/hiking-demo.mp4)

## GitHub 소스 구성

이 저장소에는 iPhone·Apple Watch 앱 소스, 테스트, 내장 지도·RAG 리소스, llama.cpp 런타임과 라이선스, 백엔드, 웹 데모 및 위 데모 영상을 포함합니다. 모델 가중치, 원본 학습 번들, 기기 실험 원시 로그, 기타 원본 녹화, 배포 ZIP 및 로컬 백업은 포함하지 않습니다.

기기 내 LLM을 사용하려면 별도로 전달받은 `qwen25_1p5b-v7-Q4_K_M.gguf`를 `native/Sources/HikingLLM/Models/`에 넣으세요. 다른 모델로 교체할 때는 [모델 설정 문서](docs/TRAINED_MODEL.md)와 `native/Sources/HikingLLM/Resources/model-manifest.json`을 함께 확인하세요. `tools/`의 학습 번들·실험 관련 도구는 제외된 원본 자료를 별도로 준비해야 합니다. iPhone 설치 시 Xcode에서 본인의 개발 팀과 서명 설정을 지정해야 합니다.

> 현재 연결 업데이트: 간월 번들의 원본 SQLite 데이터와 상태·행동·참고 절차 RAG를 네이티브 앱으로 연결했습니다. [현재 동작·검증 범위](docs/GANWOL_RAG_INTEGRATION.md)를 확인하세요. 아래의 “미연결” 설명은 이전 버전 기록입니다.

현재 기본 모델은 **학습된 간월산 v7 · Qwen 1.5B Q4_K_M**입니다. [교체 내용·지원 범위·재측정 방법](docs/TRAINED_MODEL.md)을 먼저 확인하세요. 이전 Qwen 0.5B 문서와 성능 수치는 과거 버전 기록입니다.

실제 iPhone·Apple Watch 앱을 위한 프론트엔드, 센서 연결, 백엔드의 첫 구현입니다.
기존 브라우저 UI 데모는 `dist/`에 그대로 있습니다.

- **[Xcode에 소스 넣는 순서](native/SETUP.md)** — 타깃별 파일·권한·서버·GPX·지도 준비
- **[LLM·등산 경로 모델 연결 README](native/MODEL_INTEGRATION_README.md)** — 연결 위치·담당자 산출물·통합 순서
- [지인에게 배포하기](docs/DISTRIBUTION.md) — TestFlight 이메일 초대·무료 개발 설치의 차이
- [Qwen 0.5B 실행·교체](docs/QWEN_SETUP.md) — 상태 JSON·기기 내 추론·안전 알림
- [온디바이스 용량·성능·발열 현황](docs/ON_DEVICE_PROFILE.md) — 확인한 앱 크기·추론 설정·실기기 측정 계획
- [기능별 입력·출력 흐름도](docs/DATA_FLOW.md) — LLM 입력·규칙 처리·질문 fallback 조건
- [오프라인 지도·현재 GPS](docs/OFFLINE_MAPS.md) — 앱 내장 지형도·포함 범위·실기기 확인
- [모델 담당자 연결 계약](docs/LLM_HANDOFF.md) — 모델 학습/추론은 별도 담당
- [백엔드 API](docs/API.md)
- [구현 상태·미검증 항목](docs/STATUS.md)

```sh
python3 -m unittest discover -s backend/tests -v
python3 -m unittest discover -s tools/tests -v
```

Python 테스트 9개와 Swift 경로·두 산 데이터·워치·Q&A·오프라인 지도 테스트 35개 통과. iPhone·Watch Release 통합 서명 없는 빌드 통과. 실기기 센서·음성·현장 동작은 검증 전입니다.
사용자가 제공한 간월산(연속 선 20개·지점 21개)과 신불산(연속 선 126개·지점 188개)을 앱에 포함했습니다 (2016년 자료, 현장 검증 전). 두 산 주변의 실제 고도 기반 오프라인 지형도(약 7.7MB)도 기본 포함됩니다. [경량화 결과와 한계](docs/PERFORMANCE.md).

---

## 기존 웹 데모 문서


A UI prototype for a graduate on-device AI course project. The demo uses an illustrative Ganwolsan route with a Y-junction, a marked rest area, offline badges, and current elevation on both devices. It illustrates context-aware hiking guidance on iPhone and Apple Watch: a topographic map above, with a notification card partially overlapping its lower edge.

This is a browser-based, scripted demo. It does not run an AI model, connect to devices, collect HealthKit/GPS data, or use a real trail dataset. Heart rate, distance and location are illustrative. The project name describes the intended product; it does not imply that an offline inference pipeline has been implemented.

## Run locally

Open `dist/index.html` in a browser. No installation is required. Alternatively:

```bash
python3 -m http.server 8765 --directory dist
```

Open `http://localhost:8765` on the same machine. For a remote IDE, forward port 8765 first.

## Demo controls

- Choose On the trail, Take a break, Off route, or Summit reached.
- Play demo advances through the four scenarios every 3.5 seconds and stops.
- Choosing a scenario manually stops playback.
- Reset stops playback and restores the first scenario.
- Save scene as PNG downloads a 1600×1000 presentation image.
- Pre-exported presentation images are in `dist/images/`.

Both device views share scene data. The watch map focuses on the area around the current simulated location. The topographic terrain and route are drawn locally with Canvas; no map service or API key is needed. The demo works locally without network access. System fonts, locally drawn maps and embedded icons avoid external requests. Opening the local HTML file works with networking disabled. The hosted link needs an initial connection; no service-worker cache or installable PWA is provided.

## Files

- `dist/index.html`: English-language interface and device layouts
- `dist/style.css`: responsive styling and floating notification cards
- `dist/app.js`: terrain drawing, scripted scenes, playback and image export

## Validation

Browser checks cover synchronized readings in all four scenes, four PNG exports, reset, complete automatic playback, manual interruption, mobile/tablet horizontal overflow and JavaScript errors. Local-file loading, scenario changes and PNG export were also checked with browser networking disabled. No native iPhone/watchOS build or model inference has been tested because those are outside this UI prototype.
