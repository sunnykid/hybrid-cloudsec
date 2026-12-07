#!/bin/bash
# Resolver 규칙 연결·규칙·엔드포인트를 삭제한다(시간당 요금이 붙는 부분만).
# 서브넷·보안 그룹·Private Hosted Zone·Query Log는 남긴다. 과정 종료 정리는 4장 18.4 또는 lab-destroy.sh.
source "$(dirname "$0")/lab-common.sh"
RULE=$(q aws route53resolver list-resolver-rules --filters "Name=Name,Values=$P-corp-internal-rule" --query 'ResolverRules[0].Id')
if nz "$RULE"; then
  QUERY_ITEMS=$(q aws route53resolver list-resolver-rule-associations --filters "Name=ResolverRuleId,Values=$RULE" \
      --query 'ResolverRuleAssociations[].VPCId')
  for vpc in $QUERY_ITEMS; do
    aws route53resolver disassociate-resolver-rule --vpc-id "$vpc" --resolver-rule-id "$RULE" >/dev/null
  done
  lab_wait_value 0 60 10 aws route53resolver list-resolver-rule-associations --filters "Name=ResolverRuleId,Values=$RULE" \
    --query 'length(ResolverRuleAssociations)' --output text || die "규칙 연결 해제 대기 실패"
  aws route53resolver delete-resolver-rule --resolver-rule-id "$RULE" >/dev/null
  log "Forward 규칙 삭제: $RULE"
fi
EPS=$(q aws route53resolver list-resolver-endpoints --filters "Name=Name,Values=$P-inbound-endpoint,$P-outbound-endpoint" \
  --query 'ResolverEndpoints[].Id')
for ep in $EPS; do aws route53resolver delete-resolver-endpoint --resolver-endpoint-id "$ep" >/dev/null; log "엔드포인트 삭제 요청: $ep"; done
if nz "$EPS"; then
  lab_wait_value 0 60 15 aws route53resolver list-resolver-endpoints \
    --filters "Name=Name,Values=$P-inbound-endpoint,$P-outbound-endpoint" \
    --query 'length(ResolverEndpoints)' --output text || die "엔드포인트 삭제 대기 실패"
fi
"$(dirname "$0")/lab-env-refresh.sh"
