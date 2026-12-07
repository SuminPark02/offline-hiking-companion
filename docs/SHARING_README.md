# Offline Hiking Companion — 처음 실행하는 분께

> 현재 연결 업데이트: 간월 번들의 원본 SQLite 데이터와 상태·행동·참고 절차 RAG를 네이티브 앱으로 연결했습니다. [현재 동작·검증 범위](docs/GANWOL_RAG_INTEGRATION.md)를 확인하세요. 아래의 “미연결” 설명은 이전 버전 기록입니다.

iPhone과 Apple Watch에서 사용하는 오프라인 등산 도우미입니다. 이 공유본에는 **iPhone 앱, Apple Watch 앱, 두 기기의 통신 코드, LLM 모델과 실행 라이브러리**가 함께 들어 있습니다.

LLM은 iPhone에서 실행합니다. Watch는 센서 정보와 질문을 iPhone으로 전달합니다. 모델 API 키나 별도 모델 다운로드 없이 시작할 수 있습니다.

## 1. 준비물

- Xcode가 설치된 Mac. 아래 기본 프로젝트는 iOS 17 이상·watchOS 10 이상을 대상으로 합니다. 사용할 기기 OS를 지원하는 Xcode와 iOS/watchOS 플랫폼을 준비하세요.
- iPhone, 그리고 워치 기능을 확인하려면 해당 iPhone에 페어링된 Apple Watch.
- Xcode에 로그인할 본인의 Apple 계정. 실기기 설치에는 본인 개발 Team으로 서명해야 합니다.
- 압축을 푼 폴더와 빌드를 보관할 여유 공간. 모델 파일 하나가 약 986MB이며 빌드 중에는 추가 공간이 필요합니다.

시뮬레이터에서도 UI를 살펴볼 수 있지만 실제 GPS·걸음 수·Watch 심박수·iPhone 발열 측정은 실기기에서 확인하세요.

## 2. Xcode에서 열기

1. ZIP을 완전히 압축 해제합니다.
2. `native/OfflineHiking.xcodeproj`를 더블 클릭합니다. **공유본에는 프로젝트가 이미 생성되어 있으므로 XcodeGen 설치나 수동 프로젝트 생성이 필요 없습니다.**
3. Xcode의 패키지 처리가 끝날 때까지 기다립니다. `HikingCore`는 같은 `native` 폴더의 로컬 Swift 패키지입니다.
4. 왼쪽 프로젝트 목록의 파란 `OfflineHiking` 아이콘을 선택합니다.

`native` 폴더 전체를 함께 유지하세요. `.xcodeproj` 파일만 다른 곳으로 옮기면 로컬 패키지·모델·라이브러리 연결이 끊깁니다. 기존 문서에 적힌 `/Users/sumin/...` 경로 대신 **본인이 압축 해제한 폴더**를 사용하세요.

## 3. iPhone과 Watch 서명 설정

프로젝트 화면의 TARGETS에서 각 타깃을 선택하고 `Signing & Capabilities`를 엽니다.

1. `OfflineHiking`과 `HikingWatch` 모두 `Automatically manage signing`을 켜고 같은 본인 Team을 선택합니다. 계정이 없다면 Xcode Settings → Accounts에서 추가합니다.
2. 등록 가능한 고유 Bundle Identifier로 바꿉니다. 아래 값은 예시이므로 본인 이름 등으로 바꾸세요.

| 설정 위치 | 예시 값 |
| --- | --- |
| OfflineHiking → Bundle Identifier | `com.yourname.OfflineHiking` |
| HikingWatch → Bundle Identifier | `com.yourname.OfflineHiking.watchkitapp` |
| `native/Watch/Info.plist` → `WKCompanionAppBundleIdentifier` | `com.yourname.OfflineHiking` |

세 번째 값은 iPhone의 Bundle Identifier와 정확하게 같아야 합니다. 기본값은 `com.example.OfflineHiking`입니다.

서명 오류가 나면 두 타깃의 Team·Bundle ID와 오류에 표시된 capability의 프로비저닝 지원 여부를 확인하세요. Team별 서명 조건은 Xcode의 오류 안내를 기준으로 처리합니다.

## 4. iPhone에 설치

1. iPhone을 Mac에 연결하고 잠금을 해제한 뒤 컴퓨터를 신뢰합니다. 기기에서 개발자 모드를 요구하면 안내에 따라 켭니다.
2. Xcode 상단 스킴은 **OfflineHiking**, 실행 대상은 본인의 **iPhone**을 선택합니다.
3. ▶ 또는 `⌘R`로 빌드·설치합니다. 첫 빌드는 모델 복사 때문에 시간이 걸릴 수 있습니다.
4. 위치·동작 및 피트니스 권한을 허용합니다. 음성 질문을 사용할 때는 마이크·음성 인식 권한도 허용합니다.
5. 앱의 **지도**에서 간월산/신불산을 고르고, **코스 선택 → 이 코스로 안내받기**로 시작합니다.

현재 GPS 위치가 내장 지도 범위 밖이면 위치가 지도 밖에 보일 수 있습니다. 센서 값이 없으면 권한과 GPS 수신 상태를 확인하세요. 서버나 GPX 파일 없이도 기본 내장 경로와 지도를 사용할 수 있습니다.

## 5. Apple Watch에 설치하고 연결 확인

1. 위 순서대로 페어링된 iPhone에 앱을 먼저 설치합니다. 기본 프로젝트는 iPhone 앱에 Watch 앱을 포함하는 구성입니다.
2. iPhone의 **Watch 앱 → 나의 시계 → 사용 가능한 앱**에서 앱이 나타나면 설치합니다.
3. 직접 실행하려면 Xcode 스킴을 **HikingWatch**로 바꾸고, 실행 대상에서 페어링된 Apple Watch를 선택해 `⌘R`을 누릅니다.
4. Watch에서 요청하는 건강/심박수·위치·마이크 권한을 필요한 기능에 맞게 허용합니다.
5. 두 기기에서 앱을 열고 연결을 확인합니다. Watch의 질문은 iPhone에서 처리하므로 iPhone과 통신할 수 있어야 합니다. 심박수는 Watch 운동 세션과 권한 상태에 따라 전달됩니다.

Watch가 실행 대상에 없으면 iPhone과의 페어링, 기기 연결 및 Xcode의 Devices and Simulators 화면을 확인하세요. **Watch에 LLM 모델을 따로 넣지 않습니다.**

Series 3 등 watchOS 8 기기는 기본 프로젝트의 대상이 아닙니다. `native/project-series3.yml`과 `native/WATCH_COMPATIBILITY.md`에 별도 구성과 기존 검증 범위가 있습니다. 이 ZIP의 기본 프로젝트로 구형 워치 설치가 검증된 것은 아닙니다.

## 6. LLM 동작 확인

1. iPhone 앱 설정 → **컴패니언 → 간월산 v7 · Qwen 1.5B 기기 내 응답**을 켭니다.
2. 질문창에서 “지금 고도와 남은 거리를 알려줘”처럼 질문합니다. 센서나 경로 값이 없는 경우에는 해당 값이 없다고 안내할 수 있습니다.
3. 첫 질문 때 모델을 메모리에 올립니다. 성공한 질문 답변에는 **간월산 v7 · Qwen 1.5B · 기기 내 응답**이 표시됩니다.
4. 실패하거나 수치 검증을 통과하지 못하면 규칙 기반 응답으로 돌아갑니다. 모델 사용 여부는 답변의 출처 표시로 확인하세요.

포함 모델은 **학습된 간월산 v7 · Qwen2.5-1.5B Q4_K_M GGUF**, 런타임은 **llama.cpp b11785**입니다. v7 epoch 1 선정 LoRA가 병합된 모델입니다. [현재 연결 범위와 미연결 기능](docs/TRAINED_MODEL.md)을 확인하세요. 상태 이력·의료 처치·전체 RAG 이식은 아직 완료되지 않았습니다. 모델·지도 파일은 ZIP에 포함되어 있고 모델 호출은 네트워크를 사용하지 않습니다. 온라인 Apple 지도와 선택적 개발 서버는 별도 기능입니다.

## 7. Latency·메모리·발열 측정

1. 앱 설치 후 Xcode의 ■ 정지 버튼을 누르고 iPhone 홈 화면에서 앱을 직접 엽니다.
2. 진행 중인 안내와 질문을 종료합니다.
3. 설정 → **iPhone 성능 비교 → 비교 실행·결과 저장**을 누릅니다.
4. 앱을 화면에 유지한 채 완료될 때까지 기다립니다. 규칙 응답 1회, 모델 미로드 요청 1회, 모델 재사용 요청 3회를 비교합니다. 이 측정은 모델 설정이 꺼져 있어도 Qwen을 실행합니다.
5. **최근 결과 공유·파일에 저장**에서 JSON을 내보냅니다.

결과에는 모델 로딩·입력 처리·생성·전체 호출 시간, 생성 토큰 수/속도, A/B 계약 검증 여부, 앱 메모리, OS 발열 상태, 배터리·충전·밝기·저전력 모드가 기록됩니다. 발열은 `nominal / fair / serious / critical` 등 **OS 상태이며 섭씨 온도가 아닙니다.** 호출 시간에는 음성 인식과 화면 표시 등이 포함되지 않습니다.

조건을 비교하려면 같은 질문과 밝기를 사용하고 충전 여부·저전력 모드도 맞추세요. 짧은 비교는 장시간 산행 중 발열이나 배터리 소모를 검증하지 않습니다.

**이전 미학습 0.5B 모델**의 iPhone 14 기록에서는 짧은 고정 질문의 첫 요청 약 **1.02초**, 재사용 중앙값 약 **0.82초**, 기록된 발열 상태는 모두 `nominal`이었습니다. 충전 중·저전력 모드 켜짐 조건의 약 3~4초 시험입니다. **현재 학습된 1.5B 모델의 성능이나 본인 기기의 현재 측정값은 아닙니다.** 원본과 조건은 [성능 기록](docs/ON_DEVICE_PROFILE.md), [원본 JSON](docs/data/)에서 확인하세요.

## 8. 자주 막히는 부분

| 증상 | 먼저 확인할 사항 |
| --- | --- |
| Signing/Provisioning 오류 | 두 타깃의 본인 Team과 고유 Bundle ID, Watch companion ID 일치 여부 |
| 로컬 패키지를 찾지 못함 | `native` 전체가 있는지, 프로젝트와 `Package.swift`가 같은 폴더인지 |
| 모델/llama 파일을 찾지 못함 | 아래 GGUF와 `Vendor/llama.xcframework`가 온전히 압축 해제됐는지 |
| Watch 앱 설치/실행 실패 | 페어링, watchOS 대상 버전, 두 타깃 서명 및 companion ID |
| 심박수/고도/걸음 수 없음 | 실기기 권한, GPS 수신, Watch 운동 세션·연결 상태 |
| 성능 비교 버튼 비활성화 | 안내 또는 질문이 진행 중인지 확인하고 종료 |
| 서버 연결 실패 | 기본 기능과 LLM 시험에는 서버가 필요 없음. 서버를 쓸 때만 [설치 상세](native/SETUP.md)의 서버 항목 확인 |

`Clean Build Folder`를 시도하기 전에 누락 파일·서명 오류 메시지를 먼저 확인하세요. 새 앱 프로젝트를 다시 만들거나 Swift 소스를 타깃에 중복 추가할 필요는 없습니다.

## 9. 폴더와 추가 문서

| 경로 | 내용 |
| --- | --- |
| `native/OfflineHiking.xcodeproj` | 바로 여는 Xcode 프로젝트: OfflineHiking + HikingWatch 타깃 |
| `native/iOS/` / `native/Watch/` | iPhone / Apple Watch 앱 소스 |
| `native/Shared/WatchBridge.swift` | iPhone–Watch 통신 |
| `native/Sources/HikingCore/` | 경로·상태·응답 검증·내장 등산로 |
| `native/Sources/HikingLLM/` | 기기 내 LLM 실행 코드와 계측 |
| `native/Sources/HikingLLM/Models/` | GGUF 모델과 라이선스 |
| `native/Vendor/llama.xcframework` | 포함된 Apple 플랫폼용 LLM 런타임 |
| `native/Sources/HikingOfflineMaps/` / `HikingWatchMaps/` | iPhone / Watch 오프라인 지도 |
| `docs/` | 성능 원본, 모델 연결·배포·구현 상태 문서 |
| `backend/` / `tools/` | 선택적 개발 서버 / 데이터·런타임 준비 도구 |
| `dist/` | 별도의 브라우저 UI 데모. 네이티브 앱 실행에는 사용하지 않음 |

- [Qwen 실행·교체 안내](docs/QWEN_SETUP.md)
- [모델 담당자 통합 안내](native/MODEL_INTEGRATION_README.md)
- [구현 상태와 미검증 항목](docs/STATUS.md)
- [배포 안내](docs/DISTRIBUTION.md)
- [라이선스](docs/licenses/)

내장 등산로는 2016년 자료이며 현장 검증 전입니다. 실제 센서·음성·산행 환경의 동작은 기기에서 확인해야 합니다.

이 공유본은 iPhone·Watch Release 통합 빌드(서명 없음)와 Swift 자동 테스트를 통과한 소스 배포본입니다. 수신자의 Team으로 서명한 실기기 설치와 장시간 발열 시험은 수신 환경에서 진행하세요.
