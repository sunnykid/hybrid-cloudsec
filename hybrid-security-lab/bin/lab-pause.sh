#!/bin/bash
# 수업 종료 시 실행. 시간당 요금이 큰 리소스를 지우고 EC2를 중지한다.
# 무엇을 지웠는지 lab-state 파일에 기록해 두면 lab-resume.sh가 그대로 되살린다.
source "$(dirname "$0")/lab-common.sh"
BIN=$(dirname "$0"); STATE="$LAB_HOME/lab-state"
state_load

if nfw_exists; then state_add nfw 1; "$BIN/nfw-down.sh"; fi
ENDPOINT=$(q aws route53resolver list-resolver-endpoints --filters "Name=Name,Values=$P-inbound-endpoint,$P-outbound-endpoint" \
    --query 'ResolverEndpoints[0].Id')
if nz "$ENDPOINT"; then state_add resolver 1; "$BIN/resolver-down.sh"; fi
NAT=$(nat_id central-nat-a)
if nz "$NAT"; then state_add egress 1; "$BIN/egress-down.sh"; fi
TGW=$(tgw_id)
if nz "$TGW"; then
  ATT=$(tgw_att_id security)
  if nz "$ATT"; then state_add tgw egress; else state_add tgw base; fi
  "$BIN/tgw-down.sh"
fi
RUNNING=$(q aws ec2 describe-instances --filters "Name=tag:Name,Values=$P-onprem-*,$P-workload-*,$P-shared-*" \
  "Name=instance-state-name,Values=pending,running" --query 'Reservations[].Instances[].InstanceId')
if nz "$RUNNING"; then
  # shellcheck disable=SC2086
  aws ec2 stop-instances --instance-ids $RUNNING >/dev/null
  log "EC2 중지 요청: $RUNNING"
fi
[ -f "$STATE" ] && log "기록(lab-state): $(tr '\n' ' ' < "$STATE")"
"$BIN/lab-status.sh"
