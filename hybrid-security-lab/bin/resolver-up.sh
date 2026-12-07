#!/bin/bash
# 3장의 Resolver Inbound·Outbound 엔드포인트와 corp.internal Forward 규칙을 다시 만든다.
# 서브넷·보안 그룹·Private Hosted Zone·BIND 설정은 3장에서 만든 것을 그대로 쓴다.
source "$(dirname "$0")/lab-common.sh"
VPC=$(vpc_id workload-a-vpc)
SA=$(subnet_id workload-a-test); SB=$(subnet_id workload-a-resolver-c); SG=$(sg_id resolver-endpoint-sg)
nz "$SB" || die "Resolver 서브넷 B가 없다(3장 8.2)"
nz "$SG" || die "Resolver 보안 그룹이 없다(3장 11절)"

ensure_ep() {   # 방향 이름 IP-A IP-C
  local id; id=$(q aws route53resolver list-resolver-endpoints --filters "Name=Name,Values=$P-$2-endpoint" \
    --query 'ResolverEndpoints[?Status!=`DELETING`]|[0].Id')   # 삭제 중인 엔드포인트는 다시 쓰지 않는다
  if ! nz "$id"; then
    id=$(aws route53resolver create-resolver-endpoint --creator-request-id "$P-$2-$(date +%s)" \
      --name "$P-$2-endpoint" --security-group-ids "$SG" --direction "$1" \
      --ip-addresses "SubnetId=$SA,Ip=$3" "SubnetId=$SB,Ip=$4" \
      --tags "Key=Owner,Value=$LAB_OWNER" --query ResolverEndpoint.Id --output text)
    log "$1 엔드포인트 생성: $id"
  fi
  printf '%s' "$id"
}
IN=$(ensure_ep INBOUND inbound 10.20.10.53 10.20.20.53)
OUT=$(ensure_ep OUTBOUND outbound 10.20.10.54 10.20.20.54)
for ep in "$IN" "$OUT"; do
  lab_wait_value OPERATIONAL 60 15 aws route53resolver get-resolver-endpoint --resolver-endpoint-id "$ep" \
    --query ResolverEndpoint.Status --output text || die "엔드포인트 $ep 가 OPERATIONAL이 되지 않았다"
done

RULE=$(q aws route53resolver list-resolver-rules --filters "Name=Name,Values=$P-corp-internal-rule" --query 'ResolverRules[0].Id')
if ! nz "$RULE"; then
  RULE=$(aws route53resolver create-resolver-rule --creator-request-id "$P-corp-rule-$(date +%s)" \
    --name "$P-corp-internal-rule" --rule-type FORWARD --domain-name corp.internal. \
    --resolver-endpoint-id "$OUT" --target-ips Ip=10.10.10.10,Port=53 \
    --tags "Key=Owner,Value=$LAB_OWNER" --query ResolverRule.Id --output text)
fi
N=$(q aws route53resolver list-resolver-rule-associations --filters "Name=ResolverRuleId,Values=$RULE" \
  --query 'length(ResolverRuleAssociations)')
[ "${N:-0}" != 0 ] || aws route53resolver associate-resolver-rule --resolver-rule-id "$RULE" --vpc-id "$VPC" \
  --name "$P-corp-rule-association" >/dev/null
"$(dirname "$0")/lab-env-refresh.sh"
log "resolver-up 완료. 확인: ssh -F \"\$LAB_SSH_CONFIG\" client-a 'dig erp.corp.internal +short'"
