# lab-common.sh — 모든 스크립트가 맨 앞에서 불러오는 공통 함수(직접 실행하지 않는다)
# shellcheck shell=bash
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
# shellcheck disable=SC2034  # 이 파일을 불러오는 스크립트가 사용한다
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
#   DeleteObjects는 HTTP 200이어도 일부 객체 실패를 Errors로 돌려줄 수 있으므로 확인하고, 반복 횟수를 제한한다.
empty_bucket() {
  local b=$1 batch out errs n=0
  [[ "$b" == "$P-"* ]] || die "본인 접두어가 아닌 버킷은 비우지 않는다: $b"
  while :; do
    batch=$(aws s3api list-object-versions --bucket "$b" --max-items 500 --output json \
      | jq -c '{Objects: ([.Versions[]?, .DeleteMarkers[]?] | map({Key, VersionId})), Quiet: true}')
    [ "$(jq '.Objects|length' <<< "$batch")" = 0 ] && return 0
    n=$((n + 1))
    [ "$n" -le 50 ] || die "버킷 $b: 50회 반복해도 비워지지 않는다. 객체 잠금·버킷 정책을 확인한다"
    out=$(aws s3api delete-objects --bucket "$b" --delete "$batch" --output json)
    errs=""
    if [ -n "$out" ]; then
      errs=$(jq -r '(.Errors // [])[] | "  \(.Key) \(.Code) \(.Message)"' <<< "$out")
    fi
    if [ -n "$errs" ]; then
      printf '%s\n' "$errs" >&2
      die "버킷 $b: 일부 객체를 지우지 못했다(위 목록 확인)"
    fi
  done
}

# 실패를 모아 두고 다음 작업을 계속하는 정리용 도구(lab-pause·lab-destroy·lab-status·lab-resume)
FAILED=()
# run 설명 명령... : 명령을 하위 셸에서 set -e로 실행한다. 실패하면 목록에 남기고 계속 진행한다.
run() {
  local d=$1 rc; shift
  set +e
  ( set -e; "$@" )
  rc=$?
  set -e
  if [ "$rc" -ne 0 ]; then FAILED+=("$d"); log "실패: $d(exit=$rc). 다음 작업을 계속한다"; fi
  return 0
}
# finish : 실패 목록을 출력하고, 하나라도 있으면 종료 코드 1로 끝낸다
finish() {
  if [ "${#FAILED[@]}" -gt 0 ]; then
    log "처리하지 못한 작업 ${#FAILED[@]}건(완료로 판단하지 않는다):"
    printf '  - %s\n' "${FAILED[@]}" >&2
    exit 1
  fi
}
# aws_error_kind : 표준 입력의 AWS CLI 오류 메시지를 분류한다
aws_error_kind() {
  local m; m=$(cat)
  case "$m" in
    *"not subscribed"*|*"is not enabled"*|*"not enabled for"*) echo "미활성" ;;
    *NoSuchPublicAccessBlockConfiguration*) echo "설정 없음" ;;
    *ResourceNotFoundException*|*NotFound*) echo "없음" ;;
    *AccessDenied*|*UnauthorizedOperation*|*"not authorized"*|*AuthorizationError*|*Forbidden*) echo "조회 권한 없음" ;;
    *) printf '조회 오류(%s)' "$(printf '%s' "$m" | tr '\n' ' ' | sed 's/^ *//' | cut -c1-70)" ;;
  esac
}
# call 명령... : 결과를 OUT, 오류 분류를 ERR(성공이면 빈 값)에 담는다. $( )로 감싸지 않고 그대로 호출한다.
call() {
  local e rc
  e=$(mktemp)
  set +e
  OUT=$("$@" --output text 2>"$e")
  rc=$?
  set -e
  if [ "$rc" -eq 0 ]; then
    [ "$OUT" = "None" ] && OUT=""
    ERR=""
  else
    OUT=""
    # shellcheck disable=SC2034  # 호출한 스크립트가 읽는다
    ERR=$(aws_error_kind < "$e")
  fi
  rm -f "$e"
  return 0
}
