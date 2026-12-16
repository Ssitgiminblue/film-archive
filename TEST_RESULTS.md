# 검증 결과

검증일: 2026-10-27 (한국 시간)
환경: Apple Silicon arm64, macOS 27.0.1, Apple Swift 6.3.3, Xcode macOS 26.5 SDK
빌드 대상: arm64 / macOS 14 이상

최종 실행 파일에서 `--self-test`를 실행해 아래 항목을 통과했습니다.

| 검증 | 결과 |
|---|---|
| SQLite 롤/프레임 저장 및 읽기 | 통과 |
| 동일 롤의 중복 프레임 번호 거부 | 통과 |
| 모바일 JSON 촬영 시각/GPS import | 통과 |
| 범위 밖 GPS가 있는 import 전체 거부, 부분 반영 없음 | 통과 |
| 라이브러리 이미지 복사와 원본 해시 유지 | 통과 |
| EXIF JPEG 내보내기 후 GPS 재읽기 | 통과 |
| 촬영 시각 EXIF UTC 변환 재읽기 | 통과 |
| XML 특수문자가 있는 XMP 파싱 | 통과 |
| 포함된 ExifTool로 임시 JPEG 원본 직접 기록 | 통과 |
| 원본 기록 전 백업 SHA-256 일치 | 통과 |
| 메타데이터 기록 전후 JPEG 디코딩 픽셀 데이터 동일 | 통과 |
| 원본 기록 후 GPS 남반구 표시 재읽기 | 통과 |
| 균등 분할 좌표 경계 | 통과 |
| Vision 합성 스트립 사각형 3개 검출 | 통과 |
| 생성한 QR 라벨에서 롤 URI 판독 | 통과 |
| SQLite 스냅샷으로 다시 DB 열기 | 통과 |
| ZIP 생성 → 해제 → DB 및 이미지 해시 확인 | 통과 |
| 실제 Mac 앱 실행, 롤 생성·프레임 추가·편집 화면·설정 UI 표시 | 확인 |
| 임시 서명 검증 `codesign --verify --deep --strict` | 통과 |

최종 자체 검증 출력:

```text
Vision synthetic rectangle candidates: 3
ZIP creation, extraction, restored DB and image hash: PASS
DB, import validation/atomicity, unique frame numbers, image copy, EXIF, XMP, QR, crop, snapshot: PASS
SELF-TEST PASS
```

Google 계정 자격증명이 없어 실제 OAuth 승인, 갱신 토큰, Drive 업로드 및 자동 백업의 외부 서비스 통합 검증은 하지 못했습니다. 관련 구현과 설정 UI는 포함했습니다. 공식 Google OAuth/Drive 문서에 따른 구현입니다.

실제 필름 스트립의 검출 정확도, 다양한 제조사 TIFF/HEIC의 호환성, 대규모 라이브러리 성능, 다른 macOS 버전과 Intel Mac은 검증하지 않았습니다. 합성 이미지 검출 성공은 실제 필름에서의 정확도를 보장하지 않습니다.

## 0.2.0 리팩토링 및 지도 연동

추가 검증:

- ImageIO 축소 이미지 최대 픽셀 크기, 종횡비, 없는 파일 처리: 통과.
- 실제 앱에서 200% 확대 → 렌즈 수정 → 저장 후 200% 유지: 확인.
- 편집 전/후 저장 버튼과 ‘저장 전’ 표시: 확인.
- 백업·보관함·지도·고급 설정 분리 및 위치 화면에서 지도 설정으로 직접 이동: 실제 UI에서 확인.
- Google 지도 HTML의 키 이스케이프, JavaScript 구문 검사, 잘못된 좌표 거부: 통과.
- 로컬 HTTP 지도 페이지 200 응답, 등록되지 않은 경로 404: 통과.
- 실제 WKWebView에서 앱으로 좌표 전달: 통과.

```text
Map coordinate validation, HTML escaping, embedded JavaScript syntax: PASS
Downsampled preview size, aspect ratio, missing file handling: PASS
Vision synthetic rectangle candidates: 3
ZIP creation, extraction, restored DB and image hash: PASS
DB, import validation/atomicity, unique frame numbers, image copy, EXIF, XMP, QR, crop, snapshot: PASS
SELF-TEST PASS
Map loopback HTTP, unknown-route rejection, WKWebView coordinate bridge and invalid coordinate rejection: PASS
MAP TEST PASS
```

Google Maps API 키가 없어 실제 Google 타일 표시·주소 검색·핀 이동의 외부 서비스 통합은 미검증입니다. `--map-test`는 Google 서버에 요청하지 않는 오프라인 웹뷰 통합 검증입니다. API 키 저장 UI와 연결 안내는 키를 입력하지 않은 상태에서 확인했습니다. 대규모 스캔 라이브러리의 실제 속도·메모리 벤치마크는 수행하지 않았습니다.

## 0.3.0 필름 정보 및 롤 이름

필름 이름/감도 분리, 35mm 생략, 120 판형, 250D·800T 표기, 현상 방법, 증감 추가 표기, 다음 번째 번호 계산, 기존 이름 보존, 기존 JSON DB 읽기, 새 필드 직렬화 및 DB 저장 시 자동 이름 생성 검증을 통과했습니다. 현상 방법이 달라도 동일 필름·감도·판형의 번째 번호가 이어지는 것을 확인했습니다. 기존 전체 자체 검증과 오프라인 지도 웹뷰 통합 검증도 통과했습니다.

```text
Roll naming, film/speed split, format/development/suffix, ordinal grouping and legacy DB compatibility: PASS
SELF-TEST PASS
MAP TEST PASS
```

## 0.4.0 롤 정보 편집

- 분리된 편집 초안, 미리보기 계산의 무부작용, 필름 수정 시 기존 번호 유지, 잘못된 번호/감도 누락 검증: 통과.
- 실제 Mac UI에서 기존 롤의 필름·감도를 수정하고 자동 이름 미리보기 확인: 통과.
- 수정 중 취소 → 변경 폐기 확인 → 기존 이름·필름 정보 유지: 확인.
- 새 롤 열기 → 즉시 취소 → 롤 개수 유지: 확인.
- 새 롤에 Kodak Vision3 / 250D / ECN-2 입력 → 저장 → `Kodak Vision3 250D (ECN-2) - 1` 생성 및 롤 개수 증가: 확인.
- 저장된 롤을 다시 열었을 때 필름·감도·현상 방법과 번호 유지: 확인.
- 기존 전체 자체 검증 및 오프라인 지도 웹뷰 검증: PASS.

## 0.5.0 뷰어

실제 UI에서 격자 보기 → 1-shot 집중 보기, 목록의 1열 유지, 3:2 사진과 일치하는 미리보기 영역, 200% 확대와 동일한 뷰포트 비율을 확인했습니다. 기존 자체 검증은 통과했습니다. 핀치/이동은 NSScrollView 기본 제스처에 연결했으며 물리 트랙패드 제스처의 감도는 자동 검증하지 못했습니다.

## 0.6.0 세로 사진 회귀 수정

- 세로/가로/정사각/파노라마 비율을 1200×500, 400×700, 320×180 가용 영역에 맞춰 계산: 비율 유지 및 가로·세로 경계 내 배치 통과.
- 실제 UI에서 400×600 사진의 상하좌우 테두리 전체와 하단 확대 슬라이더·맞춤 버튼이 동시에 보이는 것을 확인.
- 기존 전체 자체 검증 PASS.

## 0.7.0 보기 전환과 메타데이터

실제 Mac UI에서 V 키로 격자→집중→격자 전환, 보기 전환 줄 제거, 하단 한 줄 메타데이터와 연필 버튼, 위치 전용 창을 확인했습니다. 한글 입력 상태의 물리 V 키 전환과 검색창 입력 시 단축키 비활성도 확인했습니다. 메타데이터 한 줄 구성 검증과 기존 자체 검증을 통과했습니다.

## 0.8.0 파일별 Google Drive 백업

- 최종 실행 파일의 `--file-backup-test`: 통과.
- 첫 업로드, 변경 없는 경우 사진 0개 업로드, 사진 1개 추가 + 1개 수정 시 2개만 전송: 통과.
- 과거 사진 버전 보존, 로컬 수정 중 스냅샷 바이트 보존, 원격 체크섬 불일치 재업로드: 통과.
- 전송 실패를 성공으로 표시하지 않음, 재시도 시 완료 파일 재사용: 통과.
- 복구용 manifest 경로/파일 ID 대응, Drive 목록 페이지 이어 읽기, API 비활성 오류 안내: 통과.
- 같은 보관함의 동시 백업 잠금: 통과.
- Python 복구 도구: 이름이 바뀐 Drive 다운로드의 해시 매칭, 이미지 바이트·DB 복원, 기존 대상 거부, 누락/손상·경로 이탈 거부 통과.
- 기존 `--self-test`: macOS 이미지 접근 권한이 있는 환경에서 전체 통과. 제한 환경의 Vision 픽셀 버퍼 생성 실패 후 정상 권한으로 재검증함.
- Google Cloud Film Archive 프로젝트의 Drive API 사용 설정 완료, 기존 OAuth 키체인으로 새 앱 연결 확인.
- 실제 첫 파일별 업로드 진행 확인. 완료 여부는 앱의 ‘최근 성공’과 백업 폴더의 manifest.json으로 확인.

## 0.8.1 롤별 Drive 폴더와 원본 파일명

- 최종 실행 파일 `--file-backup-test`: 통과.
- 서로 다른 롤의 동일 원본 파일명을 각각 유지하고 롤 폴더를 분리: 통과.
- 동일 롤 안에서 이름이 충돌하면 프레임 번호와 식별자로 구분, 덮어쓰기 방지: 통과.
- 기존 UUID 이름 파일을 파일 ID·해시를 유지한 채 이름 변경/이동, 이미지 재업로드 0개: 모의 전송 검사 통과.
- 실제 보관함 50개 롤, 1,668프레임 모두 originalPath가 있어 원래 파일명 확인 가능. 같은 롤 내 원본명 중복은 없음.
- Drive에 변경 버전 전용 폴더를 분리하고 복구용 manifest의 내부 경로 및 파일 ID는 유지.
