#!/bin/bash
# 계정·리전에 하나뿐인 공유 서비스와 계정 한도를 읽기만 한다(0장 5절). 아무것도 바꾸지 않는다.
# 대표 교육생이 수업 시작 전에 실행해 활성화가 필요한 항목을 확인하고, 나머지 교육생은 진행 전에 확인한다.
source "$(dirname "$0")/lab-common.sh"
line() { printf '%-34s %s\n' "$1" "$2"; }
# 권한이 없거나 서비스가 꺼져 있어도 멈추지 않고 '조회 불가'로 표시한다(이 스크립트는 상태 표시만 한다)
try() { local v; if v=$("$@" --output text 2>/dev/null); then [ "$v" = "None" ] && v=""; printf '%s' "$v"; else printf '조회 불가'; fi; }
admin_of() {   # 관리자 계정 연결 여부: 연결되어 있으면 일부 설정(위협 IP 목록 등)을 이 계정에서 바꿀 수 없다
  local v; v=$(try "$@")
  case "$v" in "") printf '없음(단독 계정)' ;; "조회 불가") printf '조회 불가' ;; *) printf '있음(%s) → 강사에게 알린다' "$v" ;; esac
}

echo "== 공유 서비스 =="
DET=$(q aws guardduty list-detectors --query 'DetectorIds[0]')
if nz "$DET"; then
  line "GuardDuty(3장)" "$(q aws guardduty get-detector --detector-id "$DET" --query Status) / $DET"
  line "  관리자 계정 연결" "$(admin_of aws guardduty get-administrator-account --detector-id "$DET" --query Administrator.AccountId)"
else
  line "GuardDuty(3장)" "미활성 → 대표 교육생이 3장 실습 A로 활성화"
fi

if aws securityhub describe-hub --query HubArn --output text >/dev/null 2>&1; then
  STD=$(q aws securityhub get-enabled-standards --query 'StandardsSubscriptions[].[StandardsArn,StandardsStatus]' \
    | awk -F/ '{print $(NF-2)"/"$NF}' | tr '\n' ' ')
  line "Security Hub CSPM(4장)" "활성 / 표준: ${STD:-없음}"
  line "  관리자 계정 연결" "$(admin_of aws securityhub get-administrator-account --query Administrator.AccountId)"
else
  line "Security Hub CSPM(4장)" "미활성 → 대표 교육생이 4장 실습 A로 활성화"
fi

REC=$(q aws configservice describe-configuration-recorder-status \
  --query 'ConfigurationRecordersStatus[].[name,recording]')
line "Config 기록기(2장)" "${REC:-없음 → 대표 교육생이 2장 6절 기준으로 생성}"

if aws macie2 get-macie-session >/dev/null 2>&1; then
  line "Macie(16장, 심화)" "활성 / 관리자 계정 연결: $(admin_of aws macie2 get-administrator-account --query administrator.accountId)"
else
  line "Macie(16장, 심화)" "미활성(16장을 진행할 때만 대표 교육생이 활성화)"
fi

echo "== CloudTrail =="
# 이 리전에 적용되는 모든 Trail(다른 리전에서 만든 멀티 리전 Trail 포함)이 리전당 5개 한도에 들어간다
TRAILS=$(q aws cloudtrail describe-trails --include-shadow-trails --query 'length(trailList)')
line "Trail 수(리전당 5개, 증설 불가)" "${TRAILS:-0}개"
SHARED=$(q aws cloudtrail describe-trails --trail-name-list "$LAB_SHARED_TRAIL" --query 'trailList[0].Name')
if nz "$SHARED"; then
  LOGGING=$(q aws cloudtrail get-trail-status --name "$LAB_SHARED_TRAIL" --query IsLogging)
  CWL=$(q aws cloudtrail describe-trails --trail-name-list "$LAB_SHARED_TRAIL" --query 'trailList[0].CloudWatchLogsLogGroupArn')
  line "공용 Trail $LAB_SHARED_TRAIL" "기록 중: $LOGGING / CloudWatch Logs 전달(6장): $([ -n "$CWL" ] && echo 설정됨 || echo 미설정)"
else
  line "공용 Trail $LAB_SHARED_TRAIL" "없음 → 대표 교육생이 2장 실습 B로 생성"
  if [ "${TRAILS:-0}" -ge 5 ]; then log "주의: Trail이 이미 5개라 공용 Trail을 만들 수 없다. 강사에게 알린다"; fi
fi
MINE=$(q aws cloudtrail describe-trails --query "trailList[?starts_with(Name,'$P-')].Name")
if nz "$MINE"; then line "개인 Trail(이전 판)" "$MINE → 공용 Trail이 있으면 삭제를 검토한다"; fi

echo "== 계정 한도 =="
VCPU=$(try aws service-quotas get-service-quota --service-code ec2 --quota-code L-1216C47A --query Quota.Value)
RUN=$(try aws ec2 describe-instances --filters Name=instance-state-name,Values=pending,running \
  --query 'length(Reservations[].Instances[])')
line "EC2 표준 vCPU 할당량" "${VCPU:-조회 불가} / 실행 중 인스턴스 ${RUN:-0}대(테스트 EC2는 1대당 2 vCPU)"
line "VPC 수" "$(try aws ec2 describe-vpcs --query 'length(Vpcs)')개"

S3PAB=$(aws s3control get-public-access-block --account-id "$ACCOUNT" \
  --query 'PublicAccessBlockConfiguration' --output text 2>/dev/null || echo "설정 없음")
line "S3 계정 공개 차단(1장)" "$S3PAB (조회만, 변경하지 않음)"
