#!/bin/bash
# 과정 종료 시 실행(12장 10.3). 이 과정에서 만든 내 리소스(이름이 "$LAB_PREFIX-"로 시작하거나 Owner 태그가 본인)를 의존성 순서대로 삭제한다.
# 공유 서비스(GuardDuty 탐지기·Security Hub·Config 기록기·Macie)와 계정 공용 Trail·로그 그룹은 건드리지 않는다.
# 대표 교육생이 모든 교육생의 정리가 끝난 뒤 따로 정리한다.
# 단계마다 따로 실행한다. 한 단계가 실패해도 나머지 단계는 계속하고, 끝에 실패 목록을 출력하며 종료 코드 1로 끝낸다.
# 실패한 단계는 원인을 해결한 뒤 이 스크립트를 다시 실행하면 남은 리소스만 다시 처리한다.
source "$(dirname "$0")/lab-common.sh"
BIN=$(dirname "$0")
warn() { log "경고: $*"; }

echo "== 삭제 대상 =="
run "삭제 전 상태 조회(lab-status.sh)" "$BIN/lab-status.sh"
read -r -p "모두 삭제하려면 접두어 '$P' 를 입력한다: " ANSWER
[ "$ANSWER" = "$P" ] || die "취소했다"

# 1) 신규 트리거 차단: 규칙 비활성화, 진행 중 실행 중지
stop_triggers() {
  local rules r sms sm exs ex
  rules=$(my_rules)
  for r in $rules; do aws events disable-rule --name "$r"; done
  sms=$(q aws stepfunctions list-state-machines --query "stateMachines[?starts_with(name,'$P-')].stateMachineArn")
  for sm in $sms; do
    exs=$(q aws stepfunctions list-executions --state-machine-arn "$sm" --status-filter RUNNING --query 'executions[].executionArn')
    for ex in $exs; do aws stepfunctions stop-execution --execution-arn "$ex" --cause "lab-destroy" >/dev/null; log "실행 중지: $ex"; done
  done
}

# 2) 테스트 EC2가 격리 상태면 원래 보안 그룹으로 복구(삭제 전에 ENI 의존성을 없앤다)
unquarantine() {
  local inst qsg tsg eni groups_now
  inst=$(inst_id test); qsg=$(sg_id quarantine); tsg=$(sg_id test-sg)
  if ! { nz "$inst" && nz "$qsg" && nz "$tsg"; }; then return 0; fi
  eni=$(q aws ec2 describe-instances --instance-ids "$inst" --query 'Reservations[0].Instances[0].NetworkInterfaces[0].NetworkInterfaceId')
  groups_now=$(q aws ec2 describe-network-interfaces --network-interface-ids "$eni" --query 'NetworkInterfaces[0].Groups[].GroupId')
  if [[ " $groups_now " == *" $qsg "* ]]; then
    aws ec2 modify-network-interface-attribute --network-interface-id "$eni" --groups "$tsg"
    log "격리 해제: $eni → $tsg"
  fi
}

# 3) EventBridge 대상·규칙
delete_rules() {
  local rules r ids
  rules=$(my_rules)
  for r in $rules; do
    ids=$(q aws events list-targets-by-rule --rule "$r" --query 'Targets[].Id')
    # shellcheck disable=SC2086
    if nz "$ids"; then aws events remove-targets --rule "$r" --ids $ids >/dev/null; fi
    aws events delete-rule --name "$r"; log "규칙 삭제: $r"
  done
}

# 4) Step Functions 상태 머신
delete_state_machines() {
  local sms sm
  sms=$(q aws stepfunctions list-state-machines --query "stateMachines[?starts_with(name,'$P-')].stateMachineArn")
  for sm in $sms; do aws stepfunctions delete-state-machine --state-machine-arn "$sm"; log "상태 머신 삭제: ${sm##*:}"; done
}

# 5) Lambda 함수
delete_functions() {
  local fns f
  fns=$(q aws lambda list-functions --query "Functions[?starts_with(FunctionName,'$P-')].FunctionName")
  for f in $fns; do aws lambda delete-function --function-name "$f"; log "함수 삭제: $f"; done
}

# 6) 경보·메트릭 필터·로그 그룹(Lambda·EventBridge·Flow Logs·이전 판 CloudTrail 전달)
delete_logs() {
  local alarms mfs m lgs g
  alarms=$(q aws cloudwatch describe-alarms --alarm-name-prefix "$P-" --query 'MetricAlarms[].AlarmName')
  # shellcheck disable=SC2086
  if nz "$alarms"; then aws cloudwatch delete-alarms --alarm-names $alarms; log "경보 삭제: $alarms"; fi
  # 공용 CloudTrail 로그 그룹(6장)에 만든 본인 메트릭 필터만 지운다. 로그 그룹은 공용이므로 남긴다.
  call aws logs describe-log-groups --log-group-name-prefix "$LAB_CT_LOG_GROUP" --query 'logGroups[0].logGroupName'
  if [ -n "$ERR" ]; then log "공용 로그 그룹 조회 실패: $ERR"; return 1; fi
  if [ "$OUT" = "$LAB_CT_LOG_GROUP" ]; then
    mfs=$(q aws logs describe-metric-filters --log-group-name "$LAB_CT_LOG_GROUP" --filter-name-prefix "$P-" --query 'metricFilters[].filterName')
    for m in $mfs; do aws logs delete-metric-filter --log-group-name "$LAB_CT_LOG_GROUP" --filter-name "$m"; log "메트릭 필터 삭제: $m"; done
  fi
  lgs=$(q aws logs describe-log-groups --query "logGroups[?starts_with(logGroupName,'/aws/lambda/$P-') \
    || starts_with(logGroupName,'/aws/events/$P-') || starts_with(logGroupName,'/aws/vendedlogs/states/$P-') \
    || starts_with(logGroupName,'$P-') || logGroupName=='aws-cloudtrail-logs-$P'].logGroupName")
  for g in $lgs; do aws logs delete-log-group --log-group-name "$g"; log "로그 그룹 삭제: $g"; done
}

# 7) SNS 주제(구독도 함께 삭제됨), SQS 큐(8장 11.3 DLQ)
delete_messaging() {
  local topics t queues u
  topics=$(q aws sns list-topics --query "Topics[?contains(TopicArn,':$P-')].TopicArn")
  for t in $topics; do aws sns delete-topic --topic-arn "$t"; log "SNS 주제 삭제: ${t##*:}"; done
  queues=$(q aws sqs list-queues --queue-name-prefix "$P-" --query 'QueueUrls')
  for u in $queues; do aws sqs delete-queue --queue-url "$u"; log "SQS 큐 삭제: ${u##*/}"; done
}

# 8) WAF IP Set(웹 ACL 규칙이 참조 중이면 실패 → 웹 ACL에서 규칙을 먼저 제거한 뒤 다시 실행)
delete_ipsets() {
  local ipsets name id lock rc=0
  ipsets=$(q aws wafv2 list-ip-sets --scope REGIONAL --query "IPSets[?starts_with(Name,'$P-')].[Name,Id]")
  while read -r name id; do
    [ -n "${name:-}" ] || continue
    lock=$(q aws wafv2 get-ip-set --scope REGIONAL --name "$name" --id "$id" --query LockToken)
    if aws wafv2 delete-ip-set --scope REGIONAL --name "$name" --id "$id" --lock-token "$lock"; then
      log "IP Set 삭제: $name"
    else
      warn "IP Set $name 삭제 실패(웹 ACL 규칙에서 먼저 제거한다)"; rc=1
    fi
  done <<< "$ipsets"
  return "$rc"
}

# 9) GuardDuty 본인 위협 IP 목록(탐지기는 공유이므로 그대로 둔다)
delete_threat_lists() {
  local det tis id name
  det=$(q aws guardduty list-detectors --query 'DetectorIds[0]')
  if ! nz "$det"; then return 0; fi
  tis=$(q aws guardduty list-threat-intel-sets --detector-id "$det" --query 'ThreatIntelSetIds')
  for id in $tis; do
    name=$(q aws guardduty get-threat-intel-set --detector-id "$det" --threat-intel-set-id "$id" --query Name)
    if [[ "$name" == "$P-"* ]]; then
      aws guardduty delete-threat-intel-set --detector-id "$det" --threat-intel-set-id "$id"; log "위협 IP 목록 삭제: $name"
    fi
  done
}

# 9-1) Macie 사용자 지정 식별자·실행 중 작업(Macie 자체는 공유이므로 그대로 둔다), KMS 키
delete_macie_kms() {
  local jobs j cdis c keys alias key
  call aws macie2 get-macie-session --query status
  if [ -z "$ERR" ]; then
    jobs=$(q aws macie2 list-classification-jobs --query "items[?starts_with(name,'$P-') && (jobStatus=='RUNNING' || jobStatus=='PAUSED' || jobStatus=='IDLE')].jobId")
    for j in $jobs; do aws macie2 update-classification-job --job-id "$j" --job-status CANCELLED; log "Macie 작업 취소: $j"; done
    cdis=$(q aws macie2 list-custom-data-identifiers --query "items[?starts_with(name,'$P-')].id")
    for c in $cdis; do aws macie2 delete-custom-data-identifier --id "$c"; log "Macie 사용자 지정 식별자 삭제: $c"; done
  elif [ "$ERR" != "미활성" ]; then
    log "Macie 상태 조회 실패: $ERR"; return 1
  fi
  keys=$(q aws kms list-aliases --query "Aliases[?starts_with(AliasName,'alias/$P-')].[AliasName,TargetKeyId]")
  while read -r alias key; do
    [ -n "${alias:-}" ] || continue
    aws kms delete-alias --alias-name "$alias"
    aws kms schedule-key-deletion --key-id "$key" --pending-window-in-days 7 >/dev/null
    log "KMS 키 삭제 예약(7일): $alias"
  done <<< "$keys"
}

# 10) DynamoDB 테이블, 증거 스냅샷
delete_tables_snapshots() {
  local tables t snaps s
  tables=$(q aws dynamodb list-tables --query "TableNames[?starts_with(@,'$P-')]")
  for t in $tables; do aws dynamodb delete-table --table-name "$t" >/dev/null; log "테이블 삭제: $t"; done
  snaps=$(q aws ec2 describe-snapshots --owner-ids self --filters "Name=tag:Owner,Values=$LAB_OWNER" \
    --query "Snapshots[?Tags[?Key=='Name' && starts_with(Value,'$P-')]].SnapshotId")
  for s in $snaps; do aws ec2 delete-snapshot --snapshot-id "$s"; log "스냅샷 삭제: $s"; done
}

# 11) Config 규칙, Flow Log, 이전 판의 개인 Trail(공용 Trail은 이름이 접두어로 시작하지 않으므로 대상이 아니다)
delete_audit() {
  local crules c fls trails t
  crules=$(q aws configservice describe-config-rules --query "ConfigRules[?starts_with(ConfigRuleName,'$P-')].ConfigRuleName")
  for c in $crules; do aws configservice delete-config-rule --config-rule-name "$c"; log "Config 규칙 삭제: $c"; done
  fls=$(q aws ec2 describe-flow-logs --filter "Name=tag:Owner,Values=$LAB_OWNER" "Name=tag:Name,Values=$P-*" --query 'FlowLogs[].FlowLogId')
  # shellcheck disable=SC2086
  if nz "$fls"; then aws ec2 delete-flow-logs --flow-log-ids $fls >/dev/null; log "Flow Log 삭제: $fls"; fi
  trails=$(q aws cloudtrail describe-trails --query "trailList[?starts_with(Name,'$P-') && HomeRegion=='$LAB_REGION'].TrailARN")
  for t in $trails; do aws cloudtrail delete-trail --name "$t"; log "Trail 삭제: ${t##*/}"; done
}

# 12) IAM 역할·고객 관리형 정책·인스턴스 프로필
delete_iam() {
  local roles r prof arn pol pols v profs rc=0
  roles=$(q aws iam list-roles --query "Roles[?starts_with(RoleName,'$P-')].RoleName")
  for r in $roles; do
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
  pols=$(q aws iam list-policies --scope Local --query "Policies[?starts_with(PolicyName,'$P-')].Arn")
  for arn in $pols; do
    for v in $(q aws iam list-policy-versions --policy-arn "$arn" --query 'Versions[?!IsDefaultVersion].VersionId'); do
      aws iam delete-policy-version --policy-arn "$arn" --version-id "$v"
    done
    if aws iam delete-policy --policy-arn "$arn"; then log "정책 삭제: ${arn##*/}"; else warn "정책 ${arn##*/} 삭제 실패(다른 주체에 연결됨)"; rc=1; fi
  done
  profs=$(q aws iam list-instance-profiles --query "InstanceProfiles[?starts_with(InstanceProfileName,'$P-')].InstanceProfileName")
  for prof in $profs; do aws iam delete-instance-profile --instance-profile-name "$prof"; done
  return "$rc"
}

# 12-1) 이전 판 10장의 실습 사용자. 교육용 계정은 IAM 사용자 관리가 막혀 있을 수 있다(조회 거부는 실패 목록에 넣지 않는다).
delete_old_users() {
  local users u keys_u k
  if ! users=$(q aws iam list-users --query "Users[?starts_with(UserName,'$P-')].UserName" 2>/dev/null); then
    warn "IAM 사용자 조회 권한이 없어 건너뛴다(이전 판 실습 사용자가 있다면 강사에게 알린다)"; return 0
  fi
  for u in $users; do
    keys_u=$(q aws iam list-access-keys --user-name "$u" --query 'AccessKeyMetadata[].AccessKeyId' 2>/dev/null) || keys_u=""
    for k in $keys_u; do
      aws iam delete-access-key --user-name "$u" --access-key-id "$k" || warn "키 삭제 실패: $u/$k(강사에게 알린다)"
    done
    if aws iam delete-user --user-name "$u"; then log "실습 사용자 삭제: $u"; else warn "사용자 삭제 실패: $u(강사에게 알린다)"; fi
  done
}

# 13) 테스트 EC2·키 페어
delete_instances() {
  local insts
  insts=$(q aws ec2 describe-instances --filters "Name=tag:Owner,Values=$LAB_OWNER" "Name=tag:Name,Values=$P-*" \
    "Name=instance-state-name,Values=pending,running,stopping,stopped" --query 'Reservations[].Instances[].InstanceId')
  if nz "$insts"; then
    # shellcheck disable=SC2086
    aws ec2 terminate-instances --instance-ids $insts >/dev/null
    # shellcheck disable=SC2086
    aws ec2 wait instance-terminated --instance-ids $insts; log "EC2 종료: $insts"
  fi
  aws ec2 delete-key-pair --key-name "$P-key" >/dev/null 2>&1 || true
  rm -f "${LAB_HOME:?}/${P:?}-key.pem" "${LAB_HOME:?}/ssh_config" "${LAB_HOME:?}/known_hosts"
}

# 14) 학습용 VPC(보안 그룹·인터넷 게이트웨이·서브넷·라우팅 테이블)
delete_network() {
  local vpc i enis sgs sg igws igw subs s rts rt
  vpc=$(vpc_id vpc)
  if ! nz "$vpc"; then return 0; fi
  for i in $(seq 1 10); do   # Lambda·엔드포인트의 ENI는 삭제 요청 후 몇 분 뒤에 사라진다
    enis=$(q aws ec2 describe-network-interfaces --filters "Name=vpc-id,Values=$vpc" --query 'NetworkInterfaces[].NetworkInterfaceId')
    nz "$enis" || break
    (( i < 10 )) || die "VPC에 ENI가 남아 있다($enis). 콘솔에서 사용처를 확인해 정리한 뒤 다시 실행한다"
    log "남은 ENI가 있어 30초 기다린다($i/10): $enis"; sleep 30
  done
  sgs=$(q aws ec2 describe-security-groups --filters "Name=vpc-id,Values=$vpc" --query "SecurityGroups[?GroupName!='default'].GroupId")
  for sg in $sgs; do   # 서로 참조하는 규칙이 있으면 먼저 비운다
    aws ec2 revoke-security-group-ingress --group-id "$sg" --ip-permissions \
      "$(aws ec2 describe-security-groups --group-ids "$sg" --query 'SecurityGroups[0].IpPermissions' --output json)" >/dev/null 2>&1 || true
  done
  for sg in $sgs; do aws ec2 delete-security-group --group-id "$sg"; log "보안 그룹 삭제: $sg"; done
  igws=$(q aws ec2 describe-internet-gateways --filters "Name=attachment.vpc-id,Values=$vpc" --query 'InternetGateways[].InternetGatewayId')
  for igw in $igws; do
    aws ec2 detach-internet-gateway --internet-gateway-id "$igw" --vpc-id "$vpc"
    aws ec2 delete-internet-gateway --internet-gateway-id "$igw"
  done
  subs=$(q aws ec2 describe-subnets --filters "Name=vpc-id,Values=$vpc" --query 'Subnets[].SubnetId')
  for s in $subs; do aws ec2 delete-subnet --subnet-id "$s"; done
  rts=$(q aws ec2 describe-route-tables --filters "Name=vpc-id,Values=$vpc" --query 'RouteTables[?!(Associations[?Main==`true`])].RouteTableId')
  for rt in $rts; do aws ec2 delete-route-table --route-table-id "$rt"; done
  aws ec2 delete-vpc --vpc-id "$vpc"; log "VPC 삭제: $vpc"
}

# 15) 실습 버킷
delete_buckets() {
  local buckets b
  buckets=$(q aws s3api list-buckets --query "Buckets[?starts_with(Name,'$P-')].Name")
  for b in $buckets; do empty_bucket "$b"; aws s3api delete-bucket --bucket "$b"; log "버킷 삭제: $b"; done
}

run "1) 신규 트리거 차단(규칙 비활성화·실행 중지)" stop_triggers
run "2) 테스트 EC2 격리 해제" unquarantine
run "3) EventBridge 대상·규칙 삭제" delete_rules
run "4) Step Functions 상태 머신 삭제" delete_state_machines
run "5) Lambda 함수 삭제" delete_functions
run "6) 경보·메트릭 필터·로그 그룹 삭제" delete_logs
run "7) SNS 주제·SQS 큐 삭제" delete_messaging
run "8) WAF IP Set 삭제" delete_ipsets
run "9) GuardDuty 위협 IP 목록 삭제" delete_threat_lists
run "9-1) Macie 식별자·작업 정리, KMS 키 삭제 예약" delete_macie_kms
run "10) DynamoDB 테이블·증거 스냅샷 삭제" delete_tables_snapshots
run "11) Config 규칙·Flow Log·개인 Trail 삭제" delete_audit
run "12) IAM 역할·정책·인스턴스 프로필 삭제" delete_iam
run "12-1) 이전 판 실습 사용자 정리" delete_old_users
run "13) 테스트 EC2 종료" delete_instances
run "14) 학습용 VPC 삭제" delete_network
run "15) 실습 버킷 삭제" delete_buckets

# 모든 단계가 성공했을 때만 규칙 복구 기록을 지운다
if [ "${#FAILED[@]}" -eq 0 ]; then rm -f "${STATE:?}"; fi
run "환경 변수 갱신(lab-env-refresh.sh)" "$BIN/lab-env-refresh.sh"
echo "== 남은 본인 태그 리소스(삭제 반영 지연 가능) =="
run "남은 태그 리소스 조회" aws resourcegroupstaggingapi get-resources --tag-filters Key=Owner,Values="$LAB_OWNER" \
  --query "ResourceTagMappingList[?Tags[?Key=='Name' && starts_with(Value,'$P-')]].ResourceARN" --output text
finish
log "정리 완료. ~/.aws/config에 이전 판의 response-lab·leaked-lab 프로필이 있으면 직접 지운다. 공유 서비스와 공용 Trail은 대표 교육생이 정리한다"
