# Hiking API v1

Python 3.9+ 표준 라이브러리, 단일 사용자 토큰, SQLite 영속 저장. 토큰은 환경변수 HIKING_API_TOKEN(최소 24자).
`/health` 외 모든 요청에 `Authorization: Bearer <token>` 필요. 토큰을 로그에 기록하지 않습니다.
기본 바인딩 127.0.0.1:8787. 공개 서비스용 사용자별 인증/소유권은 미구현입니다.

| Method | Path | 내용 |
|---|---|---|
| GET | /health | 상태·스키마 버전 |
| GET | /v1/trails | 등록한 경로 요약 목록 |
| GET | /v1/trails/{id} | Trail 전체, 순서 있는 WGS84 좌표 |
| GET | /v1/maps | 지도 패키지 목록 |
| GET | /v1/maps/{id}/manifest | 영역·zoom·타일 목록·SHA-256·저작권 |
| GET | /v1/maps/{id}/tiles/{z}/{x}/{y} | XYZ PNG 바이트 |
| PUT | /v1/hikes/{id} | 완료한 HikeRecord 저장 |
| GET | /v1/hikes/{id} | 저장한 기록 조회 |

PUT Content-Type application/json, 최대 16MiB, 최대 센서 샘플 100,000개.
날짜는 Unix 초. endedAt 필요, sample.timestamp는 startedAt..endedAt 내에서 시간순이어야 합니다.
동일 ID·동일 데이터 재전송은 200. 동일 ID·다른 데이터는 409. 인증 실패 401, 형식 오류 400,
과대 요청 413, JSON 외 형식 415, 미등록 자료 404.
키와 단위는 native/Sources/HikingCore/Models.swift가 기준입니다. JSON은 camelCase, optional 값은 생략 가능.
최대 샘플 수에 도달하기 전에 산행을 종료하고 새 기록을 시작하세요. 16MiB보다 큰 기록의 분할 전송은 후속 작업입니다.

경로·지도는 관리자가 tools/import_trail.py, tools/import_tiles.py로 서버 파일에 등록합니다.
인증된 API를 통한 경로 임의 수정·삭제 엔드포인트는 없습니다. 업로드한 산행은 DB에 저장됩니다.
원본 센서는 학습용으로 외부 전송하지 않습니다. 안내 종료 후 사용자가 기록 저장을 선택하고, 다시 동기화를 선택할 때 이 서버로 업로드합니다. 안내 중에는 산행 파일을 생성하지 않습니다.

지도 설치는 staging 디렉터리에 받고 전체 SHA-256 확인 후 원자적 디렉터리 이동으로 활성화합니다.
manifest는 관리자가 등록한 패키지 인덱스이며 SHA-256은 손상 확인용입니다. 공급자 진위 보장은 HTTPS와 신뢰할 수 있는 서버 운영에 달려 있습니다.
