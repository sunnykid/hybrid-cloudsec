#!/bin/bash
# 내 리소스 중 요금이 계속 붙거나 다른 교육생에게 영향을 줄 수 있는 항목을 한 화면에 보여 준다.
# 수업 끝에 "실행 중 EC2", "활성 EventBridge 규칙", "활성 위협 IP 목록", "실행 중 Step Functions"가 모두 "없음"인지 확인한다.
# 조회에 실패한 항목은 "조회 실패"로 표시하고 나머지를 계속 보여 준 뒤, 종료 코드 1로 끝낸다(“없음”으로 판단하지 않는다).
source "$(dirname "$0")/lab-common.sh"
row() { printf '%-30s %s\n' "$1" "$2"; }
show() {   # 제목 조회명령...
  local title=$1 value; shift
  if value=$(q "$@" 2>/dev/null); then
    if nz "$value"; then row "$title" "$(tr '\t\n' '  ' <<< "$value")"; else row "$title" "없음"; fi
  else
    row "$title" "조회 실패"; FAILED+=("$title 조회")
  fi
}
echo "== 매일 종료 시 '없음'이어야 하는 항목 =="
show "실행 중 EC2" aws ec2 describe-instances --filters "Name=tag:Owner,Values=$LAB_OWNER" "Name=tag:Name,Values=$P-*" \
  Name=instance-state-name,Values=pending,running --query 'Reservations[].Instances[].Tags[?Key==`Name`]|[].Value'
show "활성 EventBridge 규칙" aws events list-rules --name-prefix "$P-" --query "Rules[?State=='ENABLED'].Name"
threat_lists() {
  local det tis id ns name status ti=""
  det=$(q aws guardduty list-detectors --query 'DetectorIds[0]')
  nz "$det" || { echo "없음(탐지기 없음)"; return 0; }
  tis=$(q aws guardduty list-threat-intel-sets --detector-id "$det" --query 'ThreatIntelSetIds')
  for id in $tis; do
    ns=$(q aws guardduty get-threat-intel-set --detector-id "$det" --threat-intel-set-id "$id" --query "[Name,Status]")
    read -r name status <<< "$ns"
    if [[ "$name" == "$P-"* && "$status" == ACTIVE ]]; then ti="$ti $name"; fi
  done
  echo "${ti:-없음}"
}
running_executions() {
  local sms sm n running=""
  sms=$(q aws stepfunctions list-state-machines --query "stateMachines[?starts_with(name,'$P-')].stateMachineArn")
  for sm in $sms; do
    n=$(q aws stepfunctions list-executions --state-machine-arn "$sm" --status-filter RUNNING --query 'length(executions)')
    if [ "${n:-0}" != 0 ]; then running="$running ${sm##*:}($n)"; fi
  done
  echo "${running:-없음}"
}
show_fn() {   # 제목 함수 : 함수를 set -e가 살아 있는 하위 셸에서 실행한다(if 조건 안에서는 -e가 꺼지므로 쓰지 않는다)
  local title=$1 v rc; shift
  set +e
  v=$(set -e; "$@" 2>/dev/null)
  rc=$?
  set -e
  if [ "$rc" -eq 0 ]; then row "$title" "$v"; else row "$title" "조회 실패"; FAILED+=("$title 조회"); fi
}
show_fn "활성 위협 IP 목록(6장)" threat_lists
show_fn "실행 중 Step Functions" running_executions

echo "== 과정 종료(lab-destroy.sh)까지 남는 항목 =="
show "중지된 EC2" aws ec2 describe-instances --filters "Name=tag:Owner,Values=$LAB_OWNER" "Name=tag:Name,Values=$P-*" \
  Name=instance-state-name,Values=stopping,stopped --query 'Reservations[].Instances[].Tags[?Key==`Name`]|[].Value'
show "개인 Trail(이전 판)" aws cloudtrail describe-trails --query "trailList[?starts_with(Name,'$P-')].Name"
call aws logs describe-log-groups --log-group-name-prefix "$LAB_CT_LOG_GROUP" --query 'logGroups[0].logGroupName'
if [ -n "$ERR" ]; then
  row "메트릭 필터(공용 로그 그룹)" "조회 실패($ERR)"; FAILED+=("공용 로그 그룹 조회")
elif [ "$OUT" = "$LAB_CT_LOG_GROUP" ]; then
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
show "KMS 키 별칭" aws kms list-aliases --query "Aliases[?starts_with(AliasName,'alias/$P-')].AliasName"
echo "※ 중지된 EC2의 EBS, 로그 저장, 스냅샷에는 소액 요금이 계속 붙는다. 공유 서비스(GuardDuty·Security Hub·Config·공용 Trail) 상태는 shared-check.sh 로 본다."
if [ "${#FAILED[@]}" -gt 0 ]; then
  log "조회하지 못한 항목 ${#FAILED[@]}건: $(IFS=,; echo "${FAILED[*]}"). 위 결과만으로 정리 완료를 판단하지 않는다"
  exit 1
fi
