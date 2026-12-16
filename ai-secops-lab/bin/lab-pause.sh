#!/bin/bash
# 수업 종료 시 실행. 본인 EventBridge 규칙을 비활성화하고, 테스트 EC2를 중지하고, 활성 위협 IP 목록을 끈다.
# 비활성화한 규칙은 lab-state에 기록해 두면 lab-resume.sh가 그대로 되살린다.
#   계정의 GuardDuty 탐지기와 CloudTrail은 공유되므로, 밤사이 다른 교육생의 활동으로 본인 함수가 실행되는 것을 막는 목적이다.
# 각 작업은 서로 독립적으로 실행한다. 하나가 실패해도 나머지(특히 EC2 중지)는 계속하고, 끝에 실패 목록을 출력한다.
source "$(dirname "$0")/lab-common.sh"
BIN=$(dirname "$0")

pause_rules() {   # 먼저 기록하고 끈다(중간에 실패해도 복구 대상이 남는다)
  local enabled rule
  enabled=$(my_rules ENABLED)
  for rule in $enabled; do
    state_add_rule "$rule"
    aws events disable-rule --name "$rule"
    log "규칙 비활성화: $rule"
  done
}

stop_ec2() {
  local running
  running=$(q aws ec2 describe-instances --filters "Name=tag:Owner,Values=$LAB_OWNER" "Name=tag:Name,Values=$P-*" \
    "Name=instance-state-name,Values=pending,running" --query 'Reservations[].Instances[].InstanceId')
  if nz "$running"; then
    # shellcheck disable=SC2086
    aws ec2 stop-instances --instance-ids $running >/dev/null
    log "EC2 중지 요청: $running"
  fi
}

pause_threat_lists() {   # 6장 위협 IP 목록(교육장 공인 IP 공유 때문에 다른 교육생 호출도 탐지된다). 복구하지 않는다.
  local det tis id ns name status
  det=$(q aws guardduty list-detectors --query 'DetectorIds[0]')
  nz "$det" || return 0
  tis=$(q aws guardduty list-threat-intel-sets --detector-id "$det" --query 'ThreatIntelSetIds')
  for id in $tis; do
    ns=$(q aws guardduty get-threat-intel-set --detector-id "$det" --threat-intel-set-id "$id" --query "[Name,Status]")
    read -r name status <<< "$ns"
    if [[ "$name" == "$P-"* && "$status" == ACTIVE ]]; then
      aws guardduty update-threat-intel-set --detector-id "$det" --threat-intel-set-id "$id" --no-activate
      log "위협 IP 목록 비활성화: $name"
    fi
  done
}

notice_executions() {   # 승인 대기는 최대 1시간 뒤 시간 초과로 끝난다
  local sms sm exs ex
  sms=$(q aws stepfunctions list-state-machines --query "stateMachines[?starts_with(name,'$P-')].stateMachineArn")
  for sm in $sms; do
    exs=$(q aws stepfunctions list-executions --state-machine-arn "$sm" --status-filter RUNNING --query 'executions[].executionArn')
    for ex in $exs; do
      log "주의: 진행 중 실행 $ex — 승인 대기라면 거부(approved=false)로 끝내거나 stop-execution 한다"
    done
  done
}

run "EventBridge 규칙 비활성화" pause_rules
run "테스트 EC2 중지" stop_ec2
run "GuardDuty 위협 IP 목록 비활성화" pause_threat_lists
run "진행 중 Step Functions 실행 확인" notice_executions
if [ -f "$STATE" ]; then log "복구 기록(lab-state): $(tr '\n' ' ' < "$STATE")"; fi
run "상태 확인(lab-status.sh)" "$BIN/lab-status.sh"
finish
