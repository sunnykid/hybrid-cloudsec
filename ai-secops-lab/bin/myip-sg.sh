#!/bin/bash
# 관리 터미널의 현재 공인 IP만 테스트 EC2 SSH(22)를 허용하도록 보안 그룹을 맞춘다(교육장·집 IP가 바뀌었을 때).
# 9장 3.3에서 추가한 HTTP(80) 규칙이 있으면 같은 IP로 함께 맞춘다.
source "$(dirname "$0")/lab-common.sh"
SG=$(sg_id test-sg); nz "$SG" || die "테스트 보안 그룹($P-test-sg)이 없다. lab-base-up.sh 를 먼저 실행한다"
MYIP=$(curl -fsS --max-time 5 https://checkip.amazonaws.com | tr -d '[:space:]')
[[ "$MYIP" =~ ^[0-9]+\.[0-9]+\.[0-9]+\.[0-9]+$ ]] || die "공인 IP 확인 실패"

sync_port() {   # 포트 설명 [항상추가]
  local port=$1 desc=$2 always=${3:-no} old had err
  had=$(q aws ec2 describe-security-group-rules --filters "Name=group-id,Values=$SG" \
    --query "length(SecurityGroupRules[?IsEgress==\`false\` && FromPort==\`$port\`])")
  [ "$always" = yes ] || [ "${had:-0}" != 0 ] || return 0
  old=$(q aws ec2 describe-security-group-rules --filters "Name=group-id,Values=$SG" \
    --query "SecurityGroupRules[?IsEgress==\`false\` && FromPort==\`$port\` && CidrIpv4!='${MYIP}/32'].SecurityGroupRuleId")
  # shellcheck disable=SC2086
  nz "$old" && aws ec2 revoke-security-group-ingress --group-id "$SG" --security-group-rule-ids $old >/dev/null
  if ! err=$(aws ec2 authorize-security-group-ingress --group-id "$SG" \
    --ip-permissions "IpProtocol=tcp,FromPort=$port,ToPort=$port,IpRanges=[{CidrIp=${MYIP}/32,Description=$desc}]" \
    2>&1 >/dev/null); then
    [[ "$err" == *InvalidPermission.Duplicate* ]] || die "보안 그룹 규칙 추가 실패: $err"
  fi
}
sync_port 22 SSH-from-admin-terminal yes
sync_port 80 HTTP-test-from-admin-terminal
log "테스트 EC2 허용 IP: $MYIP/32"
