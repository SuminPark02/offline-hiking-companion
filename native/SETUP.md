# Xcode에 넣는 순서

이 폴더에는 실제 iPhone / Apple Watch 앱 소스가 있습니다. 기존 `dist/` 웹 데모와 독립적입니다.
iPhone 최소 iOS 17, 최신 워치 프로젝트 최소 watchOS 10입니다. Series 3용 watchOS 8 프로젝트도 별도로 준비했습니다. 설치 도구 제약과 검증 범위는 [워치 호환 안내](WATCH_COMPATIBILITY.md)를 확인하세요.

## 지금 열려 있는 프로젝트에서 실행

`/Users/sumin/Documents/OfflineHiking/OfflineHiking.xcodeproj`에 UI와 센서·간월산 데이터 수정을 반영했습니다.
Xcode가 파일 변경을 다시 불러올지 물으면 디스크의 변경을 사용하세요.

1. 실행 대상으로 본인 iPhone 선택 → ⌘R.
2. 위치는 ‘앱을 사용하는 동안 허용’, 동작 및 피트니스도 허용.
3. GPX/Watch/서버 없이 내 위치·폰 고도·오늘 걸음 수 확인. 질문창에서 텍스트·마이크로 질문 가능.
4. 지도 위 **지도** → 간월산/신불산 선택. **코스 선택** → 산·구간·방향 선택 → 안내 시작.
5. 코스 선택 후 **이 코스로 안내받기** → 남은 거리·이탈 안내와 센서 표시.
6. **안내 종료** 후 기록 저장은 선택. 저장하지 않고 닫아도 됩니다.
7. 지도 드래그 시 따라가기 해제. 오른쪽 내 위치 버튼으로 다시 따라가기.
8. 다른 산의 예정 경로가 필요하면 GPX 가져오기 사용.

앱에는 2016년 기준 간월산(원본 4개·연속 선 20개·지점 21개), 신불산(원본 124개·연속 선 126개·지점 188개)이 포함되어 있습니다.
거리·난이도·상행/하행 기준 시간을 원본 구간 단위로 보존합니다. 분리 선에 같은 시간을 복제하거나 개인 ETA로 사용하지 않습니다.
끊어진 선은 잇지 않았으며 선택 구간이 전체 정상 왕복 코스라는 의미는 아닙니다.
참고 이미지의 Trail overview 헤더·픽셀 캐릭터·TRAIL BUDDY 대화 카드를 SwiftUI/MapKit으로 구현했습니다.
고도는 iPhone GPS, 걸음 수는 iPhone Core Motion입니다. Watch 최신 심박수는 걸음 수와 별도의 카드로 추가됩니다.
앱 실행 직후 오늘 걸음 수, 안내 시작 후에는 해당 안내 시간 동안의 걸음 수를 표시합니다.
간월산·신불산 오프라인 지형도가 기본 포함됩니다. 설정에서 온라인 Apple 지도로 바꿀 수 있습니다. 경로 데이터와 배경 지도는 별개입니다.
기존 Signing Team·Bundle Identifier는 유지했습니다. iPhone 최소 iOS 17, 기존 Info.plist와 nonisolated 격리 설정을 사용합니다.

## 실행과 센서 표시

첫 화면을 막지 않도록 두 산 데이터는 화면 표시 후 별도 작업에서 읽습니다. 산행 기록 개수는 설정 화면에서 좌표 배열 없이 메타데이터만 읽어 확인합니다.
iPhone 지도 PNG는 요청된 타일만 읽습니다. Watch는 HikingWatchMaps의 약 0.5MB 지형도 한 장을 사용합니다.
Xcode의 Running 상태에서 오래 걸리면 ■ 정지 후 iPhone 홈 화면에서 앱을 직접 열어 디버거 연결 시간을 제외하고 확인하세요. 실제 시작 시간은 기기에서 측정 전입니다.

안내 시작 시 직전의 유효한 GPS로 남은 거리를 바로 계산합니다. 과거 위치를 산행 기록에 추가하지는 않습니다.
새 안내의 걸음 수는 권한이 이미 허용돼 있으면 0부터 시작하고, 실제 Core Motion 데이터로 갱신합니다.
고도는 수평 GPS 정확도와 별개로 유효한 수직 고도·오차를 표시합니다. 유효하지 않거나 오래된 측정값을 숫자로 대체하지 않습니다.
숫자가 없으면 각 항목 아래의 동작 권한·GPS 고도 수신 대기·GPS 정확도 상태를 확인하세요. 설정에서 위치의 정확한 위치와 동작 및 피트니스를 허용한 뒤 야외에서 확인합니다.

## 1. Xcode 프로젝트 만들기 — 수동 방법 권장

1. Xcode에서 iOS → App 생성. 이름 `OfflineHiking`, SwiftUI, Swift, 저장소 없음 선택.
2. 생성된 App 파일과 ContentView를 제거하고 `native/iOS/*.swift`를 iPhone 타깃에 추가.
3. `native/Shared/WatchBridge.swift`도 iPhone 타깃에 추가.
4. File → Add Package Dependencies → Add Local에서 **이 `native` 폴더**를 선택. `HikingCore`, **HikingOfflineMaps**, **HikingLLM** 라이브러리를 iPhone 타깃에 연결. Sources 폴더를 iPhone 타깃에 중복 추가하지 않음. Watch에는 HikingCore와 HikingWatchMaps를 연결하고 HikingOfflineMaps·HikingLLM은 추가하지 않음.
5. iPhone 타깃 Build Settings에서 **Swift Language Version = Swift 5**, **Default Actor Isolation = nonisolated**로 설정. 새 Xcode의 기본 MainActor 격리를 그대로 쓰지 않음. 자동 Info.plist 생성은 끄고 `native/iOS/Info.plist`를 사용. Build Phases → Copy Bundle Resources에는 Info.plist를 넣지 않음.
6. File → New → Target → watchOS → Watch App for Existing iOS App 추가. 최신 Xcode의 단일 타깃 watchOS 앱 사용.
7. Watch 타깃의 생성된 App/ContentView를 제거. `native/Watch/*.swift`와 **Shared/WatchBridge.swift**를 Watch 타깃에 추가. iOS 폴더는 추가하지 않음. **HikingCore와 HikingWatchMaps를 Watch 타깃에도 연결**해야 합니다.
8. Watch의 Info.plist는 `native/Watch/Info.plist`, Code Signing Entitlements는 `native/Watch/Watch.entitlements`로 지정. Watch도 Swift 5 / Default Actor Isolation nonisolated로 설정.
9. 두 타깃의 Signing Team 지정. 기본 번들 ID를 바꾸면 Watch Info.plist의 `WKCompanionAppBundleIdentifier`를 실제 iPhone 번들 ID와 일치시킴. Watch 번들 ID는 iPhone ID 뒤에 `.watchkitapp`을 붙임.
10. iPhone 타깃 Signing & Capabilities → Background Modes → Location updates. Watch 타깃 → HealthKit 및 Background Modes → Workout processing 확인.
11. iPhone과 페어링된 Watch 실기기에 각각 설치. 각 타깃에 `@main` 파일이 하나인지 확인.

지도 SDK, CocoaPods, LLM API 키는 필요하지 않습니다. Qwen 모델·llama.cpp 바이너리는 iPhone 전용 HikingLLM 모듈에 연결됩니다. 런타임은 실기기·Mac·iOS 시뮬레이터를 포함한 `native/Vendor/llama.xcframework`를 사용합니다.

## 2. XcodeGen으로 만들기 — 선택

이미 XcodeGen이 설치되어 있으면:

```sh
cd native
xcodegen generate --spec project.yml
```

생성된 OfflineHiking.xcodeproj를 열고 Signing Team과 Bundle ID를 설정합니다.
이 환경에는 XcodeGen이 없어 생성 과정은 실행하지 않았습니다. XcodeGen/Xcode 버전별 Watch 임베딩 문제가 있으면 위 수동 방법을 사용하세요.

## 3. 서버 실행

프로젝트 루트에서:

```sh
export HIKING_API_TOKEN="$(python3 -c 'import secrets; print(secrets.token_urlsafe(32))')"
python3 backend/server.py --host 0.0.0.0 --port 8787
```

기본 실행은 `127.0.0.1`로 제한됩니다. 실기기 연결 때만 위처럼 LAN에 열고 같은 Wi-Fi를 사용합니다.
토큰은 현재 셸의 HIKING_API_TOKEN 값을 앱의 설정에 입력합니다. 소스/스크린샷에 토큰을 남기지 마세요.
앱 설정 URL은 `http://Mac의사설IP:8787` 또는 `http://Mac이름.local:8787`.
시뮬레이터에서만 `http://localhost:8787`이 Mac을 가리킵니다. 로컬 네트워크 접근 권한을 허용하세요.
개발 HTTP 연결이 ATS에 거부되면 HTTPS 또는 `.local` 호스트를 사용하세요. 전역 ATS 예외는 넣지 않았습니다.

이 서버는 **사용자 1명 / API 토큰 1개**용 개발·파일럿 백엔드입니다. 인터넷 서비스 배포 전에는 HTTPS reverse proxy, 사용자별 인증/소유권, 요청 제한, 백업과 운영 모니터링을 추가해야 합니다. Python http.server를 그대로 공개 배포하지 마세요.

## 4. 간월산 실제 경로 가져오기

사용자가 제공한 간월산 ZIP의 원본 Esri JSON을 WGS84 좌표로 변환해 **앱 패키지 안에 포함했습니다**.
앱의 **간월산 등산로 선택**에서 바로 사용할 수 있으며, 서버·GPX 가져오기는 필요하지 않습니다.
`Sources/HikingCore/Resources/ganwolsan.json`이 실제 번들 데이터입니다.
전체 20개 연속 구간과 21개 지점을 포함하며, 원자료 기준일 **2016-12-31**, 현장 검증 전입니다.
선택한 선의 끝이 정상이나 산행 종료 지점이라는 의미는 아닙니다. 전체 정상 왕복 코스 구성은 별도 검증이 필요합니다.
원본 GPX는 여러 분리 선을 합친 흔적이 있어 그대로 사용하지 않았고, 0으로 채워진 고도는 버렸습니다.

다른 경로를 가져오고 싶으면 아래 GPX 방법을 사용하세요.
사용 권한과 출처가 있는 **연속된 단일 GPX 트랙**을 준비한 뒤 아래 둘 중 하나를 사용합니다.

- iPhone 파일 앱에 GPX를 넣고 앱의 **GPX 파일 가져오기** 선택. 직접 가져온 경로는 현장 검증 전으로 표시.
- 서버에 등록 후 앱 설정에서 목록을 불러와 다운로드:

```sh
python3 tools/import_trail.py /path/to/ganwolsan.gpx --id ganwolsan-v1 --name "간월산" --source "실제 데이터 제공자·출처"
```

`--verified-at YYYY-MM-DD`는 실제 현장 확인을 완료한 경우에만 지정합니다.
여러 trkseg를 직선으로 이어 붙이지 않습니다. 여러 구간 파일은 GIS 도구에서 올바르게 정리한 후 가져오세요.
현재 앱은 GPX의 **순서**를 진행 방향으로 사용합니다. 정상까지 경로와 왕복 경로는 도착 지점이 다릅니다.

## 5. 오프라인 배경 지도

기본 배경은 **앱에 포함된 간월산·신불산 지형도**입니다. 약 7.7MB, 280개 PNG 타일이며, 설치 후 별도 서버나 다운로드 없이 표시됩니다.
실제 Mapzen/USGS 고도 자료의 음영·50m 등고선을 사용합니다. 도로·건물·위성 영상은 포함하지 않습니다.
현재 GPS 위치·정확도 원, 등산로·주요 지점·이동 기록을 지도 위에 겹쳐 표시합니다. 내 위치 버튼으로 GPS를 따라갈 수 있습니다.
내 위치가 저장 범위 밖이면 범위 밖 안내를 표시합니다. 지도 버튼에서 간월산/신불산을 고르면 저장된 산 지형을 볼 수 있습니다.

설정 → 오프라인 배경 지도에서 **간월산·신불산 지형도**를 선택합니다. 신규 설치는 기본 선택되며, 기존에 온라인 지도를 명시적으로 선택했다면 설정이 유지됩니다.
코스 상세 미리보기도 선택한 배경 지도를 사용합니다. 원본 타일 줌은 11..15이며 더 확대하면 저장된 마지막 줌을 확대 표시할 뿐 새 지형 정보가 생기지는 않습니다.
기본 고도 타일은 줌 13 자료를 사용하며 측량용 정밀도를 보장하지 않습니다. GPX의 0 고도를 자동 보정하거나 개인 페이스 모델에 이 자료를 연결하지 않았습니다.
재생성·출처·비행기 모드 확인은 [오프라인 지도 안내](../docs/OFFLINE_MAPS.md)를 참고하세요.

외부 SDK 없이 MapKit과 디스크 전용 MKTileOverlay로 구현했습니다. 온라인 Apple 지도를 선택했을 때의 캐시는 오프라인 사용을 보장하지 않습니다.

추가 지역이나 다른 배경 지도는 오프라인 이용·재배포가 허용된 **불투명 XYZ PNG 타일**을 준비할 수 있습니다.
256 또는 512px, 같은 픽셀 크기, 디렉터리 `z/x/y.png`, zoom 0..18, 패키지당 최대 10,000개 / 500MB.
OSM 기본 tile.openstreetmap.org에서 다운로드하는 기능은 없습니다.

```sh
python3 tools/import_tiles.py /path/to/licensed-xyz-tiles --id ganwolsan-map-v1 --attribution "실제 공급자 및 필수 저작권 표시"
```

앱 설정 → 서버 목록 불러오기 → 지도 받기. SHA-256 검증과 전체 다운로드가 끝난 뒤 활성화됩니다.
패키지 변경 시 새 버전 ID를 사용하세요. 미완료 다운로드는 활성화되지 않으며 실패 후 다시 시도하면 처음부터 다운로드합니다.
다운로드한 지도는 Caches 대신 Application Support에 저장하고 재실행 시 선택을 복원합니다.
누락 타일은 자동 네트워크 요청으로 보충하지 않습니다. 해당 타일이 없는 위치/줌은 비어 있을 수 있습니다.
MapKit의 canReplaceMapContent는 기본 지도 대체 힌트이며 **모든 Apple 네트워크 활동을 차단하는 보장은 아닙니다**.
통신을 실제로 끄고 지도 확대·이동과 재실행을 검증해야 합니다. 타일 공급원의 등고선·지형 표현은 공급 데이터에 달려 있습니다.

## Watch·질문·음성 (추가됨)

실제 Documents 프로젝트에는 **HikingWatch 타깃·스킴**도 추가했습니다. Xcode에 안 보이면 프로젝트를 다시 열어주세요.
워치가 없을 때도 iPhone에서 지도·센서·질문을 사용할 수 있습니다.

- iPhone: 질문 입력 → 보내기. 마이크를 누르면 최초 1회 음성 인식·마이크 권한 요청.
- **대화 숨기기**를 누르면 대화·입력창을 접고, **버디에게 질문**으로 다시 펼칩니다. 접힘 상태와 입력 초안은 유지되며 접을 때 마이크·답변 읽기를 중지합니다. 대화 내용은 앱 메모리에만 있습니다.
- 음성 문장을 확인한 뒤 보내기. 질문창 `…` 메뉴의 **답변 읽기**를 켜거나 답변의 스피커 버튼 사용.
- 한국어 온디바이스 음성 인식이 가능한 기기에서만 마이크를 사용합니다. 클라우드 음성 인식으로 전환하지 않습니다.
- 현재 기본 응답은 Qwen 0.5B 기기 내 추론입니다. 실패·수치 검증 실패·설정 끄기 시 기본 규칙 응답을 사용합니다. [Qwen 연결 안내](../docs/QWEN_SETUP.md).
- Watch: 앱 열기 → 건강 데이터 권한 허용 → **자동 심박수 측정**. 작은 심박수 버튼을 누르면 확대합니다.
- Watch는 전체 화면 오프라인 지형도·경로·GPS를 표시합니다. 크라운/+− 확대, 드래그, 위치 버튼을 지원합니다. 상단 버튼으로 버디와 전환하고 심박수를 누르면 확대합니다. 위치 권한도 허용하세요.
- 측정 종료 시 Watch 운동 세션을 폐기하고 HKWorkout 기록은 자동 저장하지 않습니다. 기기의 일반 건강 샘플 수집까지 중단한다는 의미는 아닙니다.
- iPhone에서는 Watch 앱 설치·페어링을 확인해 심박수 카드를 추가합니다. 30초 넘은 심박수나 측정 종료 이벤트는 최신 값으로 표시하지 않습니다.
- 아이폰 안내 종료와 워치 측정은 별개입니다. Watch가 전경이면 측정을 유지하고 background로 가면 종료합니다.
- 실기기 Watch 심박수·음성 인식·음성 재생은 기기를 가져온 뒤 검증해야 합니다.

모델 담당자 계약은 `../docs/LLM_HANDOFF.md`, 상세 확인 순서는 `../docs/WATCH_QA.md` 참고.

## 6. 실기기 동작 확인

1. 앱을 열면 제목 없이 내 위치·고도·오늘 걸음 수부터 확인. ‘간월산 지도’를 누르면 간월산 제목과 등산로 표시.
2. 간월산 등산로 선택 → 구간·방향 확인 → 이 구간 선택 → **이 코스로 안내받기**.
3. 화면 잠금 후에도 위치 안내가 이어지는지 확인. 위치 권한 거부·GPS 오차·오래된 위치에서는 확정적인 이탈 안내를 하지 않는지 확인.
4. Watch는 별도로 등산 운동을 시작하면 심박수를 수신. 연결이 끊기면 오래된 심박수 대신 걸음 수 표시.
5. **안내 종료 → 저장하지 않고 닫기**: 새 산행 파일이나 동기화 대기 기록이 생기지 않아야 함.
6. 다시 안내 시작·종료 → **기록 저장하기**: 그때만 로컬 기록 생성. 설정에서 원할 때 서버로 동기화.
7. 통신을 끄고 다운로드한 배경 지도·등산로 표시 확인. 배경 지도 없는 경우 OFFLINE으로 표시하지 않음.

안내 중의 위치 이력은 메모리에만 보관합니다. 앱이 종료되면 미저장 안내 세션은 복원되지 않습니다.
이전 버전에서 저장했던 파일은 삭제하지 않으며, 새 안내로 자동 복원하지 않습니다.
Watch는 앱 전경에서 자동 측정하고 background로 가면 종료합니다. 다시 열면 재개하며, 페이지 전환·입력·권한 창의 inactive 상태에서는 유지합니다. 측정을 위한 운동 세션은 종료 시 자동 저장하지 않습니다.

Watch 단독 경로 안내 계산·운동 자동 복구, 분기점 기반 좌우 회전·대체 코스 탐색은 후속 범위입니다.

## 7. 모델 담당자 연결 위치

`Sources/HikingCore/GuidanceProvider.swift`의 GuidanceProvider 구현체를 만든 뒤
`iOS/HikeModel.swift`의 `guidanceProvider`에 주입합니다. 상세 계약은 `../docs/LLM_HANDOFF.md`.
RuleGuidanceProvider는 경로 엔진의 문구를 반환하는 대체 모드입니다. 기본 QwenCompanionProvider는 실제 모델을 호출하며 첫 요청 때만 로드합니다. 모델 약 429MB가 iPhone 앱에 포함됩니다.

## 8. 검증 상태

- Python 백엔드 실제 HTTP 통합 테스트 6개 통과.
- GPX·지도 패키지 가져오기 테스트 3개 통과.
- 경로·두 산 데이터·워치 페이로드·Q&A·오프라인 지도 XCTest 35개 통과. iPhone·Watch Release 서명 없는 빌드 통과 (Xcode 27.1 / SDK 27.1 / 최소 iOS 17).
- 현재 Xcode에서 iPhone·Watch 통합 빌드(서명 없음), 타입 검사와 Swift 테스트를 확인했습니다. **실기기 센서·음성·배터리·오프라인 현장 동작은 검증 전**입니다.
- 현장 사용 검증은 위 실기기 확인 순서에 따라 별도로 진행합니다.

```sh
python3 -m unittest discover -s backend/tests -v
swift test --package-path native
```

## 참고한 공식 문서

- [Core Location](https://developer.apple.com/documentation/corelocation)
- [Core Motion](https://developer.apple.com/documentation/coremotion)
- [HKWorkoutSession](https://developer.apple.com/documentation/healthkit/hkworkoutsession)
- [WatchConnectivity](https://developer.apple.com/documentation/watchconnectivity)
- [MKTileOverlay](https://developer.apple.com/documentation/mapkit/mktileoverlay)
- [OSM 타일 정책](https://operations.osmfoundation.org/policies/tiles/)
