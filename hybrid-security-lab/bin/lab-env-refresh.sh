#!/bin/bash
# 이름 태그로 내 리소스 ID를 다시 조회해 lab-env.sh를 새로 쓴다.
# TGW·NAT·Resolver 엔드포인트를 지웠다 다시 만들면 ID가 바뀌므로 lab-resume.sh가 마지막에 자동으로 실행한다.
# 기존 lab-env.sh의 다른 변수(WAF·Verified Access·Terraform 등)는 그대로 유지한다.
# Bastion EIP 주소가 ssh_config와 다르면 ssh_config도 다시 쓴다.
source "$(dirname "$0")/lab-common.sh"
# shellcheck source=/dev/null
[ -f "$LAB_HOME/lab-env.sh" ] && source "$LAB_HOME/lab-env.sh"

put() { if nz "${2:-}"; then export "$1=$2"; else unset "$1"; fi; }
put_query() {
  local key=$1 value; shift
  value=$("$@") || die "$key 조회 실패. 기존 lab-env.sh는 덮어쓰지 않는다"
  put "$key" "$value"
}

# 2장 기본 환경
put_query LAB_ONPREM_VPC_ID vpc_id onprem-vpc
put_query LAB_VPC_A_ID vpc_id workload-a-vpc
put_query LAB_VPC_B_ID vpc_id workload-b-vpc
put_query LAB_SHARED_VPC_ID vpc_id shared-vpc
put_query LAB_ONPREM_PUBLIC_SUBNET_ID subnet_id onprem-public
put_query LAB_ONPREM_SERVER_SUBNET_ID subnet_id onprem-server
put_query LAB_ONPREM_TGW_SUBNET_ID subnet_id onprem-tgw
put_query LAB_VPC_A_TEST_SUBNET_ID subnet_id workload-a-test
put_query LAB_VPC_B_TEST_SUBNET_ID subnet_id workload-b-test
put_query LAB_SHARED_TEST_SUBNET_ID subnet_id shared-test
put_query LAB_VPC_A_TGW_SUBNET_ID subnet_id workload-a-tgw
put_query LAB_VPC_B_TGW_SUBNET_ID subnet_id workload-b-tgw
put_query LAB_SHARED_TGW_SUBNET_ID subnet_id shared-tgw
put_query LAB_ONPREM_PUBLIC_RTB_ID rt_id onprem-public-rt
put_query LAB_ONPREM_PRIVATE_RTB_ID rt_id onprem-server-rt
put_query LAB_VPC_A_PRIVATE_RTB_ID rt_id workload-a-test-rt
put_query LAB_VPC_B_PRIVATE_RTB_ID rt_id workload-b-test-rt
put_query LAB_SHARED_PRIVATE_RTB_ID rt_id shared-test-rt
put_query LAB_ONPREM_IGW_ID igw_id onprem-igw
put_query LAB_BASTION_SG_ID sg_id bastion-sg
put_query LAB_ONPREM_TEST_SG_ID sg_id onprem-test-sg
put_query LAB_VPC_A_TEST_SG_ID sg_id workload-a-test-sg
put_query LAB_VPC_B_TEST_SG_ID sg_id workload-b-test-sg
put_query LAB_SHARED_TEST_SG_ID sg_id shared-test-sg
put_query LAB_BASTION_INSTANCE_ID inst_id onprem-bastion
put_query LAB_BIND_INSTANCE_ID inst_id onprem-bind
put_query LAB_SERVER_INSTANCE_ID inst_id onprem-erp
put_query LAB_CLIENT_INSTANCE_ID inst_id workload-a-client
put_query LAB_VPC_B_INSTANCE_ID inst_id workload-b-client
put_query LAB_SHARED_WEB_INSTANCE_ID inst_id shared-web
eni_of() { nz "${1:-}" || return 0; q aws ec2 describe-instances --instance-ids "$1" \
  --query 'Reservations[0].Instances[0].NetworkInterfaces[0].NetworkInterfaceId'; }
put_query LAB_CLIENT_ENI_ID eni_of "${LAB_CLIENT_INSTANCE_ID:-}"
put_query LAB_SERVER_ENI_ID eni_of "${LAB_SERVER_INSTANCE_ID:-}"
put_query LAB_BASTION_EIP_ALLOC_ID eip_alloc bastion-eip
if nz "${LAB_BASTION_EIP_ALLOC_ID:-}"; then
  put_query LAB_BASTION_PUBLIC_IP q aws ec2 describe-addresses \
  --allocation-ids "$LAB_BASTION_EIP_ALLOC_ID" --query 'Addresses[0].PublicIp'
else
  unset LAB_BASTION_PUBLIC_IP
fi
# ssh_config의 Bastion 주소를 현재 EIP와 맞춘다(EIP가 바뀌었거나 파일이 옛 내용일 때)
if nz "${LAB_BASTION_PUBLIC_IP:-}"; then
  CUR_SSH_IP=$(ssh_config_bastion_ip)
  if [ "$CUR_SSH_IP" != "$LAB_BASTION_PUBLIC_IP" ]; then
    write_ssh_config "$LAB_BASTION_PUBLIC_IP"
    log "ssh_config의 Bastion 주소 갱신: ${CUR_SSH_IP:-없음} → $LAB_BASTION_PUBLIC_IP"
  fi
fi
put LAB_KEY_NAME "$P-key"
put LAB_SSH_KEY_FILE "$LAB_HOME/$P-key.pem"
put LAB_SSH_CONFIG "$LAB_HOME/ssh_config"
if nz "${LAB_DOMAIN:-}"; then   # 본인 하위 도메인 퍼블릭 Hosted Zone(7·8장)
  Z=$(q aws route53 list-hosted-zones-by-name --dns-name "$LAB_DOMAIN" \
    --query "HostedZones[?Name=='${LAB_DOMAIN}.' && Config.PrivateZone==\`false\`].Id|[0]")
  put LAB_HOSTED_ZONE_ID "${Z#/hostedzone/}"
fi

# 2장 TGW
put_query LAB_TGW_ID tgw_id
put_query LAB_ONPREM_TGW_RT_ID tgw_rt_id onprem
put_query LAB_SPOKE_TGW_RT_ID tgw_rt_id spoke
put_query LAB_SHARED_TGW_RT_ID tgw_rt_id shared
put_query LAB_ATTACH_ONPREM_ID tgw_att_id onprem
put_query LAB_ATTACH_A_ID tgw_att_id workload-a
put_query LAB_ATTACH_B_ID tgw_att_id workload-b
put_query LAB_ATTACH_SHARED_ID tgw_att_id shared

# 3장 이후에서 쓰는 이름(2장 17.1의 대응표)
put LAB_CLOUD_VPC_ID              "${LAB_VPC_A_ID:-}"
put LAB_WORKLOAD_VPC_ID           "${LAB_VPC_A_ID:-}"
put LAB_WORKLOAD_ATTACHMENT_ID    "${LAB_ATTACH_A_ID:-}"
put LAB_ONPREM_ATTACHMENT_ID      "${LAB_ATTACH_ONPREM_ID:-}"
put LAB_SHARED_ATTACHMENT_ID      "${LAB_ATTACH_SHARED_ID:-}"
put LAB_WORKLOAD_RT_ID            "${LAB_VPC_A_PRIVATE_RTB_ID:-}"
put LAB_SHARED_RT_ID              "${LAB_SHARED_PRIVATE_RTB_ID:-}"
put LAB_WORKLOAD_CLIENT_SUBNET_ID "${LAB_VPC_A_TEST_SUBNET_ID:-}"
put LAB_BIND_SG_ID                "${LAB_ONPREM_TEST_SG_ID:-}"
put LAB_SERVER_SG_ID              "${LAB_ONPREM_TEST_SG_ID:-}"
export LAB_BIND_PRIVATE_IP=10.10.10.10 LAB_SERVER_PRIVATE_IP=10.10.10.20 LAB_CLIENT_PRIVATE_IP=10.20.10.10

# 3장 Resolver
put LAB_RESOLVER_SUBNET_A_ID   "${LAB_VPC_A_TEST_SUBNET_ID:-}"
put_query LAB_RESOLVER_SUBNET_B_ID subnet_id workload-a-resolver-c
put_query LAB_TGW_SECOND_AZ_SUBNET_ID subnet_id workload-a-tgw-c
put LAB_CREATED_RESOLVER_SUBNET_B_ID   "${LAB_RESOLVER_SUBNET_B_ID:-}"
put LAB_CREATED_TGW_SECOND_AZ_SUBNET_ID "${LAB_TGW_SECOND_AZ_SUBNET_ID:-}"
put_query LAB_RESOLVER_SG_ID sg_id resolver-endpoint-sg
rep() { q aws route53resolver list-resolver-endpoints --filters "Name=Name,Values=$P-$1-endpoint" \
  --query 'ResolverEndpoints[0].Id'; }
put_query LAB_INBOUND_ENDPOINT_ID rep inbound
put_query LAB_OUTBOUND_ENDPOINT_ID rep outbound
put_query LAB_CORP_RULE_ID q aws route53resolver list-resolver-rules --filters "Name=Name,Values=$P-corp-internal-rule" \
  --query 'ResolverRules[0].Id'
if nz "${LAB_CORP_RULE_ID:-}"; then
  put_query LAB_RULE_ASSOC_ID q aws route53resolver list-resolver-rule-associations \
  --filters "Name=ResolverRuleId,Values=$LAB_CORP_RULE_ID" --query 'ResolverRuleAssociations[0].Id'
else
  unset LAB_RULE_ASSOC_ID
fi

# 5장 Security VPC·중앙 Egress
put_query LAB_SECURITY_VPC_ID vpc_id security-vpc
put_query LAB_SECURITY_IGW_ID igw_id security-igw
put_query LAB_SECURITY_PUBLIC_A_ID subnet_id security-public-a
put_query LAB_SECURITY_PUBLIC_C_ID subnet_id security-public-c
put_query LAB_SECURITY_TGW_A_ID subnet_id security-tgw-a
put_query LAB_SECURITY_TGW_C_ID subnet_id security-tgw-c
put_query LAB_SECURITY_PUBLIC_RT_ID rt_id security-public-rt
put_query LAB_SECURITY_TGW_SUBNET_RT_ID rt_id security-tgw-subnet-rt
put_query LAB_NAT_EIP_ALLOCATION_ID eip_alloc central-nat-eip
if nz "${LAB_NAT_EIP_ALLOCATION_ID:-}"; then
  put_query LAB_NAT_PUBLIC_IP q aws ec2 describe-addresses \
  --allocation-ids "$LAB_NAT_EIP_ALLOCATION_ID" --query 'Addresses[0].PublicIp'
else
  unset LAB_NAT_PUBLIC_IP
fi
put_query LAB_NAT_GW_ID nat_id central-nat-a
put_query LAB_SECURITY_ATTACHMENT_ID tgw_att_id security
put_query LAB_SECURITY_TGW_CORE_RT_ID tgw_rt_id security-core
put_query LAB_WORKLOAD_EGRESS_RT_ID rt_id workload-central-egress-rt
if nz "${LAB_WORKLOAD_EGRESS_RT_ID:-}"; then
  put LAB_WORKLOAD_ORIGINAL_RT_ID "${LAB_VPC_A_PRIVATE_RTB_ID:-}"
  put_query LAB_WORKLOAD_EGRESS_ASSOC_ID q aws ec2 describe-route-tables --route-table-ids "$LAB_WORKLOAD_EGRESS_RT_ID" \
    --query "RouteTables[0].Associations[?SubnetId=='${LAB_VPC_A_TEST_SUBNET_ID:-}'].RouteTableAssociationId|[0]"
fi

# 6장 Network Firewall
put_query LAB_NFW_SUBNET_A_ID subnet_id nfw-a
put_query LAB_NFW_RT_ID rt_id nfw-rt
if nz "${LAB_NFW_RT_ID:-}"; then
  put_query LAB_NFW_RT_ASSOC_ID q aws ec2 describe-route-tables --route-table-ids "$LAB_NFW_RT_ID" \
  --query 'RouteTables[0].Associations[?SubnetId!=`null`].RouteTableAssociationId|[0]'
else
  unset LAB_NFW_RT_ASSOC_ID
fi
if nfw_exists; then
  put_query LAB_NFW_ENDPOINT_A_ID q aws network-firewall describe-firewall --firewall-name "$P-network-firewall" \
    --query "FirewallStatus.SyncStates.\"$LAB_AZ_A\".Attachment.EndpointId"
else
  unset LAB_NFW_ENDPOINT_A_ID
fi

lab_save_env
log "lab-env.sh 갱신 완료($(grep -c '^declare -x' "$LAB_HOME/lab-env.sh")개 변수). 현재 셸에 반영: source \"\$LAB_HOME/lab-config.sh\""
