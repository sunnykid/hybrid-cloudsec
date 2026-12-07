#!/bin/bash
# 관리 터미널의 현재 공인 IP만 Bastion SSH를 허용하도록 보안 그룹을 맞춘다(교육장·집 IP가 바뀌었을 때).
source "$(dirname "$0")/lab-common.sh"
SG=$(sg_id bastion-sg); nz "$SG" || die "Bastion 보안 그룹이 없다"
MYIP=$(curl -s --max-time 5 https://checkip.amazonaws.com)
[[ "$MYIP" =~ ^[0-9.]+$ ]] || die "공인 IP 확인 실패"
OLD=$(q aws ec2 describe-security-group-rules --filters "Name=group-id,Values=$SG" \
  --query "SecurityGroupRules[?IsEgress==\`false\` && FromPort==\`22\` && CidrIpv4!='${MYIP}/32'].SecurityGroupRuleId")
# shellcheck disable=SC2086
nz "$OLD" && aws ec2 revoke-security-group-ingress --group-id "$SG" --security-group-rule-ids $OLD >/dev/null
if ! ERR=$(aws ec2 authorize-security-group-ingress --group-id "$SG" \
  --ip-permissions "IpProtocol=tcp,FromPort=22,ToPort=22,IpRanges=[{CidrIp=${MYIP}/32,Description=SSH-from-classroom}]" \
  2>&1 >/dev/null); then
  [[ "$ERR" == *InvalidPermission.Duplicate* ]] || die "Bastion 보안 그룹 규칙 추가 실패: $ERR"
fi
log "Bastion SSH 허용 IP: $MYIP/32"
