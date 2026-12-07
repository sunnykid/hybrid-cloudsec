#!/bin/bash
# 6장 Network Firewall을 6장에서 만든 정책으로 다시 만들고 엔드포인트를 경로에 넣는다(생성 대기 약 10분).
# 규칙 그룹·정책·방화벽 서브넷·라우팅 테이블·로그 그룹은 6장에서 만든 것을 그대로 쓴다.
source "$(dirname "$0")/lab-common.sh"
NAME="$P-network-firewall"
POLICY_ARN=$(q aws network-firewall describe-firewall-policy --firewall-policy-name "$P-inspection-policy" \
  --query FirewallPolicyResponse.FirewallPolicyArn)
nz "$POLICY_ARN" || die "방화벽 정책이 없다(6장 9.3)"
SUBNET=$(subnet_id nfw-a); nz "$SUBNET" || die "방화벽 서브넷이 없다(6장 8절)"
NAT=$(nat_id central-nat-a)
nz "$NAT" || die "중앙 NAT가 없다. egress-up.sh 를 먼저 실행한다"
VPC=$(vpc_id security-vpc)
for _ in $(seq 1 60); do   # nfw-down.sh 직후라면 이전 방화벽이 완전히 지워질 때까지 기다린다
  ST=$(aws network-firewall describe-firewall --firewall-name "$NAME" --query FirewallStatus.Status --output text 2>/dev/null || true)
  [ "$ST" = DELETING ] || break
  log "이전 방화벽 삭제 대기(DELETING)"; sleep 15
done
if ! nfw_exists; then
  aws network-firewall create-firewall --firewall-name "$NAME" --firewall-policy-arn "$POLICY_ARN" \
    --vpc-id "$VPC" --subnet-mappings "SubnetId=$SUBNET" --no-delete-protection \
    --tags "Key=Owner,Value=$LAB_OWNER" --description "Single-AZ training inspection firewall" >/dev/null
  log "방화벽 생성 요청(약 10분)"
fi
lab_wait_value READY 60 15 aws network-firewall describe-firewall --firewall-name "$NAME" \
  --query FirewallStatus.Status --output text || die "방화벽이 READY가 되지 않았다"
EP=$(aws network-firewall describe-firewall --firewall-name "$NAME" \
  --query "FirewallStatus.SyncStates.\"$LAB_AZ_A\".Attachment.EndpointId" --output text)
[[ "$EP" == vpce-* ]] || die "방화벽 엔드포인트 ID를 얻지 못했다: $EP"

# 로그(로그 그룹이 있을 때만). 한 번에 대상 하나씩만 추가할 수 있다.
ALERT="/aws/network-firewall/$P/alert"; FLOW="/aws/network-firewall/$P/flow"
CUR=$(q aws network-firewall describe-logging-configuration --firewall-name "$NAME" \
  --query 'length(LoggingConfiguration.LogDestinationConfigs || `[]`)')
ALERT_GROUP=$(q aws logs describe-log-groups --log-group-name-prefix "$ALERT" --query 'logGroups[0].logGroupName')
if [ "${CUR:-0}" != 2 ] && nz "$ALERT_GROUP"; then   # 0개면 Alert → Alert+Flow, 1개면 Alert+Flow만
  cfg() { jq -nc --arg a "$ALERT" --arg f "$FLOW" --argjson both "$1" '{LogDestinationConfigs:
    ([{LogType:"ALERT",LogDestinationType:"CloudWatchLogs",LogDestination:{logGroup:$a}}]
     + (if $both then [{LogType:"FLOW",LogDestinationType:"CloudWatchLogs",LogDestination:{logGroup:$f}}] else [] end))}'; }
  [ "${CUR:-0}" = 0 ] && aws network-firewall update-logging-configuration --firewall-name "$NAME" --logging-configuration "$(cfg false)" >/dev/null
  aws network-firewall update-logging-configuration --firewall-name "$NAME" --logging-configuration "$(cfg true)" >/dev/null
fi

# Appliance Mode와 경로(정방향·반환을 함께 바꾼다)
ATT=$(tgw_att_id security); nz "$ATT" || die "Security Attachment가 없다. tgw-up.sh egress 를 먼저 실행한다"
aws ec2 modify-transit-gateway-vpc-attachment --transit-gateway-attachment-id "$ATT" \
  --options ApplianceModeSupport=enable >/dev/null
RT=$(rt_id security-tgw-subnet-rt)
set_route "$RT" 0.0.0.0/0 --vpc-endpoint-id "$EP"
RT=$(rt_id security-public-rt)
set_route "$RT" 10.0.0.0/8 --vpc-endpoint-id "$EP"
"$(dirname "$0")/lab-env-refresh.sh"
log "nfw-up 완료: 엔드포인트 $EP"
