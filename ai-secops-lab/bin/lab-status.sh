#!/bin/bash
# 내 리소스 중 요금이 계속 붙거나 다른 교육생에게 영향을 줄 수 있는 항목을 한 화면에 보여 준다.
# 수업 끝에 "실행 중 EC2", "활성 EventBridge 규칙", "활성 위협 IP 목록", "실행 중 Step Functions"가 모두 "없음"인지 확인한다.
source "$(dirname "$0")/lab-common.sh"
show() {   # 제목 조회명령...
  local title=$1 value; shift
  value=$(q "$@") || die "$title 조회 실패. 전체 정리 완료로 판단하지 않는다"
  if nz "$value"; then printf '%-30s %s\n' "$title" "$(tr '\t\n' '  ' <<< "$value")"; else printf '%-30s 없음\n' "$title"; fi
}
echo "== 매일 종료 시 '없음'이어야 하는 항목 =="
show "실행 중 EC2" aws ec2 describe-instances --filters "Name=tag:Owner,Values=$LAB_OWNER" "Name=tag:Name,Values=$P-*" \
  Name=instance-state-name,Values=pending,running --query 'Reservations[].Instances[].Tags[?Key==`Name`]|[].Value'
show "활성 EventBridge 규칙" aws events list-rules --name-prefix "$P-" --query "Rules[?State=='ENABLED'].Name"
DET=$(q aws guardduty list-detectors --query 'DetectorIds[0]')
if nz "$DET"; then
  TI=""
  TIS=$(q aws guardduty list-threat-intel-sets --detector-id "$DET" --query 'ThreatIntelSetIds')
  for id in $TIS; do
    read -r name status < <(q aws guardduty get-threat-intel-set --detector-id "$DET" --threat-intel-set-id "$id" \
      --query "[Name,Status]")
    [[ "$name" == "$P-"* && "$status" == ACTIVE ]] && TI="$TI $name"
  done
  printf '%-30s %s\n' "활성 위협 IP 목록(6장)" "${TI:-없음}"
fi
RUNNING=""
SMS=$(q aws stepfunctions list-state-machines --query "stateMachines[?starts_with(name,'$P-')].stateMachineArn")
for sm in $SMS; do
  n=$(q aws stepfunctions list-executions --state-machine-arn "$sm" --status-filter RUNNING --query 'length(executions)')
  [ "${n:-0}" != 0 ] && RUNNING="$RUNNING ${sm##*:}($n)"
done
printf '%-30s %s\n' "실행 중 Step Functions" "${RUNNING:-없음}"

echo "== 과정 종료(lab-destroy.sh)까지 남는 항목 =="
show "중지된 EC2" aws ec2 describe-instances --filters "Name=tag:Owner,Values=$LAB_OWNER" "Name=tag:Name,Values=$P-*" \
  Name=instance-state-name,Values=stopping,stopped --query 'Reservations[].Instances[].Tags[?Key==`Name`]|[].Value'
show "개인 Trail(이전 판)" aws cloudtrail describe-trails --query "trailList[?starts_with(Name,'$P-')].Name"
if aws logs describe-log-groups --log-group-name-prefix "$LAB_CT_LOG_GROUP" --query 'logGroups[0].logGroupName' --output text 2>/dev/null \
    | grep -qx "$LAB_CT_LOG_GROUP"; then
  show "메트릭 필터(공용 로그 그룹)" aws logs describe-metric-filters --log-group-name "$LAB_CT_LOG_GROUP" \
    --filter-name-prefix "$P-" --query 'metricFilters[].filterName'
fi
show "SQS 큐(8장 DLQ)" aws sqs list-queues --queue-name-prefix "$P-" --query 'QueueUrls'
show "Lambda 함수" aws lambda list-functions --query "Functions[?starts_with(FunctionName,'$P-')].FunctionName"
show "Step Functions" aws stepfunctions list-state-machines --query "stateMachines[?starts_with(name,'$P-')].name"
show "DynamoDB 테이블" aws dynamodb list-tables --query "TableNames[?starts_with(@,'$P-')]"
show "SNS 주제" aws sns list-topics --query "Topics[?contains(TopicArn,':$P-')].TopicArn"
show "CloudWatch 경보" aws cloudwatch describe-alarms --alarm-name-prefix "$P-" --query 'MetricAlarms[].AlarmName'
show "WAF IP Set" aws wafv2 list-ip-sets --scope REGIONAL --query "IPSets[?starts_with(Name,'$P-')].Name"
show "증거 스냅샷" aws ec2 describe-snapshots --owner-ids self --filters "Name=tag:Owner,Values=$LAB_OWNER" \
  --query "Snapshots[?Tags[?Key=='Name' && starts_with(Value,'$P-')]].SnapshotId"
show "S3 버킷" aws s3api list-buckets --query "Buckets[?starts_with(Name,'$P-')].Name"
show "KMS 키 별칭(16장)" aws kms list-aliases --query "Aliases[?starts_with(AliasName,'alias/$P-')].AliasName"
echo "※ 중지된 EC2의 EBS, 로그 저장, 스냅샷에는 소액 요금이 계속 붙는다. 공유 서비스(GuardDuty·Security Hub·Config·공용 Trail) 상태는 shared-check.sh 로 본다."
