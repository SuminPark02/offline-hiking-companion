# LLM·등산 경로 모델 연결 안내

> 2026-11-26 페이스 연결: 전달받은 `Naismith.swift`와 `HikeModel.swift`의 페이스 훅을 최신 iPhone 코드에 병합했습니다. `iOS/Naismith.swift`가 산행 시작 시 임시 Markdown을 만들고, 유효 센서를 5초 간격으로 처리하여 30초 창의 속도·고도 변화·하산 보정·페이스를 기록합니다. 설정 → 산행 페이스에서 최근 결과와 파일을 확인할 수 있습니다. 저장 선택 시 Application Support/Hiking/memory/<산행 ID>_pace.md에 보관하고, 미저장 종료 시 임시 파일을 지웁니다. 가상 산행은 배속을 적분한 가상 시간을 사용하며 기록에 VIRTUAL_FIXTURE를 표시하고 종료 시 삭제합니다. 최근 페이스는 QuestionContext.pace → CompanionState.pace → LLM A/B의 pace_context 및 기존 sensor_state 필드로 전달합니다. 실제 관측 시각 기준 45초가 지나거나 값이 비정상이면 제외합니다. 가상 산행은 data_source=VIRTUAL_FIXTURE로 구분합니다. ETA 계산은 포함하지 않습니다. 원본 파일은 프로젝트 최상위에 보존했습니다.

> 현재 연결 업데이트: 간월 번들의 원본 SQLite 데이터와 상태·행동·참고 절차 RAG를 네이티브 앱으로 연결했습니다. [현재 동작·검증 범위](../docs/GANWOL_RAG_INTEGRATION.md)를 확인하세요. 아래의 “미연결” 설명은 이전 버전 기록입니다.

> 2026-11-24: 기본 모델을 학습된 간월산 v7 1.5B로 교체했습니다. [현재 연결과 미지원 범위](../docs/TRAINED_MODEL.md)가 아래의 과거 0.5B 설명보다 우선합니다.

이 문서는 모델 담당자와 앱 담당자가 함께 보는 인수인계 안내입니다.
파인튜닝·모델 선정·가중치·추론 런타임은 모델 담당자가 준비하고, 앱 담당자는 아래 연결부에 통합합니다.
현재 공식 Qwen 0.5B 기기 내 연결을 추가했습니다. [Qwen 실행·모델 교체 안내](../docs/QWEN_SETUP.md)를 먼저 확인하세요. 개인 소요시간 예측·전체 코스 탐색 모델은 아직 미연결입니다.

## 1. 현재 동작과 연결 위치

| 기능 | 현재 구현 | 모델 추가 시 변경 위치 |
| --- | --- | --- |
| 질문 응답 | Qwen 0.5B + 실패 시 규칙 응답 | `HikeModel.questionProvider` |
| 이동 중 안내 문구 | Qwen 0.5B + 엔진 기본 안내 | `HikeModel.guidanceProvider` |
| 남은 거리·이탈·도착 판정 | `NavigationEngine` | `Sources/HikingCore/Navigation.swift`, `iOS/HikeModel.swift` |
| 코스 선택 | 원본 데이터의 연속된 구간과 방향 선택 | `HikeModel.chooseSegment`, `HikingView.swift`의 코스 선택 화면 |
| 개인 예상 소요시간 | 미구현 | 예측용 계약·화면·Watch 전송 필드를 새로 추가 |

이 문서의 소스 경로는 `native/` 기준입니다. 상세 LLM 계약은 [LLM_HANDOFF.md](../docs/LLM_HANDOFF.md)에 있습니다.

현재 흐름:

```text
iPhone GPS·걸음 수 + Watch 심박수
  → HikeModel → NavigationEngine → 지도·수치·Watch 기본 안내
                ├→ GuidanceProvider → iPhone 안내 문구
질문·음성 텍스트 ─→ QuestionAnsweringProvider → 답변·음성 읽기
```

## 2. LLM 연결 순서

1. 모델 담당자에게 런타임, 모델 파일, 최소 기기·OS, 메모리·저장 공간 요구량, 입력·출력 예시를 받습니다.
2. iPhone에서 실행하는 어댑터를 만들고 아래 프로토콜을 구현합니다. 학습 코드나 Python 서버를 그대로 Xcode에 넣는 방식은 아닙니다.
3. `HikeModel`의 두 기본 구현체를 어댑터로 교체합니다. 질문만 먼저 연결해도 됩니다.
4. 모델 로드 실패·취소·시간 초과 시 동작을 확인하고 비행기 모드에서도 시험합니다.

현재 제공되는 Swift 계약:

```swift
public protocol QuestionAnsweringProvider: Sendable {
    func answer(_ context: QuestionContext) async throws -> GuidanceReply
}
public protocol GuidanceProvider: Sendable {
    func explain(_ context: GuidanceContext) async throws -> GuidanceReply
}
```

`QuestionContext`에는 질문, 선택 구간명, 경로 판정, 마지막 센서 샘플, 최신 심박수, 걸음 수, 현재 시각, 원본 구간 기준 정보가 들어갑니다.
`GuidanceContext`에는 선택 구간명, 경로 판정, 센서 샘플, 언어가 들어갑니다.
두 출력은 `GuidanceReply(text: ...)`입니다. 실제 필드는 `Sources/HikingCore/QuestionAnswering.swift`, `GuidanceProvider.swift`를 기준으로 합니다.

교체할 코드의 모양은 다음과 같습니다. `Your...Adapter`는 담당자가 새로 구현할 클래스/actor 이름이며 현재 존재하지 않습니다.

```swift
// iOS/HikeModel.swift — 모델 로딩/초기화 방식에 맞춰 주입
var questionProvider: any QuestionAnsweringProvider = YourQuestionAdapter()
var guidanceProvider: any GuidanceProvider = YourGuidanceAdapter()
```

권장 구현은 별도 actor/추론 큐에서 모델 하나를 공유하는 방식입니다. 초기화와 추론으로 MainActor를 막지 않습니다.
안내·질문·음성 읽기가 동시에 요청될 때 메모리 사용과 추론 순서를 관리해야 합니다.

- 질문 최대 500자, 질문 답변 최대 1,500자, 자동 안내 최대 300자입니다.
- 자동 안내는 상태 변경 또는 마지막 호출 이후 60초 경과 시 요청합니다. GPS마다 추론하지 않습니다.
- 자동 안내는 기본 문구를 먼저 보여주며 실패하면 유지합니다. 질문 실패는 오류 안내를 표시합니다.
- 시간 제한과 추론 취소, 모델 자원 정리는 어댑터가 구현해야 합니다. 앱에 강제 추론 중단 기능은 없습니다.
- 음성 인식 결과는 같은 질문 인터페이스로 전달됩니다. 음성용 LLM을 별도로 연결할 필요는 없습니다.
- 현재 대화 이력은 모델 입력에 포함되지 않습니다. 문맥 대화가 필요하면 계약을 확장합니다.
- Watch는 모델을 실행하지 않고 기본 경로 안내를 받습니다. 생성 답변까지 전달하려면 `WatchBridge` 계약을 확장합니다.

서버 LLM을 선택한다면 별도 API·인증·통신 오류 처리를 구현해야 합니다. 현재 백엔드에는 LLM API가 없습니다.
서버가 끊겨도 위치·지도 경로·기본 안내를 계속 사용할 수 있도록 유지하고, 외부 서비스의 비밀 키는 앱에 넣지 않습니다.
온디바이스 사용 시에는 산에 가기 전에 모델 파일과 필요한 자료를 설치·검증해야 합니다.

## 3. 등산 경로 모델은 결과 종류부터 정하기

경로 모델에는 아직 교체 가능한 전용 Provider가 없습니다. 아래 중 무엇을 반환할지 먼저 합의하고 앱 연결부를 추가해야 합니다.

### A. 코스 추천·경로 탐색

입력은 출발·목표 지점, 선택한 산의 등산로 그래프, 방향·통행 제한 등입니다.
출력은 순서가 있는 구간 ID와 방향, 경로 좌표, 출처·데이터 버전으로 합의합니다.

연결 순서:

1. 원본 선·지점 데이터에서 실제 연결 관계를 검증해 그래프를 만듭니다. 단순히 가까운 좌표라는 이유로 이어 붙이지 않습니다.
2. 모델/탐색 결과의 모든 구간이 실제 데이터에 존재하고 연속되는지 앱에서 검증합니다.
3. 검증된 좌표를 `Trail(id:name:source:verifiedAt:points:)`로 변환하고 `validate()`를 호출합니다.
4. 안내 시작 전 지도에 후보 경로를 보여주고 사용자가 선택하면 저장소·코스 선택 흐름에 연결합니다.
5. 안내 시작 시 기존 `NavigationEngine`의 진행 상태를 초기화합니다. 안내 중 임의 교체는 별도 재탐색 흐름으로 구현합니다.

`Trail.validate()`는 좌표·점 수 등을 확인하지만 실제 등산로 연결성과 통행 가능성까지 확인하지는 않습니다.
현재 `chooseSegment`는 단일 연속 구간용이므로 여러 구간 결과를 그대로 넘길 수 없습니다.
새 경로 ID는 현재 산/원본 구간 판별 방식과도 연결해야 합니다. 현재 `selectedMountain`은 원본 구간 ID 기준으로 찾습니다.

### B. 개인 페이스·잔여 시간 예측

별도 `PacePredictionProvider` 같은 계약을 새로 정의합니다. 다음은 제안이며 아직 코드에 없는 필드입니다.

| 입력 제안 | 출력 제안 |
| --- | --- |
| 선택 경로, 현재 진행 위치, 남은 거리, 최근 이동 이력 | 예상 남은 초, 예측 범위, 산출 시각, 사용한 경로 ID·모델 버전 |
| 유효한 고도/경사, 선택적 심박수·개인 페이스 | 입력 부족이면 예측 없음 |

`HikeModel`에서 호출 주기를 제한하고, 코스 변경이나 오래된 GPS로 계산한 결과는 버립니다.
화면에는 ‘개인 예상’으로 표시하고 원본의 공식 상행·하행 기준 시간과 구분합니다.
현재 `NavigationState`와 Watch 전송 형식에는 예상시간 필드가 없으므로 둘 다 확장해야 합니다.

### C. 위치 매칭·이탈 판정 모델

현재는 `NavigationEngine`이 직접 처리합니다. 교체하려면 상태를 유지하는 인터페이스와 초기화/업데이트 계약을 먼저 만듭니다.
`HikeModel.receive`의 GPS 업데이트와 5초 watchdog 양쪽을 함께 연결하고, 위치가 오래됐거나 부정확하면 `uncertain`을 유지합니다.
모델 실패 시 기존 엔진으로 돌아갈 정책과 전환 시 진행 상태를 복구할 방법도 필요합니다.

LLM 문장 생성 결과로 경로 좌표·거리·이탈 판정을 덮어쓰지 않습니다. 계산 결과를 LLM에 전달해 설명하도록 합니다.

## 4. 데이터에서 주의할 점

- 간월산·신불산 자료는 2016년 기준입니다. 현재 통행 가능 여부를 보증하지 않습니다.
- GPX 고도는 모두 0이며 GIS 선은 XY 좌표입니다. 경사 모델에는 검증된 DEM/고도 자료가 추가로 필요합니다.
- 현재 고도 표시는 iPhone GPS 측정치이고 기압 상대고도와 별개입니다.
- `sourceGroup`의 거리·상행·하행 시간은 원본 객체 전체 기준입니다. 분리된 일부 선이나 현재 위치부터의 예상시간이 아닙니다.
- 역방향 선택만으로 원본 상행·하행 시간을 바꾸지 않습니다. 원본 방향과의 대응을 검증해야 합니다.
- 최신 심박수가 없으면 nil입니다. Watch가 없는 경우에도 모델이 동작해야 합니다.
- 경로 JSON과 배경 지도 타일은 별개입니다. 간월산·신불산 DEM 지형도는 기본 포함되며, 다른 지역 지도는 별도로 준비해야 합니다. 배경 DEM은 경로의 고도 필드나 모델 입력으로 자동 전달되지 않습니다.

## 5. 담당자에게 받을 산출물과 확인 순서

받을 것: 모델 파일/버전/사용 조건, iOS 런타임·의존성, 실제 입출력 샘플, 지원 기기, 최대 지연·메모리, 실패·입력 누락 처리.

확인할 것:

1. 실제 iPhone에서 모델 로드, 비행기 모드 질문/안내, 재실행.
2. GPS 부정확·오래된 위치·Watch 없음·심박수 중단·빈 질문·오류/시간 초과.
3. 경로 변경 후 이전 답변/예측이 잘못 적용되지 않는지, 서로 떨어진 선을 연결하지 않는지.
4. 긴 산행에서 발열·배터리·메모리와 백그라운드 복귀.
5. 기존 Swift 테스트와 iPhone·Watch 빌드, 실기기 센서 확인.

`native/`가 원본 소스입니다. 현재 직접 만든 Xcode 프로젝트는 `Documents/OfflineHiking`에 파일 사본을 사용하므로 수정한 iOS/Shared/Watch 파일도 해당 프로젝트에 반영해야 합니다.
새 Swift 파일은 올바른 타깃에 추가하고, iPhone 전용 추론 런타임을 Watch 타깃에 넣지 않습니다.
