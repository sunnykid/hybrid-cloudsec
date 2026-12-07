#!/bin/bash
# 기본 환경을 만든다(1장 실습 환경 생성). 이미 있는 리소스는 건너뛰므로 중간에 실패하면 원인을 고친 뒤 다시 실행한다.
#   VPC 4 · 서브넷 9 · 라우팅 테이블 5 · IGW 1 · 보안 그룹 5 · 키 페어 · 도구 AMI · EC2 6 · Bastion EIP · ssh_config
source "$(dirname "$0")/lab-common.sh"

ensure_vpc() {   # 이름 CIDR
  local id; id=$(vpc_id "$1-vpc")
  if nz "$id"; then log "VPC $1 있음: $id"; else
    id=$(aws ec2 create-vpc --cidr-block "$2" --tag-specifications "$(TAGS vpc "$1-vpc")" --query Vpc.VpcId --output text)
    aws ec2 wait vpc-available --vpc-ids "$id"
    log "VPC $1 생성: $id"
  fi
  aws ec2 modify-vpc-attribute --vpc-id "$id" --enable-dns-hostnames '{"Value":true}' >/dev/null
  printf '%s' "$id"
}
ensure_subnet() {   # 이름 VPC CIDR AZ
  local id; id=$(subnet_id "$1")
  if ! nz "$id"; then
    id=$(aws ec2 create-subnet --vpc-id "$2" --cidr-block "$3" --availability-zone "$4" \
      --tag-specifications "$(TAGS subnet "$1")" --query Subnet.SubnetId --output text)
    log "서브넷 $1 생성: $id"
  fi
  printf '%s' "$id"
}
ensure_rt() {   # 이름 VPC 서브넷 → 서브넷 전용 라우팅 테이블
  local id; id=$(rt_id "$1-rt")
  if ! nz "$id"; then
    id=$(aws ec2 create-route-table --vpc-id "$2" --tag-specifications "$(TAGS route-table "$1-rt")" \
      --query RouteTable.RouteTableId --output text)
    log "라우팅 테이블 $1-rt 생성: $id"
  fi
  local cur; cur=$(q aws ec2 describe-route-tables --filters "Name=association.subnet-id,Values=$3" \
    --query 'RouteTables[0].RouteTableId')
  [ "$cur" = "$id" ] || aws ec2 associate-route-table --route-table-id "$id" --subnet-id "$3" >/dev/null
  printf '%s' "$id"
}
ensure_sg() {   # 이름 VPC 설명
  local id; id=$(sg_id "$1-sg")
  if ! nz "$id"; then
    id=$(aws ec2 create-security-group --group-name "$P-$1-sg" --description "$3" --vpc-id "$2" \
      --tag-specifications "$(TAGS security-group "$1-sg")" --query GroupId --output text)
    log "보안 그룹 $1-sg 생성: $id"
  fi
  printf '%s' "$id"
}
allow() {   # SG ip-permissions… (규칙마다 따로 추가. 이미 있는 규칙만 건너뛰고 권한·형식 오류는 멈춘다)
  local sg=$1 rule err; shift
  for rule in "$@"; do
    if ! err=$(aws ec2 authorize-security-group-ingress --group-id "$sg" --ip-permissions "$rule" 2>&1 >/dev/null); then
      [[ "$err" == *InvalidPermission.Duplicate* ]] || die "보안 그룹 $sg 규칙 추가 실패: $err"
    fi
  done
}

# 1) VPC·서브넷·라우팅 테이블
log "[1/8] VPC 확인(이미 있는 리소스는 건너뛴다. 단계마다 1~2분 걸릴 수 있다)"
ONPREM=$(ensure_vpc onprem 10.10.0.0/16)
VPCA=$(ensure_vpc workload-a 10.20.0.0/16)
VPCB=$(ensure_vpc workload-b 10.21.0.0/16)
SHARED=$(ensure_vpc shared 10.30.0.0/16)

log "[1/8] 서브넷 9개 확인"
S_ON_PUB=$(ensure_subnet onprem-public "$ONPREM" 10.10.0.0/24 "$LAB_AZ_A")
S_ON_SRV=$(ensure_subnet onprem-server "$ONPREM" 10.10.10.0/24 "$LAB_AZ_A")
ensure_subnet onprem-tgw "$ONPREM" 10.10.250.0/28 "$LAB_AZ_A" >/dev/null
S_A=$(ensure_subnet workload-a-test "$VPCA" 10.20.10.0/24 "$LAB_AZ_A")
S_B=$(ensure_subnet workload-b-test "$VPCB" 10.21.10.0/24 "$LAB_AZ_A")
S_SH=$(ensure_subnet shared-test "$SHARED" 10.30.10.0/24 "$LAB_AZ_A")
ensure_subnet workload-a-tgw "$VPCA" 10.20.250.0/28 "$LAB_AZ_A" >/dev/null
ensure_subnet workload-b-tgw "$VPCB" 10.21.250.0/28 "$LAB_AZ_A" >/dev/null
ensure_subnet shared-tgw "$SHARED" 10.30.250.0/28 "$LAB_AZ_A" >/dev/null

log "[1/8] 라우팅 테이블 5개 확인"
RT_ON_PUB=$(ensure_rt onprem-public "$ONPREM" "$S_ON_PUB")
ensure_rt onprem-server "$ONPREM" "$S_ON_SRV" >/dev/null
ensure_rt workload-a-test "$VPCA" "$S_A" >/dev/null
ensure_rt workload-b-test "$VPCB" "$S_B" >/dev/null
ensure_rt shared-test "$SHARED" "$S_SH" >/dev/null

# 2) 모의 온프레미스 인터넷 출구(IGW)
log "[2/8] 인터넷 게이트웨이 확인"
IGW=$(igw_id onprem-igw)
if ! nz "$IGW"; then
  IGW=$(aws ec2 create-internet-gateway --tag-specifications "$(TAGS internet-gateway onprem-igw)" \
    --query InternetGateway.InternetGatewayId --output text)
  log "IGW 생성: $IGW"
fi
IGW_VPC=$(q aws ec2 describe-internet-gateways --internet-gateway-ids "$IGW" --query 'InternetGateways[0].Attachments[0].VpcId')
nz "$IGW_VPC" || aws ec2 attach-internet-gateway --internet-gateway-id "$IGW" --vpc-id "$ONPREM"
set_route "$RT_ON_PUB" 0.0.0.0/0 --gateway-id "$IGW"

# 3) 보안 그룹
log "[3/8] 보안 그룹 5개와 규칙 확인"
MYIP=$(curl -s --max-time 5 https://checkip.amazonaws.com)
[[ "$MYIP" =~ ^[0-9.]+$ ]] || die "관리 터미널 공인 IP를 확인하지 못했다"
SG_BASTION=$(ensure_sg bastion "$ONPREM" "Lab bastion")
allow "$SG_BASTION" "IpProtocol=tcp,FromPort=22,ToPort=22,IpRanges=[{CidrIp=${MYIP}/32,Description=SSH-from-classroom}]"
TEST_RULES=(
  'IpProtocol=icmp,FromPort=-1,ToPort=-1,IpRanges=[{CidrIp=10.0.0.0/8,Description=Lab-ICMP}]'
  'IpProtocol=tcp,FromPort=80,ToPort=80,IpRanges=[{CidrIp=10.0.0.0/8,Description=Lab-HTTP}]'
  'IpProtocol=tcp,FromPort=22,ToPort=22,IpRanges=[{CidrIp=10.10.0.0/24,Description=SSH-from-bastion-subnet}]'
)
SG_ON=$(ensure_sg onprem-test "$ONPREM" "Lab onprem-test")
SG_A=$(ensure_sg workload-a-test "$VPCA" "Lab workload-a-test")
SG_B=$(ensure_sg workload-b-test "$VPCB" "Lab workload-b-test")
SG_SH=$(ensure_sg shared-test "$SHARED" "Lab shared-test")
for sg in "$SG_ON" "$SG_A" "$SG_B" "$SG_SH"; do allow "$sg" "${TEST_RULES[@]}"; done

# 4) 키 페어
log "[4/8] 키 페어 확인"
KEY_NAME="$P-key"; KEY_FILE="$LAB_HOME/$KEY_NAME.pem"
if aws ec2 describe-key-pairs --key-names "$KEY_NAME" >/dev/null 2>&1; then
  [ -f "$KEY_FILE" ] || die "키 페어 $KEY_NAME 은 있는데 $KEY_FILE 이 없다. 콘솔에서 키 페어를 지우고 다시 실행한다"
else
  aws ec2 create-key-pair --key-name "$KEY_NAME" --key-type ed25519 \
    --tag-specifications "$(TAGS key-pair key)" --query KeyMaterial --output text > "$KEY_FILE"
  chmod 400 "$KEY_FILE"; log "키 페어 생성: $KEY_FILE"
fi

# 5) 도구 AMI — 실습 도구를 미리 설치한 이미지(Workload·Shared VPC에 인터넷 출구가 없어도 도구를 쓸 수 있게 한다)
log "[5/8] 도구 AMI 확인(없으면 새로 만든다. 10~20분)"
AMI=$(q aws ec2 describe-images --owners self --filters "Name=tag:Name,Values=$P-tool-ami" "Name=state,Values=available" \
  --query 'sort_by(Images,&CreationDate)[-1].ImageId')
if ! nz "$AMI"; then
  BASE_AMI=$(aws ssm get-parameter \
    --name /aws/service/canonical/ubuntu/server/24.04/stable/current/amd64/hvm/ebs-gp3/ami-id \
    --query Parameter.Value --output text)
  cat > "$LAB_HOME/builder-userdata.sh" <<'UD'
#!/bin/bash
export DEBIAN_FRONTEND=noninteractive
if apt-get update && apt-get install -y bind9 bind9-utils curl dnsutils netcat-openbsd tcpdump \
     iputils-tracepath python3 jq charon-systemd strongswan-swanctl; then
  systemctl disable --now named strongswan || true
  echo "LAB_TOOLS_OK" > /dev/console
else
  echo "LAB_TOOLS_FAILED" > /dev/console
fi
cloud-init clean --logs
poweroff
UD
  BUILDER=$(aws ec2 run-instances --image-id "$BASE_AMI" --instance-type t3.small --subnet-id "$S_ON_PUB" \
    --security-group-ids "$SG_BASTION" --associate-public-ip-address --metadata-options HttpTokens=required \
    --instance-initiated-shutdown-behavior stop --user-data "file://$LAB_HOME/builder-userdata.sh" \
    --tag-specifications "$(TAGS instance ami-builder)" "$(TAGS volume ami-builder)" \
    --query 'Instances[0].InstanceId' --output text)
  log "도구 AMI 빌드 인스턴스 $BUILDER 시작(패키지 설치 후 스스로 종료, 5~10분)"
  aws ec2 wait instance-running --instance-ids "$BUILDER"
  lab_wait_value stopped 60 15 aws ec2 describe-instances --instance-ids "$BUILDER" \
    --query 'Reservations[0].Instances[0].State.Name' --output text || die "빌드 인스턴스가 멈추지 않았다"
  CONSOLE=""
  log "빌드 인스턴스 종료 확인. 콘솔 출력에서 설치 결과를 찾는다(AWS 반영이 늦으면 최대 10분)"
  for i in $(seq 1 20); do   # 인스턴스가 꺼진 뒤 콘솔 출력이 수 분 늦게 반영될 수 있다
    CONSOLE=$(aws ec2 get-console-output --instance-id "$BUILDER" --latest --query Output --output text 2>/dev/null || true)
    [[ "$CONSOLE" == *LAB_TOOLS_* ]] && break
    log "콘솔 출력에서 설치 결과 확인 중($i/20). 오류가 아니므로 기다린다"; sleep 30
  done
  [[ "$CONSOLE" == *LAB_TOOLS_FAILED* ]] && die "패키지 설치 실패. 빌드 인스턴스 $BUILDER 의 콘솔 출력을 확인하고 종료한 뒤 다시 실행한다"
  [[ "$CONSOLE" == *LAB_TOOLS_OK* ]] || log "참고: 콘솔 출력에서 설치 결과를 확인하지 못했다. 실패가 아니므로 계속 진행한다. 완료 후 1장 10.5 결과 확인의 BIND 도구 검사로 확인한다"
  AMI=$(aws ec2 create-image --instance-id "$BUILDER" --name "$P-tool-ami-$(date +%Y%m%d%H%M)" \
    --tag-specifications "$(TAGS image tool-ami)" "$(TAGS snapshot tool-ami)" --query ImageId --output text)
  lab_wait_value available 80 15 aws ec2 describe-images --image-ids "$AMI" \
    --query 'Images[0].State' --output text || die "AMI가 available이 되지 않았다"
  aws ec2 terminate-instances --instance-ids "$BUILDER" >/dev/null
  log "도구 AMI: $AMI"
else
  log "도구 AMI 있음: $AMI"
fi

# 6) EC2 6대(고정 사설 IP)
log "[6/8] EC2 6대 확인"
cat > "$LAB_HOME/web-userdata.sh" <<'UD'
#!/bin/bash
mkdir -p /srv/www
echo "<h1>$(hostname)</h1>" > /srv/www/index.html
cat > /etc/systemd/system/lab-web.service <<'UNIT'
[Unit]
Description=Lab web service
After=network-online.target
[Service]
ExecStart=/usr/bin/python3 -m http.server 80 --directory /srv/www
Restart=always
[Install]
WantedBy=multi-user.target
UNIT
systemctl daemon-reload
systemctl enable --now lab-web
UD
ensure_instance() {   # 이름 서브넷 사설IP SG [user-data]
  local id; id=$(inst_id "$1")
  if nz "$id"; then log "EC2 $1 있음: $id"; printf '%s' "$id"; return; fi
  local extra=(); [ -n "${5:-}" ] && extra=(--user-data "file://$5")
  id=$(aws ec2 run-instances --image-id "$AMI" --instance-type t3.micro --key-name "$KEY_NAME" \
    --subnet-id "$2" --private-ip-address "$3" --security-group-ids "$4" --no-associate-public-ip-address \
    --metadata-options HttpTokens=required "${extra[@]}" \
    --tag-specifications "$(TAGS instance "$1")" "$(TAGS volume "$1")" "$(TAGS network-interface "$1")" \
    --query 'Instances[0].InstanceId' --output text)
  log "EC2 $1 생성: $id"; printf '%s' "$id"
}
WEB_UD="$LAB_HOME/web-userdata.sh"
I_BASTION=$(ensure_instance onprem-bastion "$S_ON_PUB" 10.10.0.10 "$SG_BASTION")
IDS=("$I_BASTION"
  "$(ensure_instance onprem-bind "$S_ON_SRV" 10.10.10.10 "$SG_ON")"
  "$(ensure_instance onprem-erp "$S_ON_SRV" 10.10.10.20 "$SG_ON" "$WEB_UD")"
  "$(ensure_instance workload-a-client "$S_A" 10.20.10.10 "$SG_A")"
  "$(ensure_instance workload-b-client "$S_B" 10.21.10.10 "$SG_B")"
  "$(ensure_instance shared-web "$S_SH" 10.30.10.10 "$SG_SH" "$WEB_UD")")
STOPPED=$(q aws ec2 describe-instances --instance-ids "${IDS[@]}" \
  --filters Name=instance-state-name,Values=stopped --query 'Reservations[].Instances[].InstanceId')
# shellcheck disable=SC2086
nz "$STOPPED" && aws ec2 start-instances --instance-ids $STOPPED >/dev/null
log "EC2 running 대기"
aws ec2 wait instance-running --instance-ids "${IDS[@]}"

# 7) Bastion Elastic IP
log "[7/8] Bastion Elastic IP 확인"
EIP=$(eip_alloc bastion-eip)
if ! nz "$EIP"; then
  EIP=$(aws ec2 allocate-address --domain vpc --tag-specifications "$(TAGS elastic-ip bastion-eip)" \
    --query AllocationId --output text)
fi
CUR=$(q aws ec2 describe-addresses --allocation-ids "$EIP" --query 'Addresses[0].InstanceId')
[ "$CUR" = "$I_BASTION" ] || aws ec2 associate-address --instance-id "$I_BASTION" --allocation-id "$EIP" >/dev/null
BASTION_IP=$(aws ec2 describe-addresses --allocation-ids "$EIP" --query 'Addresses[0].PublicIp' --output text)

# 8) SSH 설정 파일
log "[8/8] ssh_config 작성과 변수 파일 갱신"
cat > "$LAB_HOME/ssh_config" <<EOF
Host bastion
  HostName ${BASTION_IP}
Host bind
  HostName 10.10.10.10
Host erp
  HostName 10.10.10.20
Host client-a
  HostName 10.20.10.10
Host client-b
  HostName 10.21.10.10
Host shared-web
  HostName 10.30.10.10
Host bind erp client-a client-b shared-web
  ProxyJump bastion
Host *
  User ubuntu
  IdentityFile ${KEY_FILE}
  IdentitiesOnly yes
  StrictHostKeyChecking accept-new
  ConnectTimeout 8
EOF

"$(dirname "$0")/lab-env-refresh.sh"
log "기본 환경 준비 완료. Bastion 공인 IP: $BASTION_IP"
log "다음: source \"\$LAB_HOME/lab-config.sh\" 후 ssh -F \"\$LAB_SSH_CONFIG\" bastion hostname"
