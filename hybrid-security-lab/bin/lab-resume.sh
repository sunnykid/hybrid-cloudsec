#!/bin/bash
# 수업 시작 시 실행. EC2를 시작하고 lab-pause.sh가 지운 리소스를 같은 단계로 되살린다.
#   ./lab-resume.sh          lab-state 파일대로 복구
#   ./lab-resume.sh --ec2    EC2 6대만 시작(TGW 등 비용 리소스는 복구하지 않음)
#   ./lab-resume.sh --ec2 erp shared-web   지정한 EC2만 시작
#     이름: bastion, bind, erp, client-a, client-b, shared-web
source "$(dirname "$0")/lab-common.sh"
BIN=$(dirname "$0"); STATE="$LAB_HOME/lab-state"
MODE=all
if [ "${1:-}" = "--ec2" ]; then MODE=ec2; shift; fi
FILTER="$P-onprem-*,$P-workload-*,$P-shared-*"
if [ "$MODE" = ec2 ] && [ $# -gt 0 ]; then
  FILTER=""
  for n in "$@"; do
    case "$n" in
      bastion|bind|erp) t="onprem-$n" ;;
      client-a) t=workload-a-client ;;
      client-b) t=workload-b-client ;;
      shared-web) t=shared-web ;;
      *) die "알 수 없는 EC2 이름: $n (bastion, bind, erp, client-a, client-b, shared-web)" ;;
    esac
    FILTER="${FILTER:+$FILTER,}$P-$t"
  done
fi
STOPPED=$(q aws ec2 describe-instances --filters "Name=tag:Name,Values=$FILTER" \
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
"$BIN/bastion-myip.sh"
if [ "$MODE" = all ] && [ -f "$STATE" ]; then
  state_load
  if [ -n "${REC[tgw]:-}" ]; then "$BIN/tgw-up.sh" "${REC[tgw]}"; state_done tgw; fi
  if [ -n "${REC[egress]:-}" ]; then "$BIN/egress-up.sh"; state_done egress; fi
  if [ -n "${REC[resolver]:-}" ]; then "$BIN/resolver-up.sh"; state_done resolver; fi
  if [ -n "${REC[nfw]:-}" ]; then "$BIN/nfw-up.sh"; state_done nfw; fi
  rm -f "$STATE"
fi
"$BIN/lab-env-refresh.sh"
log "준비 완료. 현재 셸에 반영: source \"\$LAB_HOME/lab-config.sh\""
