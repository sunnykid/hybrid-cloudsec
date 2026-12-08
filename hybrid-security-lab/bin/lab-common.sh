# lab-common.sh — 모든 스크립트가 맨 앞에서 불러오는 공통 함수(직접 실행하지 않는다)
set -euo pipefail
shopt -s inherit_errexit  # $(함수) 안에서도 -e를 유지한다(Bash 4.4 이상).
: "${LAB_PREFIX:?먼저 source ~/labs/hybrid/lab-config.sh 를 실행한다}"
: "${LAB_OWNER:?}" "${LAB_REGION:?}" "${LAB_PROFILE:?}" "${LAB_HOME:?}"
export AWS_PROFILE="$LAB_PROFILE" AWS_REGION="$LAB_REGION" AWS_PAGER=""
P="$LAB_PREFIX"
# shellcheck source=/dev/null
source "$LAB_HOME/lab-functions.sh"

log() { printf '[%s] %s\n' "$(date +%H:%M:%S)" "$*" >&2; }
die() { printf '오류: %s\n' "$*" >&2; exit 1; }
nz()  { [ -n "${1:-}" ] && [ "$1" != "None" ]; }
# q: 성공한 조회의 None만 빈 문자열로 바꾼다. 오류는 숨기지 않고 실패 코드로 반환한다.
# 호출 결과는 먼저 변수에 대입한다. if nz "$(q ...)"처럼 감싸면 실패 코드가 사라질 수 있다.
q() {
  local v rc
  if v=$("$@" --output text); then
    [ "$v" = "None" ] && v=""
    printf '%s' "$v"
  else
    rc=$?
    log "조회 실패(exit=$rc): 리소스 없음으로 판단하지 않는다. 인증·권한·리전·통신을 확인한다."
    return "$rc"
  fi
}
# TAGS 리소스유형 이름 → Name·Owner 태그 지정 문자열
TAGS() { printf 'ResourceType=%s,Tags=[{Key=Name,Value=%s},{Key=Owner,Value=%s}]' "$1" "$P-$2" "$LAB_OWNER"; }

aws sts get-caller-identity --query Arn --output text >/dev/null 2>&1 \
  || die "AWS 인증이 없다. aws login --profile $LAB_PROFILE 을 먼저 실행한다"

vpc_id()    { q aws ec2 describe-vpcs --filters "Name=tag:Name,Values=$P-$1" --query 'Vpcs[0].VpcId'; }
subnet_id() { q aws ec2 describe-subnets --filters "Name=tag:Name,Values=$P-$1" --query 'Subnets[0].SubnetId'; }
rt_id()     { q aws ec2 describe-route-tables --filters "Name=tag:Name,Values=$P-$1" --query 'RouteTables[0].RouteTableId'; }
igw_id()    { q aws ec2 describe-internet-gateways --filters "Name=tag:Name,Values=$P-$1" --query 'InternetGateways[0].InternetGatewayId'; }
sg_id()     { q aws ec2 describe-security-groups --filters "Name=group-name,Values=$P-$1" --query 'SecurityGroups[0].GroupId'; }
inst_id()   { q aws ec2 describe-instances --filters "Name=tag:Name,Values=$P-$1" \
                "Name=instance-state-name,Values=pending,running,stopping,stopped" \
                --query 'Reservations[0].Instances[0].InstanceId'; }
# 같은 이름의 EIP가 둘 이상이면 어느 것을 쓸지 모호하므로 멈춘다.
eip_alloc() {
  local ids n
  ids=$(q aws ec2 describe-addresses --filters "Name=tag:Name,Values=$P-$1" --query 'Addresses[].AllocationId') || return
  n=$(wc -w <<< "$ids")
  (( n <= 1 )) || die "이름이 $P-$1 인 Elastic IP가 ${n}개다($ids). 인스턴스에 연결되지 않은 것을 반환(release-address)한 뒤 다시 실행한다"
  printf '%s' "$ids"
}
nat_id()    { q aws ec2 describe-nat-gateways --filter "Name=tag:Name,Values=$P-$1" "Name=state,Values=pending,available" \
                --query 'NatGateways[0].NatGatewayId'; }
tgw_id()    { q aws ec2 describe-transit-gateways --filters "Name=tag:Name,Values=$P-tgw" \
                "Name=state,Values=pending,available,modifying" --query 'TransitGateways[0].TransitGatewayId'; }
tgw_rt_id() { q aws ec2 describe-transit-gateway-route-tables --filters "Name=tag:Name,Values=$P-$1-tgw-rt" \
                "Name=state,Values=pending,available" --query 'TransitGatewayRouteTables[0].TransitGatewayRouteTableId'; }
tgw_att_id() { q aws ec2 describe-transit-gateway-vpc-attachments --filters "Name=tag:Name,Values=$P-$1-attach" \
                "Name=state,Values=pendingAcceptance,pending,available,modifying" \
                --query 'TransitGatewayVpcAttachments[0].TransitGatewayAttachmentId'; }
# 0=존재, 1=ResourceNotFoundException. 다른 오류는 호출한 스크립트 자체를 중단한다.
nfw_exists() {
  local err rc
  if err=$(aws network-firewall describe-firewall --firewall-name "$P-network-firewall" 2>&1 >/dev/null); then
    return 0
  else
    rc=$?
    if [[ "$err" == *"(ResourceNotFoundException)"* ]]; then return 1; fi
    printf '%s\n' "$err" >&2
    log "방화벽 조회 실패(exit=$rc). 삭제 완료나 리소스 없음으로 판단하지 않는다."
    exit "$rc"
  fi
}

# lab-state는 실행할 코드가 아니라 복구할 항목 목록이다. source하지 않고 허용된 값만 읽는다.
state_load() {
  STATE="$LAB_HOME/lab-state"
  declare -gA REC=()
  local line key value
  [ -f "$STATE" ] || return 0
  while IFS= read -r line || [ -n "$line" ]; do
    [ -n "$line" ] || continue
    case "$line" in
      nfw=1|resolver=1|egress=1|tgw=base|tgw=egress) ;;
      *) die "알 수 없는 복구 기록: $line. lab-state를 확인한다" ;;
    esac
    key=${line%%=*}; value=${line#*=}
    # 중복된 옛 기록에서도 egress 모드를 base로 낮추지 않는다.
    if [ "$key" = tgw ] && [ "${REC[tgw]:-}" = egress ]; then continue; fi
    REC[$key]=$value
  done < "$STATE"
}
state_save() {
  local tmp key
  tmp=$(mktemp "$LAB_HOME/.lab-state.XXXXXX") || die "상태 임시 파일 생성 실패"
  if ! {
    for key in tgw egress resolver nfw; do
      if [ -n "${REC[$key]:-}" ]; then printf '%s=%s\n' "$key" "${REC[$key]}"; fi
    done
  } > "$tmp"; then
    rm -f "$tmp"; die "상태 기록 실패. 기존 lab-state를 보존한다"
  fi
  chmod 600 "$tmp" || { rm -f "$tmp"; die "상태 파일 권한 설정 실패"; }
  mv -f "$tmp" "$STATE" || { rm -f "$tmp"; die "상태 파일 교체 실패"; }
}
state_add() {
  local key=$1 value=$2
  if [ "$key" = tgw ] && [ "${REC[tgw]:-}" = egress ]; then value=egress; fi
  REC[$key]=$value
  state_save  # 삭제 요청 전에 기록한다. 이후 실패해도 복구 의도는 남는다.
}
state_done() {
  unset 'REC[$1]'
  state_save  # 해당 up 스크립트가 성공한 뒤에만 호출한다.
}

# set_route 라우팅테이블 목적지 --대상옵션 대상ID : 경로가 있으면 대상을 바꾸고 없으면 만든다
set_route() {
  aws ec2 replace-route --route-table-id "$1" --destination-cidr-block "$2" "$3" "$4" >/dev/null 2>&1 \
  || aws ec2 create-route --route-table-id "$1" --destination-cidr-block "$2" "$3" "$4" >/dev/null
}
# route_target 라우팅테이블 목적지 : 현재 대상 ID(없으면 빈 값)
route_target() {
  q aws ec2 describe-route-tables --route-table-ids "$1" \
    --query "RouteTables[0].Routes[?DestinationCidrBlock=='$2'].[TransitGatewayId||NatGatewayId||GatewayId||VpcEndpointId]|[0]"
}

# write_ssh_config Bastion공인IP : Bastion 경유 SSH 설정 파일을 쓴다(lab-base-up.sh, lab-env-refresh.sh)
write_ssh_config() {
  local ip=$1 tmp
  [[ "$ip" =~ ^[0-9]+(\.[0-9]+){3}$ ]] || die "Bastion 공인 IP가 올바르지 않다: ${ip:-<empty>}"
  tmp=$(mktemp "$LAB_HOME/.ssh_config.XXXXXX") || die "ssh_config 임시 파일 생성 실패"
  cat > "$tmp" <<EOF
Host bastion
  HostName ${ip}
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
  IdentityFile ${LAB_HOME}/${P}-key.pem
  IdentitiesOnly yes
  StrictHostKeyChecking accept-new
  ConnectTimeout 8
EOF
  chmod 600 "$tmp" && mv -f "$tmp" "$LAB_HOME/ssh_config" || { rm -f "$tmp"; die "ssh_config 교체 실패"; }
}
# ssh_config_bastion_ip : 현재 ssh_config에 적힌 Bastion 주소(파일이 없으면 빈 값)
ssh_config_bastion_ip() {
  [ -f "$LAB_HOME/ssh_config" ] || return 0
  awk '$1=="Host"{h=$2} h=="bastion" && $1=="HostName"{print $2; exit}' "$LAB_HOME/ssh_config"
}
