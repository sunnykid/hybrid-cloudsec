# lab-common.sh — 모든 스크립트가 맨 앞에서 불러오는 공통 함수(직접 실행하지 않는다)
set -euo pipefail
shopt -s inherit_errexit  # $(함수) 안에서도 -e를 유지한다(Bash 4.4 이상).
: "${LAB_PREFIX:?먼저 source ~/labs/secops/lab-config.sh 를 실행한다}"
: "${LAB_OWNER:?}" "${LAB_REGION:?}" "${LAB_PROFILE:?}" "${LAB_HOME:?}"
# 계정 공용 리소스 이름(이전 판 lab-config.sh에 없으면 기본값을 쓴다)
export LAB_SHARED_TRAIL="${LAB_SHARED_TRAIL:-secops-trail}" LAB_CT_LOG_GROUP="${LAB_CT_LOG_GROUP:-aws-cloudtrail-logs-secops}"
case "$LAB_PREFIX" in
  "$LAB_OWNER"-secops) ;;
  *) printf '오류: LAB_PREFIX는 <이니셜>-secops 형식이어야 한다(현재: %s)\n' "$LAB_PREFIX" >&2; exit 1 ;;
esac
export AWS_PROFILE="$LAB_PROFILE" AWS_REGION="$LAB_REGION" AWS_DEFAULT_REGION="$LAB_REGION" AWS_PAGER=""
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
ACCOUNT=$(aws sts get-caller-identity --query Account --output text)

vpc_id()    { q aws ec2 describe-vpcs --filters "Name=tag:Name,Values=$P-$1" "Name=tag:Owner,Values=$LAB_OWNER" --query 'Vpcs[0].VpcId'; }
subnet_id() { q aws ec2 describe-subnets --filters "Name=tag:Name,Values=$P-$1" --query 'Subnets[0].SubnetId'; }
rt_id()     { q aws ec2 describe-route-tables --filters "Name=tag:Name,Values=$P-$1" --query 'RouteTables[0].RouteTableId'; }
igw_id()    { q aws ec2 describe-internet-gateways --filters "Name=tag:Name,Values=$P-$1" --query 'InternetGateways[0].InternetGatewayId'; }
sg_id()     { q aws ec2 describe-security-groups --filters "Name=group-name,Values=$P-$1" --query 'SecurityGroups[0].GroupId'; }
inst_id()   { q aws ec2 describe-instances --filters "Name=tag:Name,Values=$P-$1" "Name=tag:Owner,Values=$LAB_OWNER" \
                "Name=instance-state-name,Values=pending,running,stopping,stopped" \
                --query 'Reservations[0].Instances[0].InstanceId'; }
bucket_name() { q aws s3api list-buckets --query "Buckets[?starts_with(Name,'$P-$1-')].Name|[0]"; }
role_exists() { aws iam get-role --role-name "$1" >/dev/null 2>&1; }

# 상태 파일: lab-pause.sh가 비활성화한 EventBridge 규칙 이름을 한 줄에 하나씩 기록한다.
STATE="$LAB_HOME/lab-state"
state_add_rule() {
  touch "$STATE"; chmod 600 "$STATE"
  grep -qxF "rule=$1" "$STATE" || printf 'rule=%s\n' "$1" >> "$STATE"
}
state_rules() {
  [ -f "$STATE" ] || return 0
  local line
  while IFS= read -r line || [ -n "$line" ]; do
    case "$line" in
      "rule=$P-"*) printf '%s\n' "${line#rule=}" ;;
      "") ;;
      *) die "알 수 없는 복구 기록: $line. lab-state를 확인한다" ;;
    esac
  done < "$STATE"
}
state_done_rule() {
  [ -f "$STATE" ] || return 0
  local tmp; tmp=$(mktemp "$LAB_HOME/.lab-state.XXXXXX")
  grep -vxF "rule=$1" "$STATE" > "$tmp" || true
  mv -f "$tmp" "$STATE"; chmod 600 "$STATE"
  [ -s "$STATE" ] || rm -f "$STATE"
}

# my_rules [상태] : 본인 접두어 EventBridge 규칙 이름(default 버스)
my_rules() {
  local state=${1:-}
  if [ -n "$state" ]; then
    q aws events list-rules --name-prefix "$P-" --query "Rules[?State=='$state'].Name"
  else
    q aws events list-rules --name-prefix "$P-" --query 'Rules[].Name'
  fi
}
# empty_bucket 버킷 : 모든 객체·버전·삭제 표식을 지운다(본인 접두어 버킷만)
empty_bucket() {
  local b=$1 batch
  [[ "$b" == "$P-"* ]] || die "본인 접두어가 아닌 버킷은 비우지 않는다: $b"
  while :; do
    batch=$(aws s3api list-object-versions --bucket "$b" --max-items 500 --output json \
      | jq -c '{Objects: ([.Versions[]?, .DeleteMarkers[]?] | map({Key, VersionId})), Quiet: true}')
    [ "$(jq '.Objects|length' <<< "$batch")" = 0 ] && break
    aws s3api delete-objects --bucket "$b" --delete "$batch" >/dev/null
  done
}
