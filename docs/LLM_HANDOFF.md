# 모델 담당자 연결 계약

> 현재 연결 업데이트: 간월 번들의 원본 SQLite 데이터와 상태·행동·참고 절차 RAG를 네이티브 앱으로 연결했습니다. [현재 동작·검증 범위](GANWOL_RAG_INTEGRATION.md)를 확인하세요. 아래의 “미연결” 설명은 이전 버전 기록입니다.

현재 공식 Qwen 0.5B와 llama.cpp의 기기 내 연결을 추가했습니다. [현재 실행·교체 방법](QWEN_SETUP.md)을 먼저 확인하세요. 파인튜닝은 모델 담당자가 진행합니다. 아래는 기존 Provider 계약이며 기본 규칙 모드도 유지합니다.
iPhone 앱의 HikingCore 모듈은 아래 Swift 프로토콜을 제공합니다.

```swift
public protocol GuidanceProvider: Sendable {
    func explain(_ context: GuidanceContext) async throws -> GuidanceReply
}
```

구현체를 `HikeModel.guidanceProvider`에 주입하면 됩니다. 현재 기본은 QwenCompanionProvider이며 설정에서 끄면 RuleGuidanceProvider로 돌아갑니다.
Watch에서는 모델을 실행하지 않습니다. 서버에도 임의의 모델 프록시나 외부 LLM 호출을 추가하지 않았습니다.

## 입력

```json
{
  "schemaVersion": 1,
  "locale": "ko-KR",
  "trailName": "간월산",
  "navigation": {
    "status": "onRoute",
    "message": "저장한 경로를 따라 이동하세요.",
    "remainingMeters": 1250,
    "distanceFromTrail": 8,
    "progress": 0.4
  },
  "sensor": {
    "timestamp": 1780000000,
    "coordinate": {"latitude": 35.55, "longitude": 129.0, "elevation": 800},
    "horizontalAccuracy": 8,
    "heartRate": 125,
    "heartRateTimestamp": 1780000000,
    "steps": 2100,
    "relativeAltitude": 150
  }
}
```

위 수치는 계약 설명용이며 간월산 실측이 아닙니다. 시간은 Unix 초, 좌표 WGS84 위경도,
거리·고도 m, 심박수 bpm. optional 값은 없을 수 있습니다. GPS 고도와 시작 대비 기압 상대 고도는 다릅니다.
status: idle / recording / uncertain / onRoute / offRoute / arrived.
센서가 없는 값을 0으로 대체하지 마세요. 앱이 30초 이상 지난 심박수는 입력에서 제외합니다.

## 출력

```json
{"text":"저장한 경로를 따라 이동하세요. 도착 지점까지 약 1.3km 남았습니다."}
```

한국어 한두 문장, 최대 300자. 경로 엔진의 좌표·거리·판정을 변경할 수 없습니다.
분기 방향, 쉼터, 우회로는 검증 데이터가 제공되기 전까지 생성하지 않습니다.
심박수 하나로 위험·탈진·질환을 판정하지 않습니다.

## 호출과 실패

- 상태 변경 또는 마지막 호출 후 120초 경과 시 호출합니다. GPS 샘플마다 추론하지 않습니다.
- 새 상태가 오면 이전 Task를 취소합니다. 구현체는 취소를 확인하고 추론을 중단해야 합니다.
- 앱은 추론 전에 기본 안내를 먼저 표시합니다. 오류/빈 응답/300자 초과 응답은 기본 안내를 유지합니다.
- **추론 타임아웃과 런타임 자원 정리는 구현체 책임**입니다. 예: 3초 내 응답 못 하면 throw. 앱이 실행 중인 네이티브 추론을 강제 종료할 수는 없습니다.
- UI를 막지 않도록 별도 actor/추론 큐에서 처리하고 MainActor에서 장시간 연산하지 않습니다.
- 현재 Watch에는 경로 엔진 기본 안내를 전달합니다. 생성 문구를 Watch에 전파하는 것은 후속 합의 사항입니다.

현지 문서 검색/RAG는 이 버전에 포함하지 않았습니다. 붙일 때는 출처·갱신 시각을 포함한 자료를 별도 입력으로 정의하고 schemaVersion을 함께 갱신하세요.

## 질문·음성 연결

`QuestionAnsweringProvider.answer(_ context: QuestionContext)`를 구현하고 `HikeModel.questionProvider`에 주입합니다.
LocalFactsQAProvider는 수치 확인용 규칙 응답이며 Qwen 실패·수치 검증 실패·설정의 기본 모드에서 사용합니다.
QuestionContext는 질문, 선택 구간명, 경로 판정, GPS 센서 샘플, 최신 심박수, 걸음 수, 원본 구간 기준 정보(sourceGroup)를 제공합니다.
sourceGroup의 distanceMeters/uphillMinutes/downhillMinutes는 **원본 객체 전체 기준**입니다. 선택한 분리 선이나 사용자의 잔여 예상 시간으로 해석하지 마세요.
상행/하행은 원자료 속성이고 GPX 점 순서와의 관계는 검증되지 않았습니다. 역방향 선택만으로 시간을 바꾸지 않습니다.
최대 질문 500자, 답변 1500자. 취소·시간 제한은 어댑터가 준수합니다. 최근 대화는 메모리에만 유지하고 서버로 전송하거나 자동 저장하지 않습니다.
현재 인터페이스에는 대화 이력이 모델 입력으로 전달되지 않습니다. 후속 문맥 대화는 모델 팀과 확장 계약이 필요합니다.
음성은 iOS Speech 온디바이스 인식으로 텍스트화한 뒤 같은 질문 파이프라인을 사용합니다. iPhone 직접 입력은 파일 없이 처리합니다. Watch는 최대 15초 녹음을 페어링된 iPhone에 전달해 인식하고 정상 처리/취소 시 임시 파일을 삭제합니다. 외부 서버로 음성을 보내지 않습니다.
답변 읽기는 AVSpeechSynthesizer로 수행합니다.
