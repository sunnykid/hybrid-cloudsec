#!/bin/bash
# 수업 시작 시 실행. 테스트 EC2를 시작하고, 허용 IP를 갱신하고, lab-pause.sh가 끈 EventBridge 규칙을 다시 켠다.
#   ./lab-resume.sh          EC2 시작 + 규칙 복구
#   ./lab-resume.sh --ec2    EC2만 시작(규칙은 꺼진 채로 둔다)
# 규칙 복구 기록(lab-state)은 규칙이 실제로 없을 때(ResourceNotFoundException)나 다시 켠 뒤에만 지운다.
# 권한 오류 등 다른 이유로 조회가 실패하면 기록을 남겨 두어 다음 실행에서 다시 시도한다.
source "$(dirname "$0")/lab-common.sh"
BIN=$(dirname "$0")
MODE=all
[ "${1:-}" = "--ec2" ] && MODE=ec2

start_ec2() {
  local stopped
  stopped=$(q aws ec2 describe-instances --filters "Name=tag:Owner,Values=$LAB_OWNER" "Name=tag:Name,Values=$P-*" \
    "Name=instance-state-name,Values=stopped,stopping" --query 'Reservations[].Instances[].InstanceId')
  if nz "$stopped"; then
    # shellcheck disable=SC2086
    aws ec2 wait instance-stopped --instance-ids $stopped
    # shellcheck disable=SC2086
    aws ec2 start-instances --instance-ids $stopped >/dev/null
    # shellcheck disable=SC2086
    aws ec2 wait instance-running --instance-ids $stopped
    log "EC2 시작: $stopped"
  fi
}

resume_rules() {
  local rules rule err rc=0
  rules=$(state_rules)
  for rule in $rules; do
    if err=$(aws events describe-rule --name "$rule" 2>&1 >/dev/null); then
      if aws events enable-rule --name "$rule"; then
        log "규칙 활성화: $rule"
        state_done_rule "$rule"
      else
        log "규칙 활성화 실패: $rule(복구 기록 유지)"; rc=1
      fi
    elif grep -q ResourceNotFoundException <<< "$err"; then
      log "규칙 없음(이미 삭제됨): $rule — 복구 기록에서 뺀다"
      state_done_rule "$rule"
    else
      log "규칙 조회 실패: $rule — $(aws_error_kind <<< "$err"). 복구 기록을 유지한다"; rc=1
    fi
  done
  return "$rc"
}

run "테스트 EC2 시작" start_ec2
run "SSH 허용 IP 갱신(myip-sg.sh)" "$BIN/myip-sg.sh"
if [ "$MODE" = all ]; then run "EventBridge 규칙 복구" resume_rules; fi
run "환경 변수 갱신(lab-env-refresh.sh)" "$BIN/lab-env-refresh.sh"
finish
log "준비 완료. 현재 셸에 반영: source ~/labs/secops/lab-config.sh"
