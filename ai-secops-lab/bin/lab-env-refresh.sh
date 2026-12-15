#!/bin/bash
# 이름 태그로 내 리소스 ID를 다시 조회해 lab-env.sh와 ssh_config를 새로 쓴다.
# 테스트 EC2를 중지했다 시작하면 공인 IP가 바뀌므로 lab-resume.sh가 마지막에 자동으로 실행한다.
source "$(dirname "$0")/lab-common.sh"
# shellcheck source=/dev/null
[ -f "$LAB_HOME/lab-env.sh" ] && source "$LAB_HOME/lab-env.sh"

put() { if nz "${2:-}"; then export "$1=$2"; else unset "$1"; fi; }
put_query() {
  local key=$1 value; shift
  value=$("$@") || die "$key 조회 실패. 기존 lab-env.sh는 덮어쓰지 않는다"
  put "$key" "$value"
}

# 0장 기본 환경
put LAB_ACCOUNT_ID "$ACCOUNT"
put_query LAB_VPC_ID vpc_id vpc
put_query LAB_SUBNET_ID subnet_id public
put_query LAB_IGW_ID igw_id igw
put_query LAB_RT_ID rt_id public-rt
put_query LAB_TEST_SG_ID sg_id test-sg
put_query LAB_INSTANCE_ID inst_id test
if nz "${LAB_INSTANCE_ID:-}"; then
  put_query LAB_ENI_ID q aws ec2 describe-instances --instance-ids "$LAB_INSTANCE_ID" \
    --query 'Reservations[0].Instances[0].NetworkInterfaces[0].NetworkInterfaceId'
  put_query LAB_VOLUME_ID q aws ec2 describe-instances --instance-ids "$LAB_INSTANCE_ID" \
    --query 'Reservations[0].Instances[0].BlockDeviceMappings[0].Ebs.VolumeId'
  put_query LAB_TEST_PUBLIC_IP q aws ec2 describe-instances --instance-ids "$LAB_INSTANCE_ID" \
    --query 'Reservations[0].Instances[0].PublicIpAddress'
else
  unset LAB_ENI_ID LAB_VOLUME_ID LAB_TEST_PUBLIC_IP
fi
put_query LAB_BUCKET bucket_name check
put LAB_KEY_FILE "$LAB_HOME/$P-key.pem"
put LAB_SSH_CONFIG "$LAB_HOME/ssh_config"
put LAB_EC2_ROLE "$P-ec2-role"

# 2장 이후에 만드는 리소스(없으면 비워 둔다)
put_query LAB_TRAIL_NAME q aws cloudtrail describe-trails --trail-name-list "$LAB_SHARED_TRAIL" --query 'trailList[0].Name'   # 계정 공용 Trail
put_query LAB_DETECTOR_ID q aws guardduty list-detectors --query 'DetectorIds[0]'
put_query LAB_QUARANTINE_SG_ID sg_id quarantine
put_query LAB_TOPIC_ARN q aws sns list-topics --query "Topics[?ends_with(TopicArn, ':$P-alerts')].TopicArn|[0]"
put_query LAB_SFN_ARN q aws stepfunctions list-state-machines \
  --query "stateMachines[?name=='$P-isolation-approval'].stateMachineArn|[0]"
put_query LAB_TABLE_NAME q aws dynamodb list-tables --query "TableNames[?@=='$P-events']|[0]"

lab_save_env

# SSH 설정(테스트 EC2 공인 IP는 시작할 때마다 바뀐다)
if nz "${LAB_TEST_PUBLIC_IP:-}"; then
  cat > "$LAB_HOME/ssh_config" <<EOF
Host test
  HostName ${LAB_TEST_PUBLIC_IP}
  User ubuntu
  IdentityFile ${LAB_HOME}/${P}-key.pem
  IdentitiesOnly yes
  StrictHostKeyChecking accept-new
  UserKnownHostsFile ${LAB_HOME}/known_hosts
  ConnectTimeout 8
EOF
  chmod 600 "$LAB_HOME/ssh_config"
fi
log "lab-env.sh 갱신 완료($(wc -l < "$LAB_HOME/lab-env.sh")개 변수). 현재 셸에 반영: source ~/labs/secops/lab-config.sh"
