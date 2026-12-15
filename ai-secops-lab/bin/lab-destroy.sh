#!/bin/bash
# 과정 종료 시 실행(12장 10.3). 이 과정에서 만든 내 리소스(이름이 "$LAB_PREFIX-"로 시작하거나 Owner 태그가 본인)를 의존성 순서대로 삭제한다.
# 공유 서비스(GuardDuty 탐지기·Security Hub·Config 기록기·Macie)와 계정 공용 Trail·로그 그룹은 건드리지 않는다.
# 대표 교육생이 모든 교육생의 정리가 끝난 뒤 따로 정리한다.
source "$(dirname "$0")/lab-common.sh"
BIN=$(dirname "$0")
warn() { log "경고: $*"; }

echo "== 삭제 대상 =="
"$BIN/lab-status.sh"
read -r -p "모두 삭제하려면 접두어 '$P' 를 입력한다: " ANSWER
[ "$ANSWER" = "$P" ] || die "취소했다"

# 1) 신규 트리거 차단: 규칙 비활성화, 진행 중 실행 중지
RULES=$(my_rules)
for r in $RULES; do aws events disable-rule --name "$r"; done
SMS=$(q aws stepfunctions list-state-machines --query "stateMachines[?starts_with(name,'$P-')].stateMachineArn")
for sm in $SMS; do
  EXS=$(q aws stepfunctions list-executions --state-machine-arn "$sm" --status-filter RUNNING --query 'executions[].executionArn')
  for ex in $EXS; do aws stepfunctions stop-execution --execution-arn "$ex" --cause "lab-destroy" >/dev/null; log "실행 중지: $ex"; done
done

# 2) 테스트 EC2가 격리 상태면 원래 보안 그룹으로 복구(삭제 전에 ENI 의존성을 없앤다)
INST=$(inst_id test); QSG=$(sg_id quarantine); TSG=$(sg_id test-sg)
if nz "$INST" && nz "$QSG" && nz "$TSG"; then
  ENI=$(q aws ec2 describe-instances --instance-ids "$INST" --query 'Reservations[0].Instances[0].NetworkInterfaces[0].NetworkInterfaceId')
  GROUPS_NOW=$(q aws ec2 describe-network-interfaces --network-interface-ids "$ENI" --query 'NetworkInterfaces[0].Groups[].GroupId')
  if [[ " $GROUPS_NOW " == *" $QSG "* ]]; then
    aws ec2 modify-network-interface-attribute --network-interface-id "$ENI" --groups "$TSG"
    log "격리 해제: $ENI → $TSG"
  fi
fi

# 3) EventBridge 대상·규칙
for r in $RULES; do
  IDS=$(q aws events list-targets-by-rule --rule "$r" --query 'Targets[].Id')
  # shellcheck disable=SC2086
  nz "$IDS" && aws events remove-targets --rule "$r" --ids $IDS >/dev/null
  aws events delete-rule --name "$r"; log "규칙 삭제: $r"
done

# 4) Step Functions 상태 머신
for sm in $SMS; do aws stepfunctions delete-state-machine --state-machine-arn "$sm"; log "상태 머신 삭제: ${sm##*:}"; done

# 5) Lambda 함수와 로그 그룹
FNS=$(q aws lambda list-functions --query "Functions[?starts_with(FunctionName,'$P-')].FunctionName")
for f in $FNS; do aws lambda delete-function --function-name "$f"; log "함수 삭제: $f"; done

# 6) 경보·메트릭 필터·로그 그룹(Lambda·EventBridge·Flow Logs·CloudTrail 전달)
ALARMS=$(q aws cloudwatch describe-alarms --alarm-name-prefix "$P-" --query 'MetricAlarms[].AlarmName')
# shellcheck disable=SC2086
nz "$ALARMS" && aws cloudwatch delete-alarms --alarm-names $ALARMS
# 공용 CloudTrail 로그 그룹(6장)에 만든 본인 메트릭 필터만 지운다. 로그 그룹은 공용이므로 남긴다.
if aws logs describe-log-groups --log-group-name-prefix "$LAB_CT_LOG_GROUP" --query 'logGroups[0].logGroupName' --output text 2>/dev/null \
    | grep -qx "$LAB_CT_LOG_GROUP"; then
  MFS=$(q aws logs describe-metric-filters --log-group-name "$LAB_CT_LOG_GROUP" --filter-name-prefix "$P-" --query 'metricFilters[].filterName')
  for m in $MFS; do aws logs delete-metric-filter --log-group-name "$LAB_CT_LOG_GROUP" --filter-name "$m"; log "메트릭 필터 삭제: $m"; done
fi
LGS=$(q aws logs describe-log-groups --query "logGroups[?starts_with(logGroupName,'/aws/lambda/$P-') \
  || starts_with(logGroupName,'/aws/events/$P-') || starts_with(logGroupName,'/aws/vendedlogs/states/$P-') \
  || starts_with(logGroupName,'$P-') || logGroupName=='aws-cloudtrail-logs-$P'].logGroupName")
for g in $LGS; do aws logs delete-log-group --log-group-name "$g"; log "로그 그룹 삭제: $g"; done

# 7) SNS 주제(구독도 함께 삭제됨)
TOPICS=$(q aws sns list-topics --query "Topics[?contains(TopicArn,':$P-')].TopicArn")
for t in $TOPICS; do aws sns delete-topic --topic-arn "$t"; log "SNS 주제 삭제: ${t##*:}"; done

# 7-1) SQS 큐(8장 11.3 DLQ)
QUEUES=$(q aws sqs list-queues --queue-name-prefix "$P-" --query 'QueueUrls')
for u in $QUEUES; do aws sqs delete-queue --queue-url "$u"; log "SQS 큐 삭제: ${u##*/}"; done

# 8) WAF IP Set(웹 ACL 규칙이 참조 중이면 실패 → 웹 ACL에서 규칙을 먼저 제거한 뒤 다시 실행)
IPSETS=$(q aws wafv2 list-ip-sets --scope REGIONAL --query "IPSets[?starts_with(Name,'$P-')].[Name,Id]")
while read -r name id; do
  [ -n "${name:-}" ] || continue
  LOCK=$(q aws wafv2 get-ip-set --scope REGIONAL --name "$name" --id "$id" --query LockToken)
  aws wafv2 delete-ip-set --scope REGIONAL --name "$name" --id "$id" --lock-token "$LOCK" \
    && log "IP Set 삭제: $name" || warn "IP Set $name 삭제 실패(웹 ACL 규칙에서 먼저 제거한다)"
done <<< "$IPSETS"

# 9) GuardDuty 본인 위협 IP 목록(탐지기는 공유이므로 그대로 둔다)
DET=$(q aws guardduty list-detectors --query 'DetectorIds[0]')
if nz "$DET"; then
  TIS=$(q aws guardduty list-threat-intel-sets --detector-id "$DET" --query 'ThreatIntelSetIds')
  for id in $TIS; do
    name=$(q aws guardduty get-threat-intel-set --detector-id "$DET" --threat-intel-set-id "$id" --query Name)
    if [[ "$name" == "$P-"* ]]; then
      aws guardduty delete-threat-intel-set --detector-id "$DET" --threat-intel-set-id "$id"; log "위협 IP 목록 삭제: $name"
    fi
  done
fi

# 9-1) 16장(심화) Macie 사용자 지정 식별자·실행 중 작업, KMS 키(Macie 자체는 공유이므로 그대로 둔다)
if aws macie2 get-macie-session >/dev/null 2>&1; then
  JOBS=$(q aws macie2 list-classification-jobs --query "items[?starts_with(name,'$P-') && (jobStatus=='RUNNING' || jobStatus=='PAUSED' || jobStatus=='IDLE')].jobId")
  for j in $JOBS; do aws macie2 update-classification-job --job-id "$j" --job-status CANCELLED; log "Macie 작업 취소: $j"; done
  CDIS=$(q aws macie2 list-custom-data-identifiers --query "items[?starts_with(name,'$P-')].id")
  for c in $CDIS; do aws macie2 delete-custom-data-identifier --id "$c"; log "Macie 사용자 지정 식별자 삭제: $c"; done
fi
KEYS=$(q aws kms list-aliases --query "Aliases[?starts_with(AliasName,'alias/$P-')].[AliasName,TargetKeyId]")
while read -r alias key; do
  [ -n "${alias:-}" ] || continue
  aws kms delete-alias --alias-name "$alias"
  aws kms schedule-key-deletion --key-id "$key" --pending-window-in-days 7 >/dev/null
  log "KMS 키 삭제 예약(7일): $alias"
done <<< "$KEYS"

# 10) DynamoDB 테이블, 증거 스냅샷
TABLES=$(q aws dynamodb list-tables --query "TableNames[?starts_with(@,'$P-')]")
for t in $TABLES; do aws dynamodb delete-table --table-name "$t" >/dev/null; log "테이블 삭제: $t"; done
SNAPS=$(q aws ec2 describe-snapshots --owner-ids self --filters "Name=tag:Owner,Values=$LAB_OWNER" \
  --query "Snapshots[?Tags[?Key=='Name' && starts_with(Value,'$P-')]].SnapshotId")
for s in $SNAPS; do aws ec2 delete-snapshot --snapshot-id "$s"; log "스냅샷 삭제: $s"; done

# 11) Config 규칙, Flow Log, 이전 판의 개인 Trail(공용 Trail은 이름이 접두어로 시작하지 않으므로 대상이 아니다)
CRULES=$(q aws configservice describe-config-rules --query "ConfigRules[?starts_with(ConfigRuleName,'$P-')].ConfigRuleName")
for c in $CRULES; do aws configservice delete-config-rule --config-rule-name "$c"; log "Config 규칙 삭제: $c"; done
FLS=$(q aws ec2 describe-flow-logs --filter "Name=tag:Owner,Values=$LAB_OWNER" "Name=tag:Name,Values=$P-*" --query 'FlowLogs[].FlowLogId')
# shellcheck disable=SC2086
nz "$FLS" && aws ec2 delete-flow-logs --flow-log-ids $FLS >/dev/null && log "Flow Log 삭제: $FLS"
TRAILS=$(q aws cloudtrail describe-trails --query "trailList[?starts_with(Name,'$P-') && HomeRegion=='$LAB_REGION'].TrailARN")
for t in $TRAILS; do aws cloudtrail delete-trail --name "$t"; log "Trail 삭제: ${t##*/}"; done

# 12) IAM 역할·인스턴스 프로필·실습 사용자
ROLES=$(q aws iam list-roles --query "Roles[?starts_with(RoleName,'$P-')].RoleName")
for r in $ROLES; do
  for prof in $(q aws iam list-instance-profiles-for-role --role-name "$r" --query 'InstanceProfiles[].InstanceProfileName'); do
    aws iam remove-role-from-instance-profile --instance-profile-name "$prof" --role-name "$r"
  done
  for arn in $(q aws iam list-attached-role-policies --role-name "$r" --query 'AttachedPolicies[].PolicyArn'); do
    aws iam detach-role-policy --role-name "$r" --policy-arn "$arn"
  done
  for pol in $(q aws iam list-role-policies --role-name "$r" --query 'PolicyNames'); do
    aws iam delete-role-policy --role-name "$r" --policy-name "$pol"
  done
  aws iam delete-role --role-name "$r"; log "역할 삭제: $r"
done
# 고객 관리형 정책(이름이 접두어로 시작하는 것만. contains를 쓰면 ys-secops-가 kys-secops- 정책까지 잡는다)
POLS=$(q aws iam list-policies --scope Local --query "Policies[?starts_with(PolicyName,'$P-')].Arn")
for arn in $POLS; do
  for v in $(q aws iam list-policy-versions --policy-arn "$arn" --query 'Versions[?!IsDefaultVersion].VersionId'); do
    aws iam delete-policy-version --policy-arn "$arn" --version-id "$v"
  done
  aws iam delete-policy --policy-arn "$arn" && log "정책 삭제: ${arn##*/}" || warn "정책 ${arn##*/} 삭제 실패(다른 주체에 연결됨)"
done
PROFS=$(q aws iam list-instance-profiles --query "InstanceProfiles[?starts_with(InstanceProfileName,'$P-')].InstanceProfileName")
for prof in $PROFS; do aws iam delete-instance-profile --instance-profile-name "$prof"; done
# 이전 판 10장의 실습 사용자. 교육용 계정은 IAM 사용자 관리가 막혀 있을 수 있으므로 실패해도 멈추지 않는다.
if USERS=$(q aws iam list-users --query "Users[?starts_with(UserName,'$P-')].UserName" 2>/dev/null); then
  for u in $USERS; do
    KEYS_U=$(q aws iam list-access-keys --user-name "$u" --query 'AccessKeyMetadata[].AccessKeyId' 2>/dev/null) || KEYS_U=""
    for k in $KEYS_U; do
      aws iam delete-access-key --user-name "$u" --access-key-id "$k" || warn "키 삭제 실패: $u/$k(강사에게 알린다)"
    done
    if aws iam delete-user --user-name "$u"; then log "실습 사용자 삭제: $u"; else warn "사용자 삭제 실패: $u(강사에게 알린다)"; fi
  done
else
  warn "IAM 사용자 조회 권한이 없어 건너뛴다"
fi

# 13) 테스트 EC2·보안 그룹·키·네트워크·버킷
INSTS=$(q aws ec2 describe-instances --filters "Name=tag:Owner,Values=$LAB_OWNER" "Name=tag:Name,Values=$P-*" \
  "Name=instance-state-name,Values=pending,running,stopping,stopped" --query 'Reservations[].Instances[].InstanceId')
if nz "$INSTS"; then
  # shellcheck disable=SC2086
  aws ec2 terminate-instances --instance-ids $INSTS >/dev/null
  # shellcheck disable=SC2086
  aws ec2 wait instance-terminated --instance-ids $INSTS; log "EC2 종료: $INSTS"
fi
aws ec2 delete-key-pair --key-name "$P-key" >/dev/null 2>&1 || true
rm -f "$LAB_HOME/$P-key.pem" "$LAB_HOME/ssh_config" "$LAB_HOME/known_hosts"
VPC=$(vpc_id vpc)
if nz "$VPC"; then
  for i in $(seq 1 10); do   # Lambda·엔드포인트의 ENI는 삭제 요청 후 몇 분 뒤에 사라진다
    ENIS=$(q aws ec2 describe-network-interfaces --filters "Name=vpc-id,Values=$VPC" --query 'NetworkInterfaces[].NetworkInterfaceId')
    nz "$ENIS" || break
    (( i < 10 )) || die "VPC에 ENI가 남아 있다($ENIS). 콘솔에서 사용처를 확인해 정리한 뒤 다시 실행한다"
    log "남은 ENI가 있어 30초 기다린다($i/10): $ENIS"; sleep 30
  done
  SGS=$(q aws ec2 describe-security-groups --filters "Name=vpc-id,Values=$VPC" --query "SecurityGroups[?GroupName!='default'].GroupId")
  for sg in $SGS; do   # 서로 참조하는 규칙이 있으면 먼저 비운다
    aws ec2 revoke-security-group-ingress --group-id "$sg" --ip-permissions \
      "$(aws ec2 describe-security-groups --group-ids "$sg" --query 'SecurityGroups[0].IpPermissions' --output json)" >/dev/null 2>&1 || true
  done
  for sg in $SGS; do aws ec2 delete-security-group --group-id "$sg"; log "보안 그룹 삭제: $sg"; done
  IGWS=$(q aws ec2 describe-internet-gateways --filters "Name=attachment.vpc-id,Values=$VPC" --query 'InternetGateways[].InternetGatewayId')
  for igw in $IGWS; do
    aws ec2 detach-internet-gateway --internet-gateway-id "$igw" --vpc-id "$VPC"
    aws ec2 delete-internet-gateway --internet-gateway-id "$igw"
  done
  SUBS=$(q aws ec2 describe-subnets --filters "Name=vpc-id,Values=$VPC" --query 'Subnets[].SubnetId')
  for s in $SUBS; do aws ec2 delete-subnet --subnet-id "$s"; done
  RTS=$(q aws ec2 describe-route-tables --filters "Name=vpc-id,Values=$VPC" --query 'RouteTables[?!(Associations[?Main==`true`])].RouteTableId')
  for rt in $RTS; do aws ec2 delete-route-table --route-table-id "$rt"; done
  aws ec2 delete-vpc --vpc-id "$VPC"; log "VPC 삭제: $VPC"
fi
BUCKETS=$(q aws s3api list-buckets --query "Buckets[?starts_with(Name,'$P-')].Name")
for b in $BUCKETS; do empty_bucket "$b"; aws s3api delete-bucket --bucket "$b"; log "버킷 삭제: $b"; done

rm -f "$STATE"
"$BIN/lab-env-refresh.sh"
echo "== 남은 본인 태그 리소스(삭제 반영 지연 가능) =="
aws resourcegroupstaggingapi get-resources --tag-filters Key=Owner,Values="$LAB_OWNER" \
  --query "ResourceTagMappingList[?Tags[?Key=='Name' && starts_with(Value,'$P-')]].ResourceARN" --output text
log "정리 완료. ~/.aws/config에 이전 판의 response-lab·leaked-lab 프로필이 있으면 직접 지운다. 공유 서비스와 공용 Trail은 대표 교육생이 정리한다"
