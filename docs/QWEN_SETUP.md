# Qwen 0.5B 상태 기반 응답

> 2026-11-24: 기본 모델을 학습된 간월산 v7 1.5B로 교체했습니다. [현재 연결과 미지원 범위](TRAINED_MODEL.md)가 아래의 과거 0.5B 설명보다 우선합니다.

현재 iPhone 앱은 **Qwen2.5-0.5B-Instruct Q4_0 GGUF + llama.cpp b11785**를 기기 안에서 실행하도록 연결되어 있습니다.
파인튜닝하지 않은 공식 모델이며, 정확도나 산행 안전성 검증을 완료한 모델은 아닙니다.

## 실행

현재 `Documents/OfflineHiking` 프로젝트의 iPhone 타깃에는 `HikingLLM` 라이브러리를 연결했습니다.
Xcode에서 패키지 변경을 다시 불러온 뒤 ⌘R로 설치합니다. 런타임은 `native/Vendor/llama.xcframework`에 포함되어 있어 별도 런타임 다운로드가 필요하지 않습니다.
앱 설정 → 컴패니언 → **Qwen 0.5B 기기 내 응답**이 켜져 있으면 질문·안내에 모델을 사용합니다.
끄면 센서·경로 기반 기본 응답으로 돌아갑니다. 최초 실행 시 모델은 메모리에 올리지 않고 첫 요청 때만 로드합니다.

공식 모델 파일은 `native/Sources/HikingLLM/Models/qwen2.5-0.5b-instruct-q4_0.gguf`에 포함했습니다.
파일 크기 428,730,208바이트(약 429MB)로 앱 설치 용량이 늘어납니다. Watch에는 모델·런타임을 연결하지 않습니다.
모델 호출 자체는 네트워크를 사용하지 않습니다. Watch 질문은 연결된 iPhone으로 전달합니다.

## 상태 → JSON → 모델 → UI

```text
GPS·걸음 수·선택적 Watch 심박수
 → HikeModel + NavigationEngine
 → CompanionState JSON
 → QwenRuntime (직렬 actor, llama.cpp)
 → GuidanceReply → iPhone 안내/대화·워치 질문 답변
```

`CompanionState`의 상황 분류:

| situation | 조건 |
| --- | --- |
| idle | 코스·안내 없음 |
| ready | 코스 선택/위치 수신 준비 |
| navigating | 유효한 GPS로 안내 중 |
| offRoute | 기존 경로 엔진이 지속 이탈을 판정 |
| arrived | 기존 경로 엔진이 도착을 판정 |
| gpsUnavailable | 위치 누락·오래됨·부정확 |
| helpRequested | 사용자가 도움 필요 알림을 선택 |

분류는 재현 가능한 코드 규칙입니다. GPT API를 호출하거나 별도 상태 분류 모델을 실행하지 않습니다.
JSON에는 schemaVersion, situation, timestamp, question, trailName, navigation, 유효한 sensor, heartRate, steps, sourceGroup, alert가 들어갑니다.
없는 값은 생략하며 0으로 만들지 않습니다. 오래되거나 부정확한 GPS의 남은 거리는 모델 입력에서 제외합니다.
원본 구간의 상행·하행 시간은 개인의 남은 시간이 아닙니다. 원본 거리·판정은 LLM이 변경하지 않습니다.

현재 대화는 질문별 최신 상태 한 개를 전달합니다. 이전 대화 이력은 모델에 전달하지 않습니다.
입력은 최대 1,536 토큰 컨텍스트에 맞는지 확인하고 초과하면 기본 응답으로 돌아갑니다. 전체 상태 계약은 유지하고 모델 입력에서는 중복 시각·정확도·좌표를 생략한 `inferenceJSON()`을 사용합니다. 상황·질문·고도·심박수·걸음·남은 거리·원본 기준 정보는 유지합니다.
출력은 질문 최대 96토큰, 자동 안내 최대 64토큰으로 제한합니다. 생성 중 취소·25초 기한을 각 디코드 구간 사이에 확인합니다.
모델 로딩·커널 준비 시간은 이 생성 기한과 별개입니다. 디코드 한 번을 강제로 중단하는 방식은 아닙니다.
모델은 첫 요청 이후 재사용하며 45초 유휴, 백그라운드 전환, 메모리 경고, 설정 끄기 시 진행 중 작업 다음에 해제합니다. 다음 질문에는 다시 로드합니다.

자동 안내는 앱 전경에서 상태가 바뀌거나 120초가 지나 새 GPS가 왔을 때 요청합니다. 백그라운드 GPS마다 모델을 실행하지 않습니다.
기본 경로 문구를 먼저 표시하고 자동 안내 실패 시 유지합니다. 질문 실패 시 기본 규칙 답변과 **모델 응답 실패** 출처를 표시합니다.
성공한 질문 답변에는 **Qwen 0.5B · 기기 내 응답**을 표시합니다. 작은 미학습 모델은 잘못된 문장이나 수치를 생성할 수 있으므로 지도·센서의 계산 결과를 기준으로 확인합니다.

실제 누락 심박수 시험에서 모델이 값을 만들어내는 현상을 확인해 출력 검증을 추가했습니다.
질문 대상 수치가 없거나, 응답에 현재 입력으로 확인되지 않는 숫자가 있거나, 미구현 개인 예상시간을 질문하면 기본 응답으로 바꾸고 **모델 수치 검증** 출처를 표시합니다.
이는 기본적인 숫자 검증이며 모든 표현의 의미·안전성을 보장하지 않습니다. 경로 계산·알림 결정에는 생성 문장을 사용하지 않습니다.

## 알림

LLM 문구와 심박수만으로 긴급 상황을 판정하지 않습니다.
기존 경로 엔진의 지속 이탈 판정과 사용자의 **… → 도움 필요 알림**으로 안전 알림을 발생시킵니다.
전경에서는 경고창·소리·진동, 백그라운드에서는 허용된 로컬 알림을 사용합니다. 안내 시작 때 알림 권한을 요청합니다.
이탈은 같은 에피소드에서 반복하지 않고 재알림 간격을 최소 90초로 제한합니다.
워치에서는 전달받은 이탈/도움 요청 상태 변경에 햅틱을 재생합니다.
**자동 구조 신고·전화·지인 메시지는 보내지 않습니다.** 알림이 꺼져 있거나 기기가 음소거 상태면 소리가 보장되지 않습니다.

## 학습한 모델로 교체

1. 담당자가 iOS llama.cpp에서 지원하는 **Qwen 계열 Instruct GGUF**를 제공합니다. 모델명·학습 버전·해시·라이선스와 예시 입출력을 함께 받습니다.
2. 번들 모델 파일을 같은 이름으로 교체하고 빌드하거나, 다운로드/설치가 검증된 로컬 파일 URL을 `QwenCompanionProvider(modelURL: ...)`에 전달합니다.
3. 현재 ChatML 프롬프트는 Qwen2.5 Instruct 기준입니다. 다른 모델/채팅 템플릿은 `QwenRuntime`의 프롬프트도 함께 변경합니다.
4. JSON 필드를 바꾸면 `CompanionState`와 학습 데이터의 schemaVersion을 함께 관리합니다.
5. 실제 iPhone에서 비행기 모드·위치 누락·Watch 없음·모델 실패·발열·메모리를 확인합니다.

PyTorch 체크포인트나 LoRA 파일을 이 GGUF 대신 그대로 넣으면 동작하지 않습니다. 병합·변환·양자화는 모델 담당자가 진행합니다.
개인 페이스/경로 탐색 모델은 [모델 통합 README](../native/MODEL_INTEGRATION_README.md)의 별도 계약을 사용합니다.

## 검증과 출처

macOS 로컬 실제 추론 확인: 테스트 고도 812m/남은 거리 1250m JSON을 넣어 한국어로 해당 값이 나오는 것을 확인했습니다.
이는 iPhone 속도나 실제 산행 데이터 검증 결과가 아닙니다. iPhone·Watch 통합 빌드와 상태/알림 포함 Swift 자동 테스트도 별도로 확인합니다.

```sh
xcrun swift run --package-path native QwenSmoke '지금 고도와 남은 거리를 알려줘'
xcrun swift run --package-path native QwenSmoke --missing '내 심박수 알려줘'
```

화면 추가 없이 규칙 응답과 LLM 첫 요청·재사용 속도를 비교할 수 있습니다. 실제 Mac 결과와 해석은 [온디바이스 현황](ON_DEVICE_PROFILE.md#실제-비교-mac에서-실행한-결과)을 확인하세요. iPhone 실측값은 아닙니다.

```sh
swift run -c release --package-path native QwenSmoke --benchmark '지금 고도와 남은 거리를 알려줘' > /tmp/hiking-benchmark.json
```

- [공식 Qwen GGUF](https://huggingface.co/Qwen/Qwen2.5-0.5B-Instruct-GGUF), Apache 2.0. 모델 SHA-256: `7671c0c304e6ce5a7fc577bcb12aba01e2c155cc2efd29b2213c95b18edaf6ed`.
- [llama.cpp b11785](https://github.com/ggml-org/llama.cpp/releases/tag/b11785), MIT. 공식 실기기/Mac 바이너리에 같은 버전 소스로 빌드한 iOS Simulator arm64/x86_64를 추가했습니다. 원본 ZIP·소스 해시는 `native/Vendor/runtime-provenance.json`에 보관합니다.
- 배포 라이선스 사본: [Qwen](licenses/Qwen-Apache-2.0.txt), [llama.cpp](licenses/llama-cpp-MIT.txt).

소스 ZIP에도 모델을 포함하므로 이전보다 약 400MB 커집니다.

## iPhone 시뮬레이터 라이브러리 오류

공식 b11785 XCFramework에는 iOS 실기기·macOS만 포함되어 있어 시뮬레이터 빌드에서 ‘no library for this platform’ 오류가 발생했습니다.
현재는 같은 버전의 공식 `build-xcframework.sh ios-sim`으로 누락된 시뮬레이터 라이브러리를 만들고, 세 플랫폼을 묶은 로컬 Vendor 프레임워크를 사용합니다.
플랫폼 설정을 속이거나 모델을 비활성화하는 방식이 아닙니다. 실제 iPhone 설치에는 iOS 실기기 파일만 포함됩니다.
Xcode 프로젝트를 다시 열어 패키지 변경을 반영하고 `OfflineHiking > iPhone 18 Pro`로 실행합니다.
개발자가 런타임을 다시 만들 때만 Xcode·CMake·인터넷이 필요하며 `tools/prepare_llama_apple.py`를 사용합니다. 일반 앱 빌드는 이미 포함된 Vendor 파일을 사용합니다.
