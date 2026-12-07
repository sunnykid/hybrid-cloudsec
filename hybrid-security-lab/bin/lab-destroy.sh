#!/bin/bash
# 과정 종료 시 실행. 이 과정에서 만든 내 리소스를 의존성 순서대로 모두 삭제한다.
# 7장 WAF, 8장 Verified Access, 9·10장 Terraform 리소스는 각 장의 정리 절차를 먼저 끝내야 한다.
source "$(dirname "$0")/lab-common.sh"
BIN=$(dirname "$0")

# 0) 선행 정리 확인
WAF=$(q aws wafv2 list-web-acls --scope REGIONAL --query "WebACLs[?starts_with(Name,'$P-')].Name")
nz "$WAF" && die "WAF Web ACL이 남아 있다. 7장 20절을 먼저 실행한다"
VA=$(q aws ec2 describe-verified-access-endpoints \
  --query "VerifiedAccessEndpoints[?Status.Code!='deleted' && Tags[?Key=='Name' && starts_with(Value,'$P-')]].VerifiedAccessEndpointId")
nz "$VA" && die "Verified Access가 남아 있다. 8장 16.2를 먼저 실행한다"
COG=$(q aws cognito-idp list-user-pools --max-results 60 --query "UserPools[?starts_with(Name,'$P-')].Name")
nz "$COG" && die "Cognito 사용자 풀이 남아 있다. 8장 16.2를 먼저 실행한다"
ALB=$(q aws elbv2 describe-load-balancers \
  --query "LoadBalancers[?LoadBalancerName=='${LAB_OWNER}-web-alb' || LoadBalancerName=='${LAB_OWNER}-internal-alb'].LoadBalancerName")
nz "$ALB" && die "ALB($ALB)가 남아 있다. 7장 20.3(web-alb) 또는 8장 16.2(internal-alb)를 먼저 실행한다"
TF=$(q aws ec2 describe-vpcs --filters "Name=tag:ManagedBy,Values=Terraform" "Name=tag:Owner,Values=$LAB_OWNER" \
  --query 'Vpcs[].VpcId')
nz "$TF" && die "Terraform VPC($TF)가 남아 있다. 9·10장의 terraform destroy를 먼저 실행한다"

VPC_NAMES=(security-vpc onprem-vpc workload-a-vpc workload-b-vpc shared-vpc)
echo "== 삭제 대상 =="
"$BIN/lab-status.sh"
for n in "${VPC_NAMES[@]}"; do id=$(vpc_id "$n"); nz "$id" && echo "VPC $P-$n ($id)"; done
read -r -p "모두 삭제하려면 접두어 '$P' 를 입력한다: " ANSWER
[ "$ANSWER" = "$P" ] || die "취소했다"

# 1) 6장 Network Firewall 전체
"$BIN/nfw-down.sh"
aws network-firewall delete-firewall-policy --firewall-policy-name "$P-inspection-policy" >/dev/null 2>&1 || true
for _ in $(seq 1 20); do
  aws network-firewall describe-firewall-policy --firewall-policy-name "$P-inspection-policy" >/dev/null 2>&1 || break; sleep 10
done
aws network-firewall delete-rule-group --rule-group-name "$P-lab-rg" --type STATEFUL >/dev/null 2>&1 || true
for lg in "/aws/network-firewall/$P/alert" "/aws/network-firewall/$P/flow" "/aws/route53resolver/$P"; do
  aws logs delete-log-group --log-group-name "$lg" 2>/dev/null || true
done

# 2) 3장 Resolver 전체
"$BIN/resolver-down.sh"
QL=$(q aws route53resolver list-resolver-query-log-configs --filters "Name=Name,Values=$P-query-log" \
  --query 'ResolverQueryLogConfigs[0].Id')
if nz "$QL"; then
  QUERY_ITEMS=$(q aws route53resolver list-resolver-query-log-config-associations \
      --filters "Name=ResolverQueryLogConfigId,Values=$QL" --query 'ResolverQueryLogConfigAssociations[].ResourceId')
  for r in $QUERY_ITEMS; do
    aws route53resolver disassociate-resolver-query-log-config --resolver-query-log-config-id "$QL" --resource-id "$r" >/dev/null
  done
  lab_wait_value 0 30 10 aws route53resolver list-resolver-query-log-config-associations \
    --filters "Name=ResolverQueryLogConfigId,Values=$QL" --query 'length(ResolverQueryLogConfigAssociations)' --output text || true
  aws route53resolver delete-resolver-query-log-config --resolver-query-log-config-id "$QL" >/dev/null || true
fi
VPCA=$(vpc_id workload-a-vpc)
if nz "$VPCA"; then   # 내 VPC에 연결된 aws.internal Private Hosted Zone만 삭제
  QUERY_ITEMS=$(q aws route53 list-hosted-zones-by-vpc --vpc-id "$VPCA" --vpc-region "$LAB_REGION" \
      --query "HostedZoneSummaries[?Name=='aws.internal.'].HostedZoneId")
  for z in $QUERY_ITEMS; do
    aws route53 list-resource-record-sets --hosted-zone-id "$z" --output json \
      | jq -c '{Changes:[.ResourceRecordSets[]|select(.Type!="SOA" and .Type!="NS")|{Action:"DELETE",ResourceRecordSet:.}]}' \
      > "$LAB_HOME/phz-delete.json"
    [ "$(jq '.Changes|length' "$LAB_HOME/phz-delete.json")" = 0 ] \
      || aws route53 change-resource-record-sets --hosted-zone-id "$z" --change-batch "file://$LAB_HOME/phz-delete.json" >/dev/null
    aws route53 delete-hosted-zone --id "$z" >/dev/null; log "Private Hosted Zone 삭제: $z"
  done
fi

# 3) 5장 중앙 Egress와 Workload A Egress 표
"$BIN/egress-down.sh"
ERT=$(rt_id workload-central-egress-rt)
if nz "$ERT"; then
  ASSOC=$(q aws ec2 describe-route-tables --route-table-ids "$ERT" --query 'RouteTables[0].Associations[0].RouteTableAssociationId')
  ORIGINAL_RT=$(rt_id workload-a-test-rt)
  nz "$ASSOC" && aws ec2 replace-route-table-association --association-id "$ASSOC" \
    --route-table-id "$ORIGINAL_RT" >/dev/null
  aws ec2 delete-route-table --route-table-id "$ERT"
fi

# 4) TGW
"$BIN/tgw-down.sh"

# 5) EC2, Bastion EIP, 도구 AMI, 키 페어
INST=$(q aws ec2 describe-instances --filters "Name=tag:Name,Values=$P-*" \
  "Name=instance-state-name,Values=pending,running,stopping,stopped" --query 'Reservations[].Instances[].InstanceId')
if nz "$INST"; then
  # shellcheck disable=SC2086
  aws ec2 terminate-instances --instance-ids $INST >/dev/null
  # shellcheck disable=SC2086
  aws ec2 wait instance-terminated --instance-ids $INST; log "EC2 종료: $INST"
fi
EIP=$(eip_alloc bastion-eip)
if nz "$EIP"; then aws ec2 release-address --allocation-id "$EIP"; log "Bastion EIP 반환: $EIP"; fi
QUERY_ITEMS=$(q aws ec2 describe-images --owners self --filters "Name=tag:Name,Values=$P-tool-ami" --query 'Images[].ImageId')
for img in $QUERY_ITEMS; do
  SNAPS=$(q aws ec2 describe-images --image-ids "$img" --query 'Images[0].BlockDeviceMappings[].Ebs.SnapshotId')
  aws ec2 deregister-image --image-id "$img" >/dev/null
  for s in $SNAPS; do aws ec2 delete-snapshot --snapshot-id "$s"; done
  log "도구 AMI 삭제: $img (스냅샷: ${SNAPS:-없음})"
done
aws ec2 delete-key-pair --key-name "$P-key" >/dev/null 2>&1 || true
rm -f "$LAB_HOME/$P-key.pem"; log "키 페어와 로컬 키 파일 삭제: $P-key"

# 6) VPC 내부 리소스와 VPC
for n in "${VPC_NAMES[@]}"; do
  V=$(vpc_id "$n"); nz "$V" || continue
  for i in $(seq 1 10); do   # 엔드포인트·ALB의 ENI는 삭제 요청 후 몇 분 뒤에 사라진다
    ENI=$(q aws ec2 describe-network-interfaces --filters "Name=vpc-id,Values=$V" --query 'NetworkInterfaces[].NetworkInterfaceId')
    nz "$ENI" || break
    (( i < 10 )) || die "$n 에 ENI가 남아 있다($ENI). 콘솔에서 ENI 설명으로 사용처를 확인해 정리한 뒤 다시 실행한다"
    log "$n 에 남은 ENI가 있어 30초 기다린다($i/10): $ENI"; sleep 30
  done
  QUERY_ITEMS=$(q aws ec2 describe-internet-gateways --filters "Name=attachment.vpc-id,Values=$V" \
      --query 'InternetGateways[].InternetGatewayId')
  for igw in $QUERY_ITEMS; do
    aws ec2 detach-internet-gateway --internet-gateway-id "$igw" --vpc-id "$V"
    aws ec2 delete-internet-gateway --internet-gateway-id "$igw"
  done
  QUERY_ITEMS=$(q aws ec2 describe-subnets --filters "Name=vpc-id,Values=$V" --query 'Subnets[].SubnetId')
  for s in $QUERY_ITEMS; do
    aws ec2 delete-subnet --subnet-id "$s"
  done
  QUERY_ITEMS=$(q aws ec2 describe-route-tables --filters "Name=vpc-id,Values=$V" \
      --query 'RouteTables[?!(Associations[?Main==`true`])].RouteTableId')
  for rt in $QUERY_ITEMS; do
    aws ec2 delete-route-table --route-table-id "$rt"
  done
  QUERY_ITEMS=$(q aws ec2 describe-security-groups --filters "Name=vpc-id,Values=$V" \
      --query "SecurityGroups[?GroupName!='default'].GroupId")
  for sg in $QUERY_ITEMS; do
    aws ec2 delete-security-group --group-id "$sg" >/dev/null
  done
  aws ec2 delete-vpc --vpc-id "$V"; log "VPC 삭제: $P-$n"
done
rm -f "$LAB_HOME/lab-state"
"$BIN/lab-env-refresh.sh"
"$BIN/lab-status.sh"
log "정리 완료. 9장 State 버킷을 쓰지 않는다면 9장 13절 안내대로 마지막에 삭제한다"
