# 지인에게 iPhone 앱 배포하기

2026-10-21 Apple 공식 안내 확인 기준입니다. 현재 프로젝트의 배포 업로드·유료 가입은 진행하지 않았습니다.

## 이번 프로젝트 배포 상태

- 배포 방식: TestFlight 외부 테스터, **이메일 초대만 사용**, 공개 링크 생성 안 함.
- 현재 유료 멤버십 미가입. 가입이 완료된 후 서명·업로드 단계로 진행합니다.
- 현재 앱 식별자: `com.sumin.offlinehiking2026`, Watch: `com.sumin.offlinehiking2026.watchkitapp`.
- 현재 버전/빌드: `1.0` / `1`. App Store Connect 앱 등록 여부는 아직 확인하지 않았습니다.
- 배포 전 남은 준비: 앱 아이콘과 리소스 등록, 유료 팀 서명, 실기기 확인, Archive 검증, 베타 정보와 연락처 입력.

가입은 [Apple Developer Program](https://developer.apple.com/programs/enroll/)에서 본인 Apple 계정으로 진행합니다.
학교·연구실에 기존 유료 개발자 팀이 있다면, 새로 결제하기 전에 해당 팀의 앱 배포 권한을 받을 수 있는지 확인해도 됩니다.

### TestFlight 입력용 초안

앱 이름 후보: **산행 동반자** (등록 가능 여부는 App Store Connect에서 확인)

베타 앱 설명:

> 간월산·신불산 등산로를 선택하고 iPhone의 현재 위치, 고도, 걸음 수와 경로 안내를 확인하는 산행 앱입니다. Apple Watch 연결 시 심박수를 표시합니다. 텍스트·음성 질문과 Qwen 0.5B의 상태 기반 기기 내 응답을 지원하며, 모델 실패·수치 검증 실패 시 기본 응답으로 전환합니다. 개인 소요시간 예측은 아직 포함하지 않습니다.

테스트 요청 사항:

> 위치·동작 권한 허용 후 지도와 걸음 수를 확인해주세요. 코스 선택 → 안내 시작 → 안내 종료 흐름과 코스 선택 해제를 확인해주세요. Watch가 있으면 Watch 앱을 열어 자동 심박수 측정을 확인해주세요. 음성 입력은 지원 기기의 온디바이스 한국어 인식이 필요합니다. 간월산·신불산 오프라인 지형도는 앱에 포함되어 있으며 도로·건물 정보는 제공하지 않습니다.

심사 참고 사항 초안:

> 기본 위치·코스·센서 기능은 로그인이나 서버 연결 없이 사용할 수 있습니다. 심박수는 Apple Watch와 HealthKit 권한이 필요하며 iPhone 단독으로 측정하지 않습니다. 지도에 포함된 등산로는 2016년 원자료이며 현재 통행 상태는 검증 전입니다. 원본 상행·하행 기준 시간은 개인 잔여 시간 예측이 아닙니다.

피드백 이메일·심사 연락처는 실제 담당자 정보로 입력합니다. 배포 당시 구현과 다른 문구가 있으면 업로드 전에 수정합니다.

## 추천: TestFlight 이메일 초대

지인에게 Xcode 없이 설치하게 하려면 TestFlight 외부 테스터의 이메일 초대가 편합니다.
App Store에 일반 공개하지 않고 베타 테스트할 수 있습니다. 공개 초대 링크는 만들지 않고 지인 이메일만 등록합니다.

필요한 것은 Apple Developer Program 멤버십입니다. 기본 연회비는 USD 99이며 지역별 실제 결제 금액은 가입 화면에서 확인합니다.
외부 테스트 첫 빌드는 베타 심사가 필요하고, 이후 빌드도 심사 대상이 될 수 있습니다.
공식 안내: [멤버십 가입](https://developer.apple.com/help/account/membership/program-enrollment/), [외부 테스터 초대](https://developer.apple.com/help/app-store-connect/test-a-beta-version/invite-external-testers/).

배포 순서:

1. 유료 개발자 팀을 준비하고 iPhone·Watch 타깃의 Signing Team과 Bundle Identifier를 맞춥니다.
2. App Store Connect에 같은 iPhone Bundle Identifier로 앱을 등록합니다.
3. 실제 사용할 iPhone·Watch에서 실행을 확인하고 앱 아이콘·권한 설명·버전/빌드 번호를 준비합니다.
4. Xcode에서 `OfflineHiking` 스킴과 일반 iOS 기기 대상을 고르고 Product → Archive를 실행합니다.
5. Organizer에서 Distribute App → App Store Connect 흐름으로 업로드합니다. 서명 없는 로컬 검증 빌드는 업로드할 수 없습니다.
6. App Store Connect → 앱 → TestFlight에서 테스트 설명·연락처·요청되는 정보를 작성합니다.
7. External Testing 그룹을 만들고 빌드를 추가해 베타 심사를 요청합니다.
8. 승인 후 지인 이메일로 초대합니다. 지인은 App Store에서 TestFlight를 설치하고 초대를 수락합니다.

업데이트는 빌드 번호를 올려 다시 업로드합니다. 테스트 빌드의 만료/상태는 TestFlight에서 확인합니다.
지인에게 앱 관리 권한을 주는 내부 테스터 등록은 일반 사용 테스트 목적으로 권장하지 않습니다.

## 비용 없이 현재 방식으로 테스트

지금 쓰는 Personal Team은 Xcode에서 개인 기기에 설치하는 개발 테스트용입니다.
프로비저닝은 발급 후 7일 만료되므로 다시 빌드·설치해야 합니다. 지인이 직접 소스를 받아 본인 Mac/Xcode와 Apple 계정으로 설치하는 방법도 있지만 설치 과정은 간단하지 않습니다.
앱 파일이나 HTML 링크를 보내는 것만으로 현재 네이티브 앱을 설치할 수는 없습니다.
공식 안내: [Personal Team 제한](https://developer.apple.com/help/account/basics/about-your-developer-account).

`dist/index.html`은 화면 데모 공유용입니다. 네이티브 GPS·HealthKit·Watch·온디바이스 모델 앱의 대체 배포 방식은 아닙니다.

프로젝트 설정은 [SETUP.md](../native/SETUP.md), 모델 연결은 [모델 통합 README](../native/MODEL_INTEGRATION_README.md)를 참고하세요.
