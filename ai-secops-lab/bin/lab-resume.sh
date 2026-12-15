#!/bin/bash
# 수업 시작 시 실행. 테스트 EC2를 시작하고, 허용 IP를 갱신하고, lab-pause.sh가 끈 EventBridge 규칙을 다시 켠다.
#   ./lab-resume.sh          EC2 시작 + 규칙 복구
#   ./lab-resume.sh --ec2    EC2만 시작(규칙은 꺼진 채로 둔다)
source "$(dirname "$0")/lab-common.sh"
BIN=$(dirname "$0")
MODE=all
[ "${1:-}" = "--ec2" ] && MODE=ec2

STOPPED=$(q aws ec2 describe-instances --filters "Name=tag:Owner,Values=$LAB_OWNER" "Name=tag:Name,Values=$P-*" \
  "Name=instance-state-name,Values=stopped,stopping" --query 'Reservations[].Instances[].InstanceId')
if nz "$STOPPED"; then
  # shellcheck disable=SC2086
  aws ec2 wait instance-stopped --instance-ids $STOPPED
  # shellcheck disable=SC2086
  aws ec2 start-instances --instance-ids $STOPPED >/dev/null
  # shellcheck disable=SC2086
  aws ec2 wait instance-running --instance-ids $STOPPED
  log "EC2 시작: $STOPPED"
fi
"$BIN/myip-sg.sh"

if [ "$MODE" = all ]; then
  RULES=$(state_rules)
  for rule in $RULES; do
    if aws events describe-rule --name "$rule" >/dev/null 2>&1; then
      aws events enable-rule --name "$rule"
      log "규칙 활성화: $rule"
    else
      log "규칙 없음(이미 삭제됨): $rule"
    fi
    state_done_rule "$rule"
  done
fi
"$BIN/lab-env-refresh.sh"
log "준비 완료. 현재 셸에 반영: source ~/labs/secops/lab-config.sh"
