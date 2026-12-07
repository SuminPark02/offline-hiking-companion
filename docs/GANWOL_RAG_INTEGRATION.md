> 2026-11-26 HR replay update: main virtual hiking now replays the unchanged PhysioNet v1.0.1 AEROBIC/S01 HR.csv (1 Hz, 2,031 samples) on the same accelerated elapsed clock as the synthetic route. Replay ends without looping or holding the final value. Published S01 age 21 is used only for replay; live Watch data uses the optional adult age entered in Settings. The AHA 220-minus-age and 50-85% calculation is a general exercise reference, never a medical or safety classification. A/B prompts and session observations carry source, replay status, age basis and reference values in heart_rate_context. GPS, elevation, steps and battery remain synthetic and were not measured together with HR. Original CSV, age excerpt, provenance, citation and ODC-By license are in HikingCore/Resources/PhysioNetS01.

# 간월 번들 데이터·RAG의 앱 연결

> 2026-11-26 페이스 입력: 최근 Naismith 30초 창의 분류·원래 속도·보정 등가 속도·고도 변화/출처·하산 보정·단계가 A/B 입력의 `pace_context`에 연결되었습니다. A의 기존 `sensor_state`에도 pace_status/phase/walking_speed_kmh/pace_policy_version을 채웁니다. 45초 초과 값은 UNKNOWN/null로 두며 가상 값은 VIRTUAL_FIXTURE로 표시합니다. 페이스 질문의 수치 문장은 앱 계산값으로 구성하고 기존 B 검증을 거칩니다. 센서값만으로 사용자 증상이나 ETA를 생성하는 기능은 아닙니다. 새 연결 테스트 6개와 전체 Swift 테스트 68개가 통과했으며, 이 결과는 모델 실응답 정확도 평가가 아닙니다.


2026-11-24. 기존의 사실 13건 전용 어댑터를 확장해, 원본 SQLite DB와 상태·행동·참고 절차 조회를 네이티브 Swift에서 연결했다. Python 서버나 외부 LLM API는 사용하지 않는다.

## 앱에 포함한 원본 데이터

`native/Sources/HikingLLM/Resources/GanwolRAG/`:

| 파일 | 크기 | 내용 |
|---|---:|---|
| `runtime.sqlite` | 13,365,248바이트 | 산행 사실·사례·출처·시설 운영 참고·응급처치·상태 확인 자료 등 원본 DB 전체 |
| `knowledge.sqlite` | 159,744바이트 | 행동 46건·상태 정책 59건·출처·검토 메타데이터 |
| `location_pack.json` | 563,883바이트 | 간월산 OSM 경로·지명·출처 지도팩 |
| `provenance.json` | — | 원본 파일 해시·연구용 상태 |

전달 패키지 `runtime/ganwol_retrain_v7/`의 원본을 바이트 변경 없이 복사했다. 응급처치 묶음 25건·운영 자료 12건과 `production_ready=false`, 의료 검토 미완료 정보를 유지한다. 모델은 기존 학습된 v7 1.5B 하나다.

## 앱에서 실제 사용하는 순서

1. 현재 질문·관측과 이전에 수락된 사용자 보고·대화 문맥으로 A 프롬프트와 동적 스키마를 만든다. 사용자 근거와 실제 앞선 안내를 구분한다.
2. LLM A가 질문·상태·대상·부정·시점·상태 갱신 의도를 JSON으로 생성한다. 원문 근거 enum과 스키마를 검사한다.
3. 제한된 한국어 부정·과거·가정·명시적 호전·중증도 변경 정규화를 적용하고 다시 검사한다. 모호한 호전은 상태 전체를 자동 해제하지 않는다.
4. 읽기 전용 SQLite에서 상태 정책·행동·사례 질문·조건·출처·운영 자료를 조회한다. Python을 iPhone에서 실행하는 방식이 아니다.
5. 현재 보고만 현재 조치를 활성화한다. 과거·부정·가정은 즉시 처치로 승격하지 않는다. 같은 대상의 상충 조치는 확인 질문으로 돌리고, 의식/삼킴 위험 보고와 충돌하는 경구 절차 등은 차단한다.
6. 검색 결과로 B 프롬프트와 이번 요청만의 스키마를 생성한다. B가 선택한 ID·우선순위·이동 제한이 코드의 예상 선택과 정확히 일치해야 성공이다.
7. 검증된 DB 문장과 센서값을 조립해 표시한다. 전체 절차는 **상세 안내 · 조건과 출처**에서 펼쳐 볼 수 있다. 조건·주의·확인일·출처를 잘라서 짧은 처치 문장으로 만들지 않는다.
8. B 검증·취소 확인까지 성공한 뒤에만 새 보고 상태와 실제 답변 질문을 대화 문맥에 반영한다. 실패한 B가 상태를 바꾸지 않는다.

모델의 자유 문장을 바로 의료 안내·경로 명령으로 실행하지 않는다. 기존 경로 엔진과 이탈·도움 요청 알림은 그대로 별도 동작한다.

## 대화 상태·관측

- 수락된 보고는 **앱 실행 중 메모리**에 유지한다. 시간이 지났다고 미해결 보고를 자동 해제하지 않는다.
- 최근 20분의 실제 수집 스냅샷과 최근 앞선 안내·질문을 A 입력으로 제공한다. 빠진 5분 구간은 `MISSING`으로 유지한다.
- 산행 중 5분 간격과 수락된 답변 시점에 관측을 기록한다. 센서가 증상을 새로 확인했다고 표시하지 않는다.
- 대화 옵션 → **새 대화 시작 · 보고 상태 초기화**로 명시적으로 초기화한다. 앱 종료 후 세션 복원은 아직 구현하지 않았다.
- 일반 대화와 상태는 서버에 업로드하거나 새 파일로 자동 저장하지 않는다. 고정 가상 입력의 개발용 시험 결과는 별도 산출물이다.

## 지도·운영·명령의 경계

- 기존 앱 등산로 ID와 지도팩 OSM edge ID의 매핑은 확인되지 않았다. 현재 위치를 `CONFIRMED` 지도 매칭으로 꾸미거나 번들 경로를 안전한 복귀 경로로 제시하지 않는다.
- 유효한 위치에서 가까운 지도 지명을 **직선거리 참고**로 상세 표시한다. 도보 거리·현재 통행 허가와 구분하고 OSM 출처·ODbL 표시를 보존한다.
- 시설 일반 운영시간은 정적 참고다. 현재 영업·물 재고·음용 적합·대피 가능 여부는 미확인으로 유지한다. 이 앱에는 최신 운영 관측 피드가 연결돼 있지 않다.
- `app.mute`·`app.record` 등의 요청 ID를 해석해도 현재는 실제 제어 handler를 실행하지 않는다. 접수와 실행을 구분해 표시한다.
- 신불산에 간월산 정적 사실·운영 자료를 적용하지 않는다. 의료·상태 참고는 별도로 사용자 보고에 연결한다.

## 원본 Python 구현과의 차이

이는 네이티브 앱용 이식이며, Python 코드 전체와 비트 단위로 같은 구현이라고 주장하지 않는다. 원본 DB 전체를 앱에 포함했지만, 모든 테이블의 모든 분기와 전체 Python 평가 사례의 동등성을 검증한 것은 아니다.

주요 차이는 읽기 전용 로컬 DB, 메모리 기반 세션, 제한된 한국어 정규화, 앱 기존 경로 엔진의 잔여 거리·센서값 사용, 지도 매칭 미확인, 최신 운영 관측 미연결이다. 원본 `production_ready=false`를 바꾸지 않았다. 원본 학습 평가 정확도나 기존 60회 성능 수치를 새 RAG 파이프라인의 정확도·지연으로 재사용하지 않는다.

## 코드 위치

- `GanwolRAG.swift`: SQLite 조회, 상태별 검색·행동 계획, 조건·출처 카드, B 계약.
- `GanwolSession.swift`: 트랜잭션 상태 갱신, 근거 보존, 20분 관측·대화.
- `GanwolInterpretation.swift`: 원문 범위에 묶인 제한적 해석 보정.
- `GanwolV7.swift`: A 프롬프트·동적 스키마, 센서·사실 처리, GBNF 생성·검사.
- `QwenRuntime.swift`: 직렬 온디바이스 A/B 추론·검증 후 세션 반영.
- `HikingView.swift`: 상세 안내를 펼쳐 조건·출처 확인.

새 검증 방식 ID: `ganwol-v7-native-sqlite-rag-v2`.

```sh
swift test --package-path native
swift run --package-path native QwenSmoke '발목을 삐끗해서 아파'
swift run --package-path native QwenSmoke --rag-sequence
```

실기기 앱에 반영하려면 Xcode에서 다시 빌드·설치해야 한다. 파일을 옮긴 것만으로 기존 설치 앱이 바뀌지는 않는다.

## 이번 검증 결과

- Swift 테스트 56개(기존 44개 + RAG 연결 12개) 통과.
- iPhone + Watch Release 통합 빌드(서명 없음) 통과. iOS 앱 번들의 두 SQLite 경로가 실제 파일로 해석되는 것도 확인했다.
- 원본 DB·지도팩 3개 파일의 SHA-256이 전달 번들과 일치한다.
- Mac의 실제 1.5B 모델에서 ‘발목을 삐끗해서 아파’ → ‘지금 발목 통증이 없어졌어’ 두 턴 A/B 추론 성공. 첫 턴에는 관절 참고 절차·조건·출처 카드, 두 번째에는 해당 보고 해제를 확인했다. [가상 입력 원본 결과](data/rag-integration-2026-11-24/mac-synthetic-two-turns.json).
- [검증 기록·코드 해시](data/rag-integration-2026-11-24/validation.json). 이 두 턴을 전체 질문 정확도나 임상 검증으로 해석하지 않는다.
- 작업 당시 iPhone이 연결되지 않아 새 앱 실기기 설치는 수행하지 않았다. 워치 실기기 설치 문제와 이 RAG 변경은 별개다.
- 성능 비교 모드에서는 요청마다 대화 상태만 초기화하고 모델은 재사용한다. 일반 대화는 세션 문맥을 유지한다. 기존 60회(v1)와 새 RAG(v2)의 성능을 같은 파이프라인 결과로 섞지 않는다.
