#!/bin/bash
# 수업 종료 시 실행. 테스트 EC2를 중지하고, 본인 EventBridge 규칙을 비활성화하고, 활성 위협 IP 목록을 끈다.
# 비활성화한 규칙은 lab-state에 기록해 두면 lab-resume.sh가 그대로 되살린다.
#   계정의 GuardDuty 탐지기와 CloudTrail은 공유되므로, 밤사이 다른 교육생의 활동으로 본인 함수가 실행되는 것을 막는 목적이다.
source "$(dirname "$0")/lab-common.sh"
BIN=$(dirname "$0")

# 1) EventBridge 규칙: 먼저 기록하고 끈다(중간에 실패해도 복구 대상이 남는다)
ENABLED=$(my_rules ENABLED)
for rule in $ENABLED; do
  state_add_rule "$rule"
  aws events disable-rule --name "$rule"
  log "규칙 비활성화: $rule"
done

# 2) 6장 위협 IP 목록이 켜져 있으면 끈다(교육장 공인 IP 공유 때문에 다른 교육생 호출도 탐지된다). 복구하지 않는다.
DET=$(q aws guardduty list-detectors --query 'DetectorIds[0]')
if nz "$DET"; then
  TIS=$(q aws guardduty list-threat-intel-sets --detector-id "$DET" --query 'ThreatIntelSetIds')
  for id in $TIS; do
    read -r name status < <(q aws guardduty get-threat-intel-set --detector-id "$DET" --threat-intel-set-id "$id" \
      --query "[Name,Status]")
    if [[ "$name" == "$P-"* && "$status" == ACTIVE ]]; then
      aws guardduty update-threat-intel-set --detector-id "$DET" --threat-intel-set-id "$id" --no-activate
      log "위협 IP 목록 비활성화: $name"
    fi
  done
fi

# 3) 실행 중인 Step Functions 실행 안내(승인 대기는 최대 1시간 뒤 시간 초과로 끝난다)
SMS=$(q aws stepfunctions list-state-machines --query "stateMachines[?starts_with(name,'$P-')].stateMachineArn")
for sm in $SMS; do
  EXS=$(q aws stepfunctions list-executions --state-machine-arn "$sm" --status-filter RUNNING --query 'executions[].executionArn')
  for ex in $EXS; do
    log "주의: 진행 중 실행 $ex — 승인 대기라면 거부(approved=false)로 끝내거나 stop-execution 한다"
  done
done

# 4) 테스트 EC2 중지
RUNNING=$(q aws ec2 describe-instances --filters "Name=tag:Owner,Values=$LAB_OWNER" "Name=tag:Name,Values=$P-*" \
  "Name=instance-state-name,Values=pending,running" --query 'Reservations[].Instances[].InstanceId')
if nz "$RUNNING"; then
  # shellcheck disable=SC2086
  aws ec2 stop-instances --instance-ids $RUNNING >/dev/null
  log "EC2 중지 요청: $RUNNING"
fi
[ -f "$STATE" ] && log "복구 기록(lab-state): $(tr '\n' ' ' < "$STATE")"
"$BIN/lab-status.sh"
