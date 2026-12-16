#!/bin/bash
# 계정·리전에 하나뿐인 공유 서비스와 계정 한도를 읽기만 한다(0장 5절). 아무것도 바꾸지 않는다.
# 대표 교육생이 수업 시작 전에 실행해 활성화가 필요한 항목을 확인하고, 나머지 교육생은 진행 전에 확인한다.
# 상태는 활성·미활성·일시 중지·조회 권한 없음·조회 오류로 구분한다. 조회 실패를 '미활성'이나 '없음'으로 바꾸지 않는다.
source "$(dirname "$0")/lab-common.sh"
line() { printf '%-34s %s\n' "$1" "$2"; }
PROBLEMS=0
problem() { PROBLEMS=$((PROBLEMS + 1)); }
admin_line() {   # 관리자 계정 연결 여부: 연결되어 있으면 일부 설정(위협 IP 목록 등)을 이 계정에서 바꿀 수 없다
  call "$@"
  if [ -n "$ERR" ]; then line "  관리자 계정 연결" "$ERR"; problem
  elif [ -z "$OUT" ]; then line "  관리자 계정 연결" "없음(단독 계정)"
  else line "  관리자 계정 연결" "있음($OUT) → 강사에게 알린다"; fi
}

echo "== 공유 서비스 =="
call aws guardduty list-detectors --query 'DetectorIds[0]'
if [ -n "$ERR" ]; then
  line "GuardDuty(3장)" "$ERR"; problem
elif [ -z "$OUT" ]; then
  line "GuardDuty(3장)" "미활성 → 대표 교육생이 3장 실습 A로 활성화"
else
  DET=$OUT
  call aws guardduty get-detector --detector-id "$DET" --query Status
  case "${ERR:-$OUT}" in
    ENABLED) line "GuardDuty(3장)" "활성 / $DET" ;;
    DISABLED) line "GuardDuty(3장)" "일시 중지(DISABLED) / $DET → 대표 교육생이 확인" ;;
    *) line "GuardDuty(3장)" "${ERR:-$OUT} / $DET"; problem ;;
  esac
  admin_line aws guardduty get-administrator-account --detector-id "$DET" --query Administrator.AccountId
fi

call aws securityhub describe-hub --query HubArn
if [ -z "$ERR" ]; then
  call aws securityhub get-enabled-standards --query 'StandardsSubscriptions[].[StandardsArn,StandardsStatus]'
  if [ -n "$ERR" ]; then STD="표준 $ERR"; problem
  else STD="표준: $(awk -F/ 'NF{print $(NF-2)"/"$NF}' <<< "$OUT" | tr '\n' ' ')"; fi
  line "Security Hub CSPM(4장)" "활성 / ${STD}"
  admin_line aws securityhub get-administrator-account --query Administrator.AccountId
elif [ "$ERR" = "미활성" ]; then
  line "Security Hub CSPM(4장)" "미활성 → 대표 교육생이 4장 실습 A로 활성화"
else
  line "Security Hub CSPM(4장)" "$ERR"; problem
fi

call aws configservice describe-configuration-recorder-status --query 'ConfigurationRecordersStatus[].[name,recording]'
if [ -n "$ERR" ]; then line "Config 기록기(2장)" "$ERR"; problem
elif [ -z "$OUT" ]; then line "Config 기록기(2장)" "없음 → 대표 교육생이 2장 6절 기준으로 생성"
else line "Config 기록기(2장)" "$(tr '\t\n' '  ' <<< "$OUT")"; fi

call aws macie2 get-macie-session --query status
case "${ERR:-$OUT}" in
  ENABLED) line "Macie" "활성"; admin_line aws macie2 get-administrator-account --query administrator.accountId ;;
  PAUSED)  line "Macie" "일시 중지(PAUSED)" ;;
  미활성)  line "Macie" "미활성" ;;
  *)       line "Macie" "${ERR:-$OUT}"; problem ;;
esac

echo "== CloudTrail =="
# 이 리전에 적용되는 모든 Trail(다른 리전에서 만든 멀티 리전 Trail 포함)이 리전당 5개 한도에 들어간다
call aws cloudtrail describe-trails --include-shadow-trails --query 'length(trailList)'
if [ -n "$ERR" ]; then TRAILS=""; line "Trail 수(리전당 5개, 증설 불가)" "$ERR"; problem
else TRAILS=${OUT:-0}; line "Trail 수(리전당 5개, 증설 불가)" "${TRAILS}개"; fi
call aws cloudtrail describe-trails --trail-name-list "$LAB_SHARED_TRAIL" --query 'trailList[0].Name'
if [ -n "$ERR" ]; then
  line "공용 Trail $LAB_SHARED_TRAIL" "$ERR"; problem
elif [ -n "$OUT" ]; then
  call aws cloudtrail get-trail-status --name "$LAB_SHARED_TRAIL" --query IsLogging
  LOGGING=${ERR:-$OUT}
  call aws cloudtrail describe-trails --trail-name-list "$LAB_SHARED_TRAIL" --query 'trailList[0].CloudWatchLogsLogGroupArn'
  if [ -n "$ERR" ]; then CWL="$ERR"; elif [ -n "$OUT" ]; then CWL="설정됨"; else CWL="미설정"; fi
  line "공용 Trail $LAB_SHARED_TRAIL" "기록 중: $LOGGING / CloudWatch Logs 전달(6장): $CWL"
else
  line "공용 Trail $LAB_SHARED_TRAIL" "없음 → 대표 교육생이 2장 실습 B로 생성"
  if [ "${TRAILS:-0}" -ge 5 ] 2>/dev/null; then log "주의: Trail이 이미 5개라 공용 Trail을 만들 수 없다. 강사에게 알린다"; fi
fi
call aws cloudtrail describe-trails --query "trailList[?starts_with(Name,'$P-')].Name"
if [ -n "$ERR" ]; then line "개인 Trail(이전 판)" "$ERR"; problem
elif [ -n "$OUT" ]; then line "개인 Trail(이전 판)" "$OUT → 공용 Trail이 있으면 삭제를 검토한다"; fi

echo "== 계정 한도 =="
call aws service-quotas get-service-quota --service-code ec2 --quota-code L-1216C47A --query Quota.Value
VCPU=${ERR:-$OUT}
call aws ec2 describe-instances --filters Name=instance-state-name,Values=pending,running --query 'length(Reservations[].Instances[])'
RUN=${ERR:-${OUT:-0}대}
line "EC2 표준 vCPU 할당량" "${VCPU:-값 없음} / 실행 중 인스턴스 ${RUN}(테스트 EC2는 1대당 2 vCPU)"
call aws ec2 describe-vpcs --query 'length(Vpcs)'
line "VPC 수" "${ERR:-${OUT}개}"

call aws s3control get-public-access-block --account-id "$ACCOUNT" --query 'PublicAccessBlockConfiguration'
case "$ERR" in
  "") line "S3 계정 공개 차단(1장)" "$(tr '\t\n' '  ' <<< "$OUT")(조회만, 변경하지 않음)" ;;
  "설정 없음") line "S3 계정 공개 차단(1장)" "설정 없음(조회만, 변경하지 않음)" ;;
  *) line "S3 계정 공개 차단(1장)" "$ERR"; problem ;;
esac

if [ "$PROBLEMS" -gt 0 ]; then
  log "확인하지 못한 항목이 ${PROBLEMS}건 있다. '조회 권한 없음'·'조회 오류'는 활성·미활성 여부를 알 수 없다는 뜻이다. 강사에게 알린다"
fi
