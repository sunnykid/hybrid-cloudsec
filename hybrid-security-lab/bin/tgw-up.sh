#!/bin/bash
# 2장에서 손으로 만든 TGW 구성을 한 번에 다시 만든다(이미 있는 항목은 건너뜀).
#   ./tgw-up.sh base    2~4장: TGW, TGW 라우팅 테이블 3개, Attachment 4개, Association·Propagation, Blackhole, VPC 경로
#   ./tgw-up.sh egress  5~6장: base + Security Attachment, Security Core RT, Spoke RT 기본 경로·10.0.0.0/8 Blackhole
source "$(dirname "$0")/lab-common.sh"
MODE=${1:-base}
case "$MODE" in base|egress) ;; *) die "사용법: tgw-up.sh [base|egress]" ;; esac

# 1) TGW
TGW=$(tgw_id)
if ! nz "$TGW"; then
  TGW=$(aws ec2 create-transit-gateway --description "Hybrid security lab transit gateway" \
    --options AmazonSideAsn=64512,AutoAcceptSharedAttachments=disable,DefaultRouteTableAssociation=disable,DefaultRouteTablePropagation=disable,DnsSupport=enable,VpnEcmpSupport=enable \
    --tag-specifications "$(TAGS transit-gateway tgw)" --query TransitGateway.TransitGatewayId --output text)
  log "TGW 생성: $TGW"
fi
lab_wait_value available 60 15 aws ec2 describe-transit-gateways --transit-gateway-ids "$TGW" \
  --query 'TransitGateways[0].State' --output text || die "TGW가 available이 되지 않았다"

# 2) TGW 라우팅 테이블
ensure_tgw_rt() {
  local id; id=$(tgw_rt_id "$1")
  if ! nz "$id"; then
    id=$(aws ec2 create-transit-gateway-route-table --transit-gateway-id "$TGW" \
      --tag-specifications "$(TAGS transit-gateway-route-table "$1-tgw-rt")" \
      --query TransitGatewayRouteTable.TransitGatewayRouteTableId --output text)
    log "TGW 라우팅 테이블 $1 생성: $id"
  fi
  printf '%s' "$id"
}
RT_ONPREM=$(ensure_tgw_rt onprem); RT_SPOKE=$(ensure_tgw_rt spoke); RT_SHARED=$(ensure_tgw_rt shared)
RTS=("$RT_ONPREM" "$RT_SPOKE" "$RT_SHARED")
[ "$MODE" = egress ] && { RT_CORE=$(ensure_tgw_rt security-core); RTS+=("$RT_CORE"); }

# 3) VPC Attachment
ensure_att() {   # 이름 VPC이름 서브넷이름…
  local name=$1 vpc; vpc=$(vpc_id "$2-vpc"); shift 2
  nz "$vpc" || die "VPC $name 를 찾지 못했다"
  local id; id=$(tgw_att_id "$name")
  if ! nz "$id"; then
    local subnets=() s sid
    for s in "$@"; do sid=$(subnet_id "$s"); nz "$sid" && subnets+=("$sid"); done
    [ ${#subnets[@]} -gt 0 ] || die "$name Attachment 서브넷이 없다"
    id=$(aws ec2 create-transit-gateway-vpc-attachment --transit-gateway-id "$TGW" --vpc-id "$vpc" \
      --subnet-ids "${subnets[@]}" --options DnsSupport=enable,Ipv6Support=disable,ApplianceModeSupport=disable \
      --tag-specifications "$(TAGS transit-gateway-attachment "$name-attach")" \
      --query TransitGatewayVpcAttachment.TransitGatewayAttachmentId --output text)
    log "Attachment $name 생성: $id"
  fi
  printf '%s' "$id"
}
A_ON=$(ensure_att onprem onprem onprem-tgw)
A_A=$(ensure_att workload-a workload-a workload-a-tgw workload-a-tgw-c)   # tgw-c는 3장 이후에만 있다
A_B=$(ensure_att workload-b workload-b workload-b-tgw)
A_SH=$(ensure_att shared shared shared-tgw)
[ "$MODE" = egress ] && A_SEC=$(ensure_att security security security-tgw-a security-tgw-c)

for rt in "${RTS[@]}"; do
  lab_wait_value available 40 5 aws ec2 describe-transit-gateway-route-tables --transit-gateway-route-table-ids "$rt" \
    --query 'TransitGatewayRouteTables[0].State' --output text >/dev/null 2>&1 || die "TGW 라우팅 테이블 $rt 대기 실패"
done
log "Attachment available 대기(수 분)"
for ((n=1; n<=60; n++)); do
  BAD=$(q aws ec2 describe-transit-gateway-vpc-attachments --filters "Name=transit-gateway-id,Values=$TGW" \
    "Name=state,Values=failing,failed,rejecting,rejected" --query 'TransitGatewayVpcAttachments[].TransitGatewayAttachmentId')
  nz "$BAD" && die "Attachment 실패($BAD). 서비스 연결 역할 AWSServiceRoleForVPCTransitGateway 생성 권한과 서브넷을 확인하고, aws ec2 delete-transit-gateway-vpc-attachment --transit-gateway-attachment-id 실패한ID 로 실패한 Attachment를 지운 뒤 다시 실행한다"
  LEFT=$(q aws ec2 describe-transit-gateway-vpc-attachments --filters "Name=transit-gateway-id,Values=$TGW" \
    --query 'length(TransitGatewayVpcAttachments[?State!=`available` && State!=`deleted` && State!=`deleting`])')
  [ "$LEFT" = 0 ] && break
  (( n < 60 )) || die "Attachment가 available이 되지 않았다"
  log "Attachment 대기 $n/60: 남은 $LEFT개"; sleep 15
done

# 4) Association·Propagation
assoc() {   # RT Attachment
  local cur; cur=$(q aws ec2 describe-transit-gateway-attachments --transit-gateway-attachment-ids "$2" \
    --query 'TransitGatewayAttachments[0].Association.TransitGatewayRouteTableId')
  nz "$cur" || aws ec2 associate-transit-gateway-route-table --transit-gateway-route-table-id "$1" \
    --transit-gateway-attachment-id "$2" >/dev/null
}
prop() {   # RT Attachment
  local n; n=$(q aws ec2 get-transit-gateway-route-table-propagations --transit-gateway-route-table-id "$1" \
    --filters "Name=transit-gateway-attachment-id,Values=$2" --query 'length(TransitGatewayRouteTablePropagations)')
  [ "${n:-0}" != 0 ] || aws ec2 enable-transit-gateway-route-table-propagation --transit-gateway-route-table-id "$1" \
    --transit-gateway-attachment-id "$2" >/dev/null
}
tgw_route() {   # RT CIDR (Attachment|blackhole)
  local n; n=$(q aws ec2 search-transit-gateway-routes --transit-gateway-route-table-id "$1" \
    --filters "Name=type,Values=static" "Name=route-search.exact-match,Values=$2" --query 'length(Routes)')
  [ "${n:-0}" != 0 ] && return 0
  if [ "$3" = blackhole ]; then
    aws ec2 create-transit-gateway-route --transit-gateway-route-table-id "$1" --destination-cidr-block "$2" --blackhole >/dev/null
  else
    aws ec2 create-transit-gateway-route --transit-gateway-route-table-id "$1" --destination-cidr-block "$2" \
      --transit-gateway-attachment-id "$3" >/dev/null
  fi
}
assoc "$RT_ONPREM" "$A_ON"; assoc "$RT_SPOKE" "$A_A"; assoc "$RT_SPOKE" "$A_B"; assoc "$RT_SHARED" "$A_SH"
for a in "$A_A" "$A_B" "$A_SH"; do prop "$RT_ONPREM" "$a"; done
for a in "$A_ON" "$A_SH"; do prop "$RT_SPOKE" "$a"; done
for a in "$A_ON" "$A_A" "$A_B"; do prop "$RT_SHARED" "$a"; done
tgw_route "$RT_SPOKE" 10.20.0.0/16 blackhole
tgw_route "$RT_SPOKE" 10.21.0.0/16 blackhole
if [ "$MODE" = egress ]; then
  assoc "$RT_CORE" "$A_SEC"
  for a in "$A_A" "$A_B" "$A_SH" "$A_ON"; do prop "$RT_CORE" "$a"; done
  tgw_route "$RT_SPOKE" 0.0.0.0/0 "$A_SEC"
  tgw_route "$RT_SPOKE" 10.0.0.0/8 blackhole
fi

# 5) VPC 라우팅 테이블 → 새 TGW
for name in onprem-public onprem-server workload-a-test workload-b-test shared-test; do
  rt=$(rt_id "$name-rt"); nz "$rt" && set_route "$rt" 10.0.0.0/8 --transit-gateway-id "$TGW"
done
rt=$(rt_id workload-central-egress-rt)   # 5장 14절에서 만든 표
if nz "$rt"; then
  set_route "$rt" 10.0.0.0/8 --transit-gateway-id "$TGW"
  set_route "$rt" 0.0.0.0/0 --transit-gateway-id "$TGW"
fi
if [ "$MODE" = egress ]; then
  rt=$(rt_id security-public-rt)
  nz "$rt" && set_route "$rt" 10.0.0.0/8 --transit-gateway-id "$TGW"
  rt=$(rt_id nfw-rt)   # 6장 방화벽 서브넷 표: 검사를 마친 내부 목적 트래픽을 TGW로
  nz "$rt" && set_route "$rt" 10.0.0.0/8 --transit-gateway-id "$TGW"
fi

"$(dirname "$0")/lab-env-refresh.sh"
log "tgw-up($MODE) 완료: $TGW"
