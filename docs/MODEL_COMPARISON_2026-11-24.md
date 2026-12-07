# iPhone 모델 학습 전·후 반복 실험 — 2026-11-24

완료된 조건: 6/6. 각 조건은 첫 요청 1회와 재사용 9회, 총 10회다.

| 조건 | 계약 통과 | 첫 요청(초) | 재사용 중앙값(초) | 재사용 최소–최대(초) | 관측 앱 메모리 최대(MiB) | OS 발열 등급 |
|---|---:|---:|---:|---:|---:|---|
| 학습 후 0.5B | 10/10 | 11.61 | 11.46 | 10.69–12.37 | 316.1 | nominal, fair, serious |
| 학습 후 1.5B | 10/10 | 25.50 | 31.58 | 26.50–31.75 | 441.8 | nominal, fair, serious |
| 학습 후 3B | 10/10 | 54.49 | 63.95 | 59.54–65.40 | 509.2 | nominal, fair, serious |
| 학습 전 0.5B | 0/10 | — | — | —–— | 321.3 | nominal, fair, serious |
| 학습 전 1.5B | 0/10 | — | — | —–— | 443.7 | nominal, fair, serious |
| 학습 전 3B | 0/10 | — | — | —–— | 515.8 | nominal, fair, serious |

## 모델별 성공률·거절률

거절률 = (`invalidStructuredOutput` + `unsupportedTrainedWorkflow` 요청 수) ÷ 모델별 전체 요청 수 × 100. 기타 오류·취소는 거절과 별도로 집계한다.

| 조건 | 요청 수 | 계약 통과율 | 거절 수 | 거절률 | 기타 실패 수 | 주요 거절 사유 |
|---|---:|---:|---:|---:|---:|---|
| 학습 후 0.5B | 10 | 100% | 0 | 0% | 0 | 없음 |
| 학습 후 1.5B | 10 | 100% | 0 | 0% | 0 | 없음 |
| 학습 후 3B | 10 | 100% | 0 | 0% | 0 | 없음 |
| 학습 전 0.5B | 10 | 0% | 10 | 100% | 0 | invalidStructuredOutput (10회) |
| 학습 전 1.5B | 10 | 0% | 10 | 100% | 0 | unsupportedTrainedWorkflow (10회) |
| 학습 전 3B | 10 | 0% | 10 | 100% | 0 | unsupportedTrainedWorkflow (10회) |

이 값은 **같은 질문 하나를 10번 반복한 당시 앱 파이프라인의 거절률**이다. 일반적인 Q&A 오답률이나 모델의 안전상 답변 거부율이 아니다. 전체 RAG를 연결하기 전 버전의 결과이며 현재 RAG 버전 성능으로 재사용하지 않는다.

마지막 학습 전 3B는 저장 공간 부족으로 한 차례 설치가 중단된 뒤 재개했다. 기존 50회는 다시 실행하지 않았다. 최종 원본 6개에서 각 10회, 총 60회의 기록을 확인했다.


## 측정 방법

- iPhone 14, 같은 로컬 llama.cpp b11785/Metal 런타임과 A/B 구조화 JSON 파이프라인을 사용했다. 모델은 한 번에 하나만 앱에 포함했다.
- 학습 전은 전달 패키지의 Qwen2.5 Instruct 베이스이며 도메인 LoRA를 병합하지 않았다. 같은 변환 소스와 Q4_K_M 양자화를 적용했다.
- 질문은 ‘지금 고도와 남은 거리를 알려줘’ 하나를 반복했다. 고도 812m·잔여 거리 1250m·심박수 112bpm·걸음 2100은 가상 입력이다.
- 첫 요청 cold는 모델이 메모리에 없다는 뜻이다. OS 파일 캐시와 GPU 캐시를 비우지 않았다.
- 호출 시간은 모델 로딩·A/B 입력 처리·생성·검증·문장 조립을 포함하며 음성 인식·UI 표시·대기열은 제외한다.
- 0.5초 간격으로 앱 phys_footprint, OS 발열 등급, 배터리·충전 상태, 밝기, 저전력 모드를 저장했다. 각 요청 전후 관측과 토큰·오류·답변도 원본에 있다. 앱의 지도·GPS 미리보기 등 다른 작업이 함께 실행될 수 있다.
- 첫 1.5B는 nominal에서 시작했고, 이후 조건은 nominal을 기다렸다. 냉각 중만 화면을 어둡게 하고 측정 직전 원래 밝기로 복원을 요청했다. 초기 관측값에 5%가 남은 경우가 있어 첫 요청의 밝기가 완전히 동일했다고 주장하지 않는다. 실제 관측값은 아래 표와 원본을 기준으로 한다.

## 해석의 한계

- **섭씨 기기 온도·배터리 온도·주변 온도는 미측정이다.** 외부 온도계가 없었다. OS 발열 등급을 섭씨로 환산하지 않았다.
- 계약 통과는 JSON 스키마와 검색 ID 선택 검증이다. 전반적인 답변 정확도·의료 안전성·학습 성능 점수가 아니다. 고정 질문 하나의 반복이므로 질문 분포 전체로 일반화할 수 없다. 이것은 10번의 독립 cold-start 시험이 아니라 한 프로세스에서 첫 요청 1회와 연속 재사용 9회다.
- 재사용 지연 통계는 성공한 요청만 집계하며 실패 수를 별도로 표시한다. 실패한 A만의 시간을 완성된 A+B 응답과 섞지 않는다. 미완료 조건은 실행한 작업량이 다르므로 발열·메모리의 직접적인 효율 우열도 단정하지 않는다.
- 실행 순서는 무작위화하지 않았다. 충전·잔량·밝기 차이, 잔여 열과 OS 작업의 영향을 완전히 통제하지 않았다. 모델만의 인과 효과라고 단정하지 않는다.
- 충전 중 배터리 잔량 변화를 전력 효율로 해석하지 않는다. 직접 전력(W)·에너지(J)·CPU 사용률·GPU 메모리는 측정하지 않았다.
- 메모리는 관측된 앱 footprint 최대이며 순간 절대 최고치·모델 단독 RAM·GPU 전체 할당량이 아니다. 열 등급 상승과 지연 증가가 함께 나타나도 스로틀링의 직접 측정은 아니다.

## 실제 측정 조건

| 모델 ID | 시작/끝 발열 | 첫 요청 직전 밝기 | 재사용 직전 밝기 중앙값 | 배터리 시작→끝 | 충전 상태 | 냉각 대기(초) |
|---|---|---:|---:|---|---|---:|
| qwen25_0p5b-v7-Q4_K_M | nominal / serious | 5.0% | 80.0% | 75.0% → 75.0% | charging | 77.74 |
| qwen25_1p5b-v7-Q4_K_M | nominal / serious | 80.0% | 80.0% | 70.0% → 70.0% | charging | — |
| qwen25_3b-v7-Q4_K_M | nominal / serious | 80.0% | 80.0% | 80.0% → 85.0% | charging | 0.00 |
| qwen25_0p5b-base-Q4_K_M | nominal / serious | 80.0% | 80.0% | 85.0% → 85.0% | charging | 365.99 |
| qwen25_1p5b-base-Q4_K_M | nominal / serious | 80.0% | 80.0% | 85.0% → 85.0% | charging | 206.28 |
| qwen25_3b-base-Q4_K_M | nominal / serious | 80.0% | 80.0% | 95.0% → 95.0% | charging | 0.00 |

## 원본과 재현 자료

- [집계 JSON](data/model-comparison-2026-11-24/summary.json)
- [실험 설정](data/model-comparison-2026-11-24/experiment-protocol.json)
- [학습 전 변환 출처·해시](data/model-comparison-2026-11-24/pretrained-control-provenance.json)
- [qwen25_0p5b-v7-Q4_K_M 원본](data/model-comparison-2026-11-24/iphone-benchmark-2026-11-24T09-56-07Z-603F9761.json)
- [qwen25_1p5b-v7-Q4_K_M 원본](data/model-comparison-2026-11-24/iphone-benchmark-2026-11-24T09-46-00Z-CE061B6C.json)
- [qwen25_3b-v7-Q4_K_M 원본](data/model-comparison-2026-11-24/iphone-benchmark-2026-11-24T10-07-59Z-E1FFDB6D.json)
- [qwen25_0p5b-base-Q4_K_M 원본](data/model-comparison-2026-11-24/iphone-benchmark-2026-11-24T10-19-00Z-ECF072EE.json)
- [qwen25_1p5b-base-Q4_K_M 원본](data/model-comparison-2026-11-24/iphone-benchmark-2026-11-24T10-28-13Z-7699C6ED.json)
- [qwen25_3b-base-Q4_K_M 원본](data/model-comparison-2026-11-24/iphone-benchmark-2026-11-24T10-57-57Z-457F3144.json)

## 미완료·거절 사유

현재 앱은 사실·센서 질문에 대한 제한된 Swift 어댑터이며, 전달 패키지의 Python 상태·의료·대화 런타임 전체를 이식한 상태가 아니다. 같은 A/B 프롬프트를 사용했지만 각 모델이 선택하는 의도·응답 종류가 달라 뒤 단계에 진입하지 못할 수 있다.

- `invalidStructuredOutput`: A/B 스키마 검사 또는 B의 검색 ID·행동 선택 일치 검사를 통과하지 못했다. 이 오류 코드만으로 어느 단계인지 세분할 수 없다.
- `unsupportedTrainedWorkflow`: A JSON을 파싱한 뒤 현재 Swift 어댑터가 지원하는 사실 질문 범위 밖으로 분류됐다. JSON 문법 오류나 일반적인 언어 이해 실패를 뜻하지 않는다. B까지 완료되지 않은 요청이다.
- 이러한 거절을 포함한 앱 파이프라인 완료율을 일반적인 모델 정확도나 원본 Python 런타임의 성능 점수로 사용하지 않는다.

| 모델 | 사유 | 횟수 | 실패/거절 종료까지 중앙값(초) |
|---|---|---:|---:|
| qwen25_0p5b-base-Q4_K_M | invalidStructuredOutput | 10 | 14.76 |
| qwen25_1p5b-base-Q4_K_M | unsupportedTrainedWorkflow | 10 | 31.67 |
| qwen25_3b-base-Q4_K_M | unsupportedTrainedWorkflow | 10 | 63.00 |

## 그래프

![회차별 지연과 입력 처리 시간](data/model-comparison-2026-11-24/latency-per-request.png)

![OS 발열 등급과 앱 메모리 관측값](data/model-comparison-2026-11-24/thermal-and-memory.png)

## 회차별 기록

시간 단위는 초다. 토큰 수는 A+B 생성 토큰 합계이며, 지연에는 A/B 전체 호출이 포함된다.

| 모델 | 회차 | 전체 | 로딩 | 입력 처리 | 생성 | 토큰 | 계약 통과 | 시작→끝 발열 | 오류 |
|---|---|---:|---:|---:|---:|---:|---|---|---|
| qwen25_0p5b-v7-Q4_K_M | cold | 11.61 | 0.86 | 6.34 | 4.37 | 108 | True | nominal → nominal |  |
| qwen25_0p5b-v7-Q4_K_M | warm-1 | 10.69 | 0.00 | 6.17 | 4.50 | 108 | True | nominal → nominal |  |
| qwen25_0p5b-v7-Q4_K_M | warm-2 | 10.81 | 0.00 | 6.49 | 4.30 | 108 | True | nominal → nominal |  |
| qwen25_0p5b-v7-Q4_K_M | warm-3 | 10.99 | 0.00 | 6.75 | 4.22 | 108 | True | nominal → nominal |  |
| qwen25_0p5b-v7-Q4_K_M | warm-4 | 11.40 | 0.00 | 6.96 | 4.42 | 108 | True | nominal → fair |  |
| qwen25_0p5b-v7-Q4_K_M | warm-5 | 11.57 | 0.00 | 7.07 | 4.48 | 108 | True | fair → fair |  |
| qwen25_0p5b-v7-Q4_K_M | warm-6 | 11.46 | 0.00 | 7.16 | 4.28 | 108 | True | fair → fair |  |
| qwen25_0p5b-v7-Q4_K_M | warm-7 | 12.05 | 0.00 | 7.54 | 4.48 | 108 | True | fair → fair |  |
| qwen25_0p5b-v7-Q4_K_M | warm-8 | 11.48 | 0.00 | 7.24 | 4.22 | 108 | True | fair → serious |  |
| qwen25_0p5b-v7-Q4_K_M | warm-9 | 12.37 | 0.00 | 7.81 | 4.54 | 108 | True | serious → serious |  |
| qwen25_1p5b-v7-Q4_K_M | cold | 25.50 | 1.38 | 17.46 | 6.60 | 108 | True | nominal → nominal |  |
| qwen25_1p5b-v7-Q4_K_M | warm-1 | 26.50 | 0.00 | 19.92 | 6.53 | 108 | True | nominal → nominal |  |
| qwen25_1p5b-v7-Q4_K_M | warm-2 | 27.58 | 0.00 | 20.92 | 6.61 | 108 | True | nominal → fair |  |
| qwen25_1p5b-v7-Q4_K_M | warm-3 | 30.28 | 0.00 | 23.17 | 7.06 | 108 | True | fair → fair |  |
| qwen25_1p5b-v7-Q4_K_M | warm-4 | 31.64 | 0.00 | 24.52 | 7.07 | 108 | True | fair → serious |  |
| qwen25_1p5b-v7-Q4_K_M | warm-5 | 31.58 | 0.00 | 24.49 | 7.06 | 108 | True | serious → serious |  |
| qwen25_1p5b-v7-Q4_K_M | warm-6 | 31.26 | 0.00 | 24.23 | 6.98 | 108 | True | serious → serious |  |
| qwen25_1p5b-v7-Q4_K_M | warm-7 | 31.68 | 0.00 | 24.50 | 7.13 | 108 | True | serious → serious |  |
| qwen25_1p5b-v7-Q4_K_M | warm-8 | 31.74 | 0.00 | 24.61 | 7.08 | 108 | True | serious → serious |  |
| qwen25_1p5b-v7-Q4_K_M | warm-9 | 31.75 | 0.00 | 24.65 | 7.06 | 108 | True | serious → serious |  |
| qwen25_3b-v7-Q4_K_M | cold | 54.49 | 3.07 | 38.98 | 12.37 | 113 | True | nominal → fair |  |
| qwen25_3b-v7-Q4_K_M | warm-1 | 59.54 | 0.00 | 46.61 | 12.86 | 113 | True | fair → serious |  |
| qwen25_3b-v7-Q4_K_M | warm-2 | 65.40 | 0.00 | 52.61 | 12.73 | 113 | True | serious → serious |  |
| qwen25_3b-v7-Q4_K_M | warm-3 | 63.21 | 0.00 | 50.53 | 12.62 | 113 | True | serious → serious |  |
| qwen25_3b-v7-Q4_K_M | warm-4 | 63.24 | 0.00 | 50.59 | 12.60 | 113 | True | serious → serious |  |
| qwen25_3b-v7-Q4_K_M | warm-5 | 63.72 | 0.00 | 51.02 | 12.65 | 113 | True | serious → serious |  |
| qwen25_3b-v7-Q4_K_M | warm-6 | 63.95 | 0.00 | 51.17 | 12.73 | 113 | True | serious → serious |  |
| qwen25_3b-v7-Q4_K_M | warm-7 | 63.98 | 0.00 | 51.23 | 12.70 | 113 | True | serious → serious |  |
| qwen25_3b-v7-Q4_K_M | warm-8 | 64.29 | 0.00 | 51.61 | 12.63 | 113 | True | serious → serious |  |
| qwen25_3b-v7-Q4_K_M | warm-9 | 64.77 | 0.00 | 52.00 | 12.71 | 113 | True | serious → serious |  |
| qwen25_0p5b-base-Q4_K_M | cold | 14.34 | 0.86 | 5.30 | 8.16 | 166 | False | nominal → nominal | invalidStructuredOutput |
| qwen25_0p5b-base-Q4_K_M | warm-1 | 14.25 | 0.00 | 5.70 | 8.53 | 166 | False | nominal → nominal | invalidStructuredOutput |
| qwen25_0p5b-base-Q4_K_M | warm-2 | 14.55 | 0.00 | 5.91 | 8.63 | 166 | False | nominal → nominal | invalidStructuredOutput |
| qwen25_0p5b-base-Q4_K_M | warm-3 | 14.59 | 0.00 | 6.09 | 8.48 | 166 | False | nominal → fair | invalidStructuredOutput |
| qwen25_0p5b-base-Q4_K_M | warm-4 | 14.82 | 0.00 | 6.17 | 8.64 | 166 | False | fair → fair | invalidStructuredOutput |
| qwen25_0p5b-base-Q4_K_M | warm-5 | 14.77 | 0.00 | 6.19 | 8.56 | 166 | False | fair → fair | invalidStructuredOutput |
| qwen25_0p5b-base-Q4_K_M | warm-6 | 14.96 | 0.00 | 6.23 | 8.72 | 166 | False | fair → fair | invalidStructuredOutput |
| qwen25_0p5b-base-Q4_K_M | warm-7 | 14.74 | 0.00 | 6.27 | 8.46 | 166 | False | fair → serious | invalidStructuredOutput |
| qwen25_0p5b-base-Q4_K_M | warm-8 | 15.15 | 0.00 | 6.41 | 8.73 | 166 | False | serious → serious | invalidStructuredOutput |
| qwen25_0p5b-base-Q4_K_M | warm-9 | 15.94 | 0.00 | 7.37 | 8.56 | 166 | False | serious → serious | invalidStructuredOutput |
| qwen25_1p5b-base-Q4_K_M | cold | 25.05 | 1.32 | 14.94 | 8.76 | 135 | False | nominal → nominal | unsupportedTrainedWorkflow |
| qwen25_1p5b-base-Q4_K_M | warm-1 | 26.43 | 0.00 | 17.59 | 8.82 | 135 | False | nominal → fair | unsupportedTrainedWorkflow |
| qwen25_1p5b-base-Q4_K_M | warm-2 | 28.32 | 0.00 | 19.37 | 8.93 | 135 | False | fair → fair | unsupportedTrainedWorkflow |
| qwen25_1p5b-base-Q4_K_M | warm-3 | 30.00 | 0.00 | 20.89 | 9.09 | 135 | False | fair → serious | unsupportedTrainedWorkflow |
| qwen25_1p5b-base-Q4_K_M | warm-4 | 32.10 | 0.00 | 22.92 | 9.16 | 135 | False | serious → serious | unsupportedTrainedWorkflow |
| qwen25_1p5b-base-Q4_K_M | warm-5 | 31.92 | 0.00 | 22.81 | 9.09 | 135 | False | serious → serious | unsupportedTrainedWorkflow |
| qwen25_1p5b-base-Q4_K_M | warm-6 | 31.67 | 0.00 | 22.55 | 9.09 | 135 | False | serious → serious | unsupportedTrainedWorkflow |
| qwen25_1p5b-base-Q4_K_M | warm-7 | 31.73 | 0.00 | 22.58 | 9.12 | 135 | False | serious → serious | unsupportedTrainedWorkflow |
| qwen25_1p5b-base-Q4_K_M | warm-8 | 31.69 | 0.00 | 22.55 | 9.12 | 135 | False | serious → serious | unsupportedTrainedWorkflow |
| qwen25_1p5b-base-Q4_K_M | warm-9 | 31.67 | 0.00 | 22.54 | 9.10 | 135 | False | serious → serious | unsupportedTrainedWorkflow |
| qwen25_3b-base-Q4_K_M | cold | 54.19 | 4.16 | 31.78 | 18.22 | 151 | False | nominal → nominal | unsupportedTrainedWorkflow |
| qwen25_3b-base-Q4_K_M | warm-1 | 54.52 | 0.00 | 36.12 | 18.36 | 151 | False | nominal → fair | unsupportedTrainedWorkflow |
| qwen25_3b-base-Q4_K_M | warm-2 | 60.30 | 0.00 | 41.87 | 18.40 | 151 | False | fair → fair | unsupportedTrainedWorkflow |
| qwen25_3b-base-Q4_K_M | warm-3 | 61.55 | 0.00 | 42.80 | 18.72 | 151 | False | fair → fair | unsupportedTrainedWorkflow |
| qwen25_3b-base-Q4_K_M | warm-4 | 62.66 | 0.00 | 43.94 | 18.68 | 151 | False | fair → fair | unsupportedTrainedWorkflow |
| qwen25_3b-base-Q4_K_M | warm-5 | 63.34 | 0.00 | 44.70 | 18.61 | 151 | False | fair → fair | unsupportedTrainedWorkflow |
| qwen25_3b-base-Q4_K_M | warm-6 | 63.54 | 0.00 | 44.83 | 18.69 | 151 | False | fair → serious | unsupportedTrainedWorkflow |
| qwen25_3b-base-Q4_K_M | warm-7 | 63.69 | 0.00 | 44.99 | 18.67 | 151 | False | serious → serious | unsupportedTrainedWorkflow |
| qwen25_3b-base-Q4_K_M | warm-8 | 63.60 | 0.00 | 44.95 | 18.62 | 151 | False | serious → serious | unsupportedTrainedWorkflow |
| qwen25_3b-base-Q4_K_M | warm-9 | 65.26 | 0.00 | 46.52 | 18.71 | 151 | False | serious → serious | unsupportedTrainedWorkflow |
