# AI 기반 클라우드 보안 운영 — 실습 스크립트

버전 v0.8

「AI 기반 클라우드 보안 운영」 교과목(0~15장)의 기본 실습 환경을 만들고, 매일 수업 시작·종료와 과정 종료 정리를 돕는 공통 스크립트다. 사용 방법의 자세한 설명은 교안 0장을 따른다.

## 설치

실습 VM(Ubuntu 22.04/24.04)에서 실행한다. AWS CLI 2.32.0 이상, `jq`, `ssh`, `python3`이 필요하다.

```bash
mkdir -p ~/labs
[ -d ~/labs/hybrid-cloudsec ] || git clone https://github.com/sunnykid/hybrid-cloudsec.git ~/labs/hybrid-cloudsec
cd ~/labs/hybrid-cloudsec && git pull
ln -sfn ~/labs/hybrid-cloudsec/ai-secops-lab ~/labs/secops
chmod 700 ~/labs/hybrid-cloudsec/ai-secops-lab
cd ~/labs/secops
cp -n lab-config.example.sh lab-config.sh
chmod +x bin/*.sh
python3 -m venv .venv                                  # Python 가상환경도 이 폴더에 둔다(저장소 제외)
.venv/bin/python -m pip install --upgrade pip "boto3[crt]" jsonschema
```

장별 작업 파일(`ch01` 등)도 `~/labs/secops` 안에 만든다. `.gitignore`가 공통 스크립트 외의 파일을 모두 제외하므로 저장소에 올라가지 않는다.

`lab-config.sh`를 열어 `LAB_PREFIX`를 `<이니셜>-secops`로 바꾼다. 이 파일은 개인 설정이라 저장소에 올라가지 않는다.

```bash
aws login --profile lab
source ~/labs/secops/lab-config.sh
for f in ~/labs/secops/bin/*.sh; do bash -n "$f" && echo "OK   $(basename "$f")" || echo "FAIL $(basename "$f")"; done
```

9개 파일이 모두 `OK`여야 한다.

## 파일

| 파일 | 역할 |
| --- | --- |
| `lab-config.example.sh` | 설정 견본. 복사해 `lab-config.sh`로 쓰고, 새 터미널마다 `source`한다 |
| `lab-functions.sh` | 상태 대기 `lab_wait_value`, 변수 저장 `lab_save_env` |
| `bin/lab-common.sh` | 모든 스크립트가 불러오는 공통 함수(직접 실행하지 않는다) |
| `bin/lab-base-up.sh` | 기본 실습 환경 생성(VPC·테스트 EC2·서비스 역할·실습 버킷) |
| `bin/myip-sg.sh` | 테스트 EC2 SSH 허용 IP를 현재 공인 IP로 갱신 |
| `bin/lab-env-refresh.sh` | 이름 태그로 리소스 ID를 다시 찾아 `lab-env.sh`·`ssh_config` 갱신 |
| `bin/shared-check.sh` | 공유 서비스·공용 Trail·계정 한도 조회(아무것도 바꾸지 않음) |
| `bin/lab-status.sh` | 요금이 붙거나 다른 교육생에게 영향을 줄 수 있는 본인 리소스 표시 |
| `bin/lab-pause.sh` | 수업 종료: EC2 중지, 본인 EventBridge 규칙·위협 IP 목록 비활성화 |
| `bin/lab-resume.sh` | 수업 시작: EC2 시작, 허용 IP 갱신, 규칙 복구 |
| `bin/lab-destroy.sh` | 과정 종료: 이름이 `<이니셜>-secops-`로 시작하는 본인 리소스 삭제 |

## 실패 처리

- `lab-pause.sh`·`lab-resume.sh`·`lab-destroy.sh`는 작업을 단계별로 따로 실행한다. 한 단계가 실패해도(예: 권한 거부) 나머지 단계(예: EC2 중지)는 계속하고, 끝에 실패한 작업 목록을 출력하며 종료 코드 1로 끝난다. 원인을 해결한 뒤 다시 실행하면 남은 작업만 처리한다.
- `lab-status.sh`는 조회에 실패한 항목을 "조회 실패"로 표시하고 종료 코드 1로 끝난다. 실패 항목을 "없음"으로 판단하지 않는다.
- `lab-resume.sh`는 규칙이 실제로 없을 때(`ResourceNotFoundException`)와 다시 켠 뒤에만 복구 기록(`lab-state`)을 지운다.
- `shared-check.sh`는 상태를 활성·미활성·일시 중지·조회 권한 없음·조회 오류로 구분해 표시한다.
- 버킷 비우기는 삭제 응답의 실패 목록(`Errors`)을 확인하고 최대 50회까지만 반복한다.

## 공유 리소스

계정에 하나뿐인 서비스(GuardDuty·Security Hub CSPM·Config 기록기·Macie)와 계정 공용 Trail(`secops-trail`)·로그 그룹(`aws-cloudtrail-logs-secops`)은 강사가 과정 전에 만들고 과정 종료 후 정리한다. 스크립트는 이것들을 켜거나 끄거나 지우지 않는다.
