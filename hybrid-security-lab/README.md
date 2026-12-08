# 하이브리드 및 경계 보안 통합 — 실습 스크립트

버전 v0.5

「하이브리드 및 경계 보안 통합」 교과목(0~10장)의 실습 환경을 만들고, 시간당 요금이 큰 리소스를 매일 지웠다 되살리는 공통 스크립트다. 사용 방법의 자세한 설명은 교안 0장을 따른다.

## 설치

관리 터미널(Ubuntu 22.04/24.04, VMware VM 또는 WSL)에서 실행한다. AWS CLI 2.32.0 이상, `jq`, `ssh`, `python3`이 필요하다.

```bash
mkdir -p ~/labs
git clone https://github.com/sunnykid/hybrid-cloudsec.git ~/labs/hybrid-cloudsec
ln -sfn ~/labs/hybrid-cloudsec/hybrid-security-lab ~/labs/hybrid
cd ~/labs/hybrid
cp lab-config.example.sh lab-config.sh
chmod 700 ~/labs/hybrid-cloudsec/hybrid-security-lab
chmod +x bin/*.sh
```

저장소의 `hybrid-security-lab` 폴더를 `~/labs/hybrid`로 연결(심볼릭 링크)하므로, 교안의 모든 경로(`~/labs/hybrid/...`)를 그대로 쓴다.

`lab-config.sh`를 열어 `LAB_PREFIX`(`<이니셜>-hybrid`)와 `LAB_DOMAIN`(본인 하위 도메인)을 바꾼다. 이 파일은 개인 설정이라 저장소에 올라가지 않는다.

```bash
aws login --profile lab
source ~/labs/hybrid/lab-config.sh
for f in ~/labs/hybrid/bin/*.sh; do bash -n "$f" && echo "OK   $(basename "$f")" || echo "FAIL $(basename "$f")"; done
```

16개 파일이 모두 `OK`여야 한다.

## 파일

| 파일 | 역할 |
| --- | --- |
| `lab-config.example.sh` | 설정 견본. 복사해 `lab-config.sh`로 쓰고, 새 터미널마다 `source`한다 |
| `lab-functions.sh` | 상태 대기 `lab_wait_value`, 변수 저장 `lab_save_env` |
| `bin/lab-common.sh` | 모든 스크립트가 불러오는 공통 함수(직접 실행하지 않는다) |
| `bin/*.sh` | 환경 구축·비용 리소스 관리 스크립트(아래 표) |

실습 중 생기는 `lab-config.sh`, `lab-env.sh`, `lab-state`, `ssh_config`, 키 파일, 각 장의 작업 폴더는 `.gitignore`로 제외된다.

- `lab-env.sh`는 `lab_save_env`만 쓴다. 맨 앞 줄이 셸에 남아 있던 옛 리소스 ID를 지운 뒤 저장된 값을 불러오므로, `source ~/labs/hybrid/lab-config.sh` 한 번이면 삭제된 리소스의 ID가 남지 않는다. 설정 변수(`LAB_PREFIX` 등)는 저장하지 않고 `lab-config.sh` 값을 따른다.
- `ssh_config`는 `lab-base-up.sh`가 만들고, 이후 `lab-env-refresh.sh`(resume·pause·각 up/down 스크립트가 자동 실행)가 Bastion EIP 주소와 다르면 다시 쓴다.

## 스크립트

| 스크립트 | 역할 | 사용 장 |
| --- | --- | --- |
| `lab-base-up.sh` | 기본 환경(VPC 4·서브넷 9·라우팅 테이블 5·IGW·SG 5·키·도구 AMI·EC2 6·Bastion EIP·ssh_config) 생성 | 1장 1회 |
| `lab-env-refresh.sh` | 이름 태그로 내 리소스 ID를 다시 조회해 `lab-env.sh` 갱신, Bastion 주소가 바뀌었으면 `ssh_config`도 갱신 | 다른 스크립트가 자동 실행, 수시 |
| `tgw-up.sh base` / `tgw-up.sh egress` | TGW·라우팅 테이블·Attachment·Association·Propagation·Blackhole·VPC 경로 구성. `egress`는 5장 Security Attachment·Core RT·기본 경로와 6장 방화벽 서브넷 표의 반환 경로까지 | 3~6장, 10장 |
| `tgw-down.sh` | 위 구성 삭제 | 매일 종료 |
| `resolver-up.sh` / `resolver-down.sh` | Resolver 엔드포인트 2개와 Forward 규칙 생성·삭제 | 3~4장 |
| `egress-up.sh` / `egress-down.sh` | 중앙 NAT Gateway·EIP 생성·삭제 | 5~6장 |
| `nfw-up.sh` / `nfw-down.sh` | Network Firewall 생성·경로 삽입 / 경로 복구·삭제 | 6장 |
| `lab-pause.sh` | 수업 종료: 복구 기록을 남기고 비용 리소스 삭제·EC2 중지 | 매일 종료 |
| `lab-resume.sh` | 수업 시작: EC2 시작, Bastion 허용 IP 갱신, 기록대로 복구. `--ec2 [이름...]`은 EC2만 시작 | 매일 시작 |
| `bastion-myip.sh` | 현재 공인 IP만 Bastion SSH를 허용하도록 SG 갱신 | IP가 바뀌었을 때 |
| `lab-status.sh` | 요금이 계속 붙는 내 리소스 표시 | 수시, 매일 종료 |
| `lab-destroy.sh` | 과정 종료: 내 리소스를 의존성 순서대로 모두 삭제 | 과정 종료 |

## 매일 수업

```bash
# 시작
aws login --profile lab
source ~/labs/hybrid/lab-config.sh
lab-resume.sh
source ~/labs/hybrid/lab-config.sh   # 새 ID 반영(옛 ID는 자동으로 지워진다)

# 종료
lab-pause.sh
aws logout --profile lab
```

## 스크립트 갱신

강사가 스크립트를 고치면 다음으로 받는다. 개인 파일은 `.gitignore`로 제외되어 있어 충돌하지 않는다.

```bash
cd ~/labs/hybrid-cloudsec && git pull
```
