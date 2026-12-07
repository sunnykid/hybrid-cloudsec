#!/bin/bash
# 내 TGW와 그 Attachment·라우팅 테이블을 삭제한다. VPC 라우팅 테이블의 TGW 경로는 Blackhole로 남고 tgw-up.sh가 다시 연결한다.
source "$(dirname "$0")/lab-common.sh"
TGW=$(tgw_id)
nz "$TGW" || { log "삭제할 TGW 없음"; exit 0; }

# 안전 확인: 먼저 정리해야 하는 리소스
nfw_exists && die "Network Firewall이 있다. nfw-down.sh 를 먼저 실행한다"
VPN=$(q aws ec2 describe-transit-gateway-attachments --filters "Name=transit-gateway-id,Values=$TGW" \
  "Name=resource-type,Values=vpn" "Name=state,Values=pending,available,modifying" --query 'TransitGatewayAttachments[].ResourceId')
nz "$VPN" && die "VPN 연결($VPN)이 있다. 2장 16.7로 VPN을 먼저 정리한다"
KNOWN=" $P-onprem-attach $P-workload-a-attach $P-workload-b-attach $P-shared-attach $P-security-attach "
ATTS=$(q aws ec2 describe-transit-gateway-attachments --filters "Name=transit-gateway-id,Values=$TGW" \
  "Name=state,Values=pendingAcceptance,pending,available,modifying" \
  --query 'TransitGatewayAttachments[].[TransitGatewayAttachmentId,Tags[?Key==`Name`]|[0].Value]')
while read -r att name; do
  [ -z "${att:-}" ] && continue
  [[ "$KNOWN" == *" $name "* ]] || die "스크립트가 만들지 않은 Attachment($att, $name)가 있다. 10장이면 terraform destroy를 먼저 실행한다"
done <<< "$ATTS"

# 1) Association 해제·Propagation 중지
RTS=$(q aws ec2 describe-transit-gateway-route-tables --filters "Name=transit-gateway-id,Values=$TGW" \
  "Name=state,Values=pending,available" --query 'TransitGatewayRouteTables[].TransitGatewayRouteTableId')
for rt in $RTS; do
  QUERY_ITEMS=$(q aws ec2 get-transit-gateway-route-table-propagations --transit-gateway-route-table-id "$rt" \
      --query 'TransitGatewayRouteTablePropagations[].TransitGatewayAttachmentId')
  for a in $QUERY_ITEMS; do
    aws ec2 disable-transit-gateway-route-table-propagation --transit-gateway-route-table-id "$rt" \
      --transit-gateway-attachment-id "$a" >/dev/null
  done
  QUERY_ITEMS=$(q aws ec2 get-transit-gateway-route-table-associations --transit-gateway-route-table-id "$rt" \
      --query 'Associations[].TransitGatewayAttachmentId')
  for a in $QUERY_ITEMS; do
    aws ec2 disassociate-transit-gateway-route-table --transit-gateway-route-table-id "$rt" \
      --transit-gateway-attachment-id "$a" >/dev/null
  done
done
for rt in $RTS; do
  lab_wait_value 0 40 5 aws ec2 get-transit-gateway-route-table-associations --transit-gateway-route-table-id "$rt" \
    --query 'length(Associations)' --output text >/dev/null 2>&1 || die "Association 해제 대기 실패: $rt"
done

# 2) Attachment 삭제
for att in $(awk '{print $1}' <<< "$ATTS"); do
  aws ec2 delete-transit-gateway-vpc-attachment --transit-gateway-attachment-id "$att" >/dev/null
  log "Attachment 삭제 요청: $att"
done
lab_wait_value 0 60 15 aws ec2 describe-transit-gateway-attachments --filters "Name=transit-gateway-id,Values=$TGW" \
  --query 'length(TransitGatewayAttachments[?State!=`deleted`])' --output text || die "Attachment 삭제 대기 실패"

# 3) TGW 라우팅 테이블과 TGW 삭제
for rt in $RTS; do aws ec2 delete-transit-gateway-route-table --transit-gateway-route-table-id "$rt" >/dev/null; done
aws ec2 delete-transit-gateway --transit-gateway-id "$TGW" >/dev/null
log "TGW 삭제 요청: $TGW (deleting 상태를 거쳐 몇 분 뒤 사라진다)"
"$(dirname "$0")/lab-env-refresh.sh"
