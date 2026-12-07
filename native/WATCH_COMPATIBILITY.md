# Series 3 / 최신 워치 실행

같은 Watch 소스를 두 프로젝트에서 사용합니다. 한쪽에서 코드를 수정하면 두 프로젝트에 모두 반영됩니다.
iPhone은 두 프로젝트 모두 최소 iOS 17입니다.

| 대상 | 프로젝트 | 최소 watchOS | 사용할 Xcode |
|---|---|---|---|
| Series 3 (A1859), watchOS 8.8.1 | `/Users/sumin/Documents/OfflineHiking/OfflineHiking-Series3.xcodeproj` | 8.0 | Xcode 26 계열 |
| 최신 워치 | `/Users/sumin/Documents/OfflineHiking/OfflineHiking.xcodeproj` | 10.0 | 현재 Xcode 27.1 |

## Series 3 설치 준비

1. 기존 Xcode를 유지하고, Apple Developer Downloads에서 macOS 버전에 맞는 Xcode 26 계열을 별도로 설치합니다.
2. Xcode 26에서 `OfflineHiking-Series3.xcodeproj`를 엽니다. 최신 프로젝트나 `native/Package.swift`는 함께 열지 않습니다.
3. 두 앱 타깃의 Signing Team을 확인합니다. 기존 Team과 번들 ID는 유지했습니다.
4. 페어링된 아이폰을 Mac에 USB로 연결하고 잠금을 풀어 컴퓨터를 신뢰합니다.
5. 우선 OfflineHiking 스킴으로 아이폰 앱을 설치합니다. 아이폰의 Watch 앱 → 나의 시계 → 사용 가능한 앱에 나타나면 워치 앱도 설치합니다.
6. Xcode에서 워치가 실행 대상으로 인식되면 HikingWatch 스킴으로 실행합니다.
7. watchOS 8에는 개발자 모드 메뉴가 없으므로 워치에서 해당 메뉴를 찾을 필요가 없습니다.

이 Mac은 macOS 27.0입니다. Apple 공식 표에서 Xcode 26 계열의 지원 호스트는 macOS 26.x까지이므로, 이 Mac에서 Xcode 26 실행 가능 여부도 추가 검증이 필요합니다. 실행되지 않으면 지원되는 macOS의 다른 Mac에서 빌드해야 합니다. macOS 다운그레이드는 수행하지 않습니다.

현재 Xcode 27.1은 watchOS 8 빌드와 Series 3의 armv7k 아키텍처를 거부합니다.
따라서 최신 Xcode에서 Series3 프로젝트를 실행하면 배포 버전/아키텍처 오류가 발생합니다.
Xcode 26이 이 Mac에 없어 Series 3의 실제 설치·서명·심박수·음성·GPS 동작은 검증하지 못했습니다.
기기 연결 여부는 코드 호환성과 별도로 Xcode 26에서 확인해야 합니다.

## 호환 수정

- Swift 패키지 최소 watchOS를 8로 변경.
- 화면 상태 변경 감지는 watchOS 8에서 사용할 수 있는 API 사용.
- 지도 텍스트 색상은 watchOS 8 호환 API 사용.
- 마이크 권한은 watchOS 10 이상에서 최신 API, 이전 버전에서 AVAudioSession API 사용.
- 기존 최신 프로젝트의 최소 watchOS 10 설정, Signing Team, 번들 ID 유지.
- Series3 프로젝트는 Xcode 26에서 읽을 수 있도록 프로젝트 형식 77 사용.
- 재생성용 설정: 최신 `project.yml`, Series3 `project-series3.yml`.

## 검증 (2026-11-09)

- armv7k / watchOS 8.0 대상 HikingCore·HikingWatchMaps 모듈 및 Watch 앱 소스 타입 검사 통과.
  현재 SDK로 API 가용성을 검사했으며, 패키지 리소스 접근자는 검사 전용 임시 파일을 사용했습니다.
  이 검사는 구형 SDK 전체 빌드·실기기 실행을 대체하지 않습니다.
- Xcode 27.1 최신 프로젝트의 iPhone + Watch Release 통합 빌드 통과 (서명 없음).
- 실제 Series 3용 전체 빌드는 Xcode 26 설치 후 필요합니다.

공식 지원 범위: https://developer.apple.com/xcode/system-requirements/
다운로드: https://developer.apple.com/download/all/
